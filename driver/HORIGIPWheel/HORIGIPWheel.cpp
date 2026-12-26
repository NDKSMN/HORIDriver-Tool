/*
 * HORIGIPWheel - macOS kext for the HORI Racing Wheel Overdrive for Xbox Series X
 * (USB 0F0D:0151 / 0F0D:0152).
 *
 * Protocol notes:
 *  - The wheel speaks Xbox GIP (Game Input Protocol) over two interrupt
 *    endpoints (0x02 OUT, 0x82 IN), interface 0, class FF/47/D0.
 *  - Handshake: device ANNOUNCE (0x02) -> host metadata request (0x04 0x20) ->
 *    device metadata response (chunked, ACK required) -> host startup:
 *    power on (0x05), guide LED (0x0A), security passed (0x06), rumble setup
 *    (0x09).  After that the wheel sends input reports (0x20) on change and
 *    guide button status (0x07).
 *  - Input payload layout (32 bytes): u16 buttons, u16 brake (LT), u16 gas (RT),
 *    i16 steering (LX), i16 LY, i16 RX, i16 RY, ...  Button bits follow
 *    [MS-GIPUSB] 3.1.5.6.1.1.
 *
 * Version 1.2 adds the HORIDriver Tool link (HORIUserClient + HORIProtocol.h):
 * remapping of buttons/pedals, steering calibration/sensitivity/deadzone, a
 * live state snapshot and an in-kernel log ring readable by the app.
 */

#include <string.h>
#include <stdarg.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IOUserClient.h>
#include <IOKit/usb/USB.h>
#include <kern/clock.h>
#include <mach/mach_time.h>

#include "HORIGIPWheel.h"
#include "HORIUserClient.h"
#include "Xbox360HIDDescriptor.h"

#define super IOHIDDevice
OSDefineMetaClassAndStructors(HORIGIPWheel, IOHIDDevice)

static_assert(sizeof(HORIConfigBlob) == HORI_CONFIG_SIZE, "HORIConfigBlob size mismatch");
static_assert(sizeof(HORIInfoBlob) == HORI_INFO_SIZE, "HORIInfoBlob size mismatch");
static_assert(sizeof(HORIStateBlob) == HORI_STATE_SIZE, "HORIStateBlob size mismatch");

// GIP message types and flags
#define GIP_CMD_ACK          0x01
#define GIP_CMD_ANNOUNCE     0x02
#define GIP_CMD_STATUS       0x03
#define GIP_CMD_IDENTIFY     0x04
#define GIP_CMD_POWER        0x05
#define GIP_CMD_AUTHENTICATE 0x06
#define GIP_CMD_GUIDE        0x07
#define GIP_CMD_RUMBLE       0x09
#define GIP_CMD_LED          0x0A
#define GIP_CMD_INPUT        0x20

#define GIP_OPT_ACK          0x10
#define GIP_OPT_INTERNAL     0x20
#define GIP_OPT_CHUNK_START  0x40
#define GIP_OPT_CHUNK        0x80

// ---------------------------------------------------------------------------
// shared state (one wheel per Mac; config applies to every wheel instance)

static IOLock *gConfigLock = NULL;
static IOLock *gLogLock = NULL;
static HORIConfigBlob gConfig;
static uint32_t gConfigGeneration = 0;
static char gLogRing[HORI_LOG_RING_SIZE];
static uint32_t gLogLen = 0;
static bool gGlobalsReady = false;

static uint64_t continuousMs(void);

static void initDefaultConfig(HORIConfigBlob *c)
{
    memset(c, 0, sizeof(*c));
    c->size = HORI_CONFIG_SIZE;
    c->version = HORI_CONFIG_VERSION;
    for (int i = 0; i < HORI_CONTROL_COUNT; i++) c->remap[i] = (uint8_t)i;
    c->steerCenter = 0;
    c->steerLeft = -32768;
    c->steerRight = 32767;
    c->deadzonePct10 = 0;
    c->rangeDeg = 900;
    c->sensitivity = 100;
    c->generation = 0;
}

static void horiGlobalsInit(void)
{
    if (gGlobalsReady) return;
    if (!gConfigLock) gConfigLock = IOLockAlloc();
    if (!gLogLock) gLogLock = IOLockAlloc();
    initDefaultConfig(&gConfig);
    gConfigGeneration = 0;
    gLogLen = 0;
    gLogRing[0] = 0;
    gGlobalsReady = true;
}

static void configSnapshot(HORIConfigBlob *out)
{
    if (gConfigLock) IOLockLock(gConfigLock);
    *out = gConfig;
    if (gConfigLock) IOLockUnlock(gConfigLock);
}

static void logRingAppend(const char *text, uint32_t len)
{
    if (!gLogLock || !text || !len) return;
    IOLockLock(gLogLock);
    if (len >= HORI_LOG_RING_SIZE) {
        text += len - (HORI_LOG_RING_SIZE - 1);
        len = HORI_LOG_RING_SIZE - 1;
    }
    if (gLogLen + len > HORI_LOG_RING_SIZE - 1) {
        // Drop the oldest third so the ring stays readable without moving on
        // every single line.
        uint32_t drop = gLogLen / 3;
        if (drop < len + 1) drop = gLogLen + len - (HORI_LOG_RING_SIZE - 1);
        if (drop > gLogLen) drop = gLogLen;
        if (drop) {
            memmove(gLogRing, gLogRing + drop, gLogLen - drop);
            gLogLen -= drop;
        }
    }
    memcpy(gLogRing + gLogLen, text, len);
    gLogLen += len;
    gLogRing[gLogLen] = 0;
    IOLockUnlock(gLogLock);
}

// Replacement for the old LOG() macro: writes to the system log and to the
// ring buffer the app reads.
static void horiLog(const char *fmt, ...)
{
    char msg[448];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(msg, sizeof(msg), fmt, ap);
    va_end(ap);

    IOLog("HORIGIPWheel: %s\n", msg);

    if (!gLogLock) {
        if (!gGlobalsReady) horiGlobalsInit();
        if (!gLogLock) return;
    }
    char line[512];
    uint64_t ms = continuousMs();
    int n = snprintf(line, sizeof(line), "[%5llu.%03llu] %s\n",
        (unsigned long long)(ms / 1000), (unsigned long long)(ms % 1000), msg);
    if (n > 0) {
        if ((uint32_t)n > sizeof(line) - 1) n = (int)sizeof(line) - 1;
        logRingAppend(line, (uint32_t)n);
    }
}

#define LOG(fmt, ...) horiLog(fmt, ##__VA_ARGS__)

// ---------------------------------------------------------------------------
// helpers

static uint32_t decodeVarint(const uint8_t *d, uint32_t len, uint32_t *pos)
{
    uint32_t v = 0;
    int shift = 0;
    while (*pos < len) {
        uint8_t b = d[(*pos)++];
        v |= (uint32_t)(b & 0x7F) << shift;
        if (!(b & 0x80) || shift >= 28) break;
        shift += 7;
    }
    return v;
}

static void put16(uint8_t *p, int16_t v)
{
    p[0] = (uint8_t)((uint16_t)v & 0xFF);
    p[1] = (uint8_t)((uint16_t)v >> 8);
}

// Milliseconds on a clock that keeps counting during system sleep, so the
// silence watchdog sees a stall that started before the Mac went to sleep.
static uint64_t continuousMs(void)
{
    mach_timebase_info_data_t tb;
    clock_timebase_info(&tb);
    if (tb.denom == 0) tb.denom = 1;
    return (mach_continuous_time() / tb.denom) * tb.numer / 1000000ULL;
}

// GIP button bit -> logical control bit.  Matches HORIProtocol.h control order.
static uint32_t gipToControl(uint16_t gbtn, bool guide)
{
    uint32_t b = 0;
    if (gbtn & 0x0004) b |= 1u << HORI_CTL_START;   // Menu
    if (gbtn & 0x0008) b |= 1u << HORI_CTL_BACK;    // View
    if (gbtn & 0x0010) b |= 1u << HORI_CTL_A;
    if (gbtn & 0x0020) b |= 1u << HORI_CTL_B;
    if (gbtn & 0x0040) b |= 1u << HORI_CTL_X;
    if (gbtn & 0x0080) b |= 1u << HORI_CTL_Y;
    if (gbtn & 0x0100) b |= 1u << HORI_CTL_DUP;
    if (gbtn & 0x0200) b |= 1u << HORI_CTL_DDOWN;
    if (gbtn & 0x0400) b |= 1u << HORI_CTL_DLEFT;
    if (gbtn & 0x0800) b |= 1u << HORI_CTL_DRIGHT;
    if (gbtn & 0x1000) b |= 1u << HORI_CTL_LB;
    if (gbtn & 0x2000) b |= 1u << HORI_CTL_RB;
    if (gbtn & 0x4000) b |= 1u << HORI_CTL_LS;
    if (gbtn & 0x8000) b |= 1u << HORI_CTL_RS;
    if (guide) b |= 1u << HORI_CTL_GUIDE;
    return b;
}

// Logical control -> Xbox 360 HID button bit (entries 15/16 are pedals).
static const uint16_t kX360ButtonBits[HORI_CONTROL_COUNT] = {
    X360_BTN_A, X360_BTN_B, X360_BTN_X, X360_BTN_Y,
    X360_BTN_LB, X360_BTN_RB, X360_BTN_START, X360_BTN_BACK,
    X360_BTN_LSTICK, X360_BTN_RSTICK,
    X360_BTN_DPAD_UP, X360_BTN_DPAD_DOWN, X360_BTN_DPAD_LEFT, X360_BTN_DPAD_RIGHT,
    X360_BTN_GUIDE, 0, 0
};

// Integer steering transform: raw (full int16) -> HID LX (-32767..32767).
//   1. calibrate around steerCenter with asymmetric left/right spans
//   2. apply deadzone fraction around center and rescale the rest
//   3. apply range/sensitivity scaling: 900/rangeDeg * sensitivity/100
static int16_t transformSteer(int16_t raw, const HORIConfigBlob &c)
{
    // Default steering settings pass the raw value through bit-exact.
    if (c.steerCenter == 0 && c.steerLeft == -32768 && c.steerRight == 32767 &&
        c.deadzonePct10 == 0 && c.rangeDeg == 900 && c.sensitivity == 100) {
        return raw;
    }

    int32_t center = c.steerCenter;
    int32_t left = c.steerLeft;
    int32_t right = c.steerRight;
    if (left > center - 1000) left = center - 1000;
    if (right < center + 1000) right = center + 1000;

    int32_t x = raw;
    int32_t num, den;
    if (x >= center) { num = x - center; den = right - center; }
    else             { num = center - x; den = center - left; }
    if (num <= 0 || den <= 0) return 0;

    const int64_t NMAX = 10000;
    int64_t n = ((int64_t)num * NMAX) / den;
    if (n > NMAX) n = NMAX;

    int64_t dz = (int64_t)c.deadzonePct10 * 10;   // percent*1000 -> 0..10000
    if (dz > NMAX - 1) dz = NMAX - 1;
    if (n <= dz) return 0;
    if (dz > 0) n = ((n - dz) * NMAX) / (NMAX - dz);

    int64_t range = c.rangeDeg ? c.rangeDeg : 900;
    int64_t sens = c.sensitivity ? c.sensitivity : 100;
    int64_t out = n * 900 * sens / (range * 100);
    if (out > NMAX) out = NMAX;

    int32_t signedOut = (x >= center) ? (int32_t)out : -(int32_t)out;
    int32_t hid = (int32_t)((int64_t)signedOut * 32767 / NMAX);
    if (hid > 32767) hid = 32767;
    if (hid < -32768) hid = -32768;
    return (int16_t)hid;
}

enum {
    kWatchdogIntervalMs = 2000,
    kSilenceTimeoutMs = 45000,  // the wheel sends a status packet every 20 s
    kResetDelayMs = 1500
};

// ---------------------------------------------------------------------------
// lifecycle

bool HORIGIPWheel::init(OSDictionary *dictionary)
{
    if (!super::init(dictionary)) return false;
    horiGlobalsInit();
    _lock = IOLockAlloc();
    if (!_lock) return false;
    _interface = NULL;
    _pipeIn = NULL;
    _pipeOut = NULL;
    _inBuf = NULL;
    _reportBuf = NULL;
    _dead = true;
    _ifaceOpen = false;
    _initSent = false;
    _guidePressed = false;
    snprintf(_model, sizeof(_model), "%s", "HORI Racing Wheel Overdrive");
    _vendorId = 0x0F0D;
    _productId = 0;
    _chunkBuf = NULL;
    _chunkLen = 0;
    _chunkAlloc = 0;
    _outSeq = 1;
    _gipButtons = 0;
    _rawBrake10 = 0;
    _rawGas10 = 0;
    _rawSteer = _rawLY = _rawRX = _rawRY = 0;
    _buttons = 0;
    _trigL = _trigR = 0;
    _lx = _ly = _rx = _ry = 0;
    _inputPackets = 0;
    _lastInputMs = 0;
    _emitLogged = false;
    _txTimer = NULL;
    _wdTimer = NULL;
    _lastRxMs = 0;
    _recovering = false;
    _txqHead = _txqTail = _txqCount = 0;
    return true;
}

void HORIGIPWheel::free(void)
{
    if (_txTimer) {
        _txTimer->release();
        _txTimer = NULL;
    }
    if (_wdTimer) {
        _wdTimer->release();
        _wdTimer = NULL;
    }
    if (_chunkBuf) {
        IOFree(_chunkBuf, _chunkAlloc);
        _chunkBuf = NULL;
        _chunkLen = _chunkAlloc = 0;
    }
    if (_lock) {
        IOLockFree(_lock);
        _lock = NULL;
    }
    super::free();
}

bool HORIGIPWheel::start(IOService *provider)
{
    if (!super::start(provider)) {
        LOG("start: super::start failed");
        return false;
    }
    _dead = false;
    LOG("started (%s)", HORIGIPWheel_VERSION);
    queueRead();

    // Kick the GIP handshake right away.  The first write goes out directly
    // from this context; later packets go through the TX timer queue.
    {
        uint8_t p[4] = { GIP_CMD_IDENTIFY, GIP_OPT_INTERNAL, _outSeq++, 0x00 };
        if (_outSeq == 0) _outSeq = 1;
        writeRaw(p, 4);
    }
    sendGIP(GIP_CMD_IDENTIFY, GIP_OPT_INTERNAL, NULL, 0);
    return true;
}

void HORIGIPWheel::stop(IOService *provider)
{
    LOG("stopping");
    _dead = true;
    super::stop(provider);
}

bool HORIGIPWheel::willTerminate(IOService *provider, IOOptionBits options)
{
    LOG("willTerminate");
    // Stop processing first: the read aborted by close() below must not queue
    // another transfer while the interface is going away.
    _dead = true;
    // Close the interface here to unblock provider termination (see
    // IOUSBHostInterface.h).  Without this the old instance holds the USB
    // interface busy forever after an unplug or a USB reset.
    closeInterface();
    return super::willTerminate(provider, options);
}

void HORIGIPWheel::closeInterface(void)
{
    bool wasOpen;
    IOLockLock(_lock);
    wasOpen = _ifaceOpen;
    _ifaceOpen = false;
    IOLockUnlock(_lock);
    if (wasOpen && _interface) {
        _interface->close(this);
    }
}

IOReturn HORIGIPWheel::newUserClient(task_t owningTask, void *securityID, UInt32 type,
                                     OSDictionary *properties, IOUserClient **handler)
{
    if (type != HORI_UC_TYPE) {
        return super::newUserClient(owningTask, securityID, type, properties, handler);
    }
    if (!handler) return kIOReturnBadArgument;
    HORIUserClient *client = new HORIUserClient;
    if (!client) return kIOReturnNoMemory;
    if (!client->initWithTask(owningTask, securityID, type, properties)) {
        client->release();
        return kIOReturnBadArgument;
    }
    if (!client->attach(this)) {
        client->release();
        return kIOReturnError;
    }
    if (!client->start(this)) {
        client->detach(this);
        client->release();
        return kIOReturnError;
    }
    *handler = client;
    return kIOReturnSuccess;
}

bool HORIGIPWheel::handleStart(IOService *provider)
{
    if (!super::handleStart(provider)) return false;

    _interface = OSDynamicCast(IOUSBHostInterface, provider);
    if (!_interface) {
        LOG("provider is not IOUSBHostInterface");
        return false;
    }

    if (!_interface->open(this, 0, NULL)) {
        LOG("could not open USB interface");
        IOLockLock(_lock);
        _interface = NULL;
        IOLockUnlock(_lock);
        return false;
    }
    IOLockLock(_lock);
    _ifaceOpen = true;
    IOLockUnlock(_lock);

    // Identify the wheel from the USB device for the app's status card.
    IOUSBHostDevice *usbDev = _interface->getDevice();
    if (usbDev) {
        OSNumber *v = OSDynamicCast(OSNumber, usbDev->getProperty("idVendor"));
        if (v) _vendorId = v->unsigned32BitValue();
        OSNumber *p = OSDynamicCast(OSNumber, usbDev->getProperty("idProduct"));
        if (p) _productId = p->unsigned32BitValue();
        OSString *ps = OSDynamicCast(OSString, usbDev->getProperty("kUSBProductString"));
        if (!ps) ps = OSDynamicCast(OSString, usbDev->getProperty("USB Product Name"));
        if (ps && ps->getLength() > 0) {
            const char *s = ps->getCStringNoCopy();
            uint32_t len = ps->getLength();
            char clean[64];
            size_t j = 0;
            if (s) {
                for (uint32_t i = 0; i < len && j + 1 < sizeof(clean); i++) {
                    unsigned char ch = (unsigned char)s[i];
                    if (ch == 0) break;
                    clean[j++] = (ch >= 0x20 && ch < 0x7f) ? (char)ch : '?';
                }
            }
            clean[j] = 0;
            if (j > 0) {
                if (strncmp(clean, "HORI", 4) == 0) {
                    snprintf(_model, sizeof(_model), "%s", clean);
                } else {
                    snprintf(_model, sizeof(_model), "HORI %s", clean);
                }
            }
        }
    }
    LOG("device: %s (USB %04x:%04x)", _model, _vendorId, _productId);

    // Interface 0 has two interrupt endpoints: 0x02 OUT and 0x82 IN.
    _pipeIn = _interface->copyPipe(0x82);
    if (!_pipeIn) _pipeIn = _interface->copyPipe(0x81);
    _pipeOut = _interface->copyPipe(0x02);
    if (!_pipeOut) _pipeOut = _interface->copyPipe(0x01);
    if (!_pipeIn || !_pipeOut) {
        LOG("missing interrupt pipes (in=%s out=%s)",
            _pipeIn ? "ok" : "missing", _pipeOut ? "ok" : "missing");
        if (_pipeIn) { _pipeIn->release(); _pipeIn = NULL; }
        if (_pipeOut) { _pipeOut->release(); _pipeOut = NULL; }
        closeInterface();
        IOLockLock(_lock);
        _interface = NULL;
        IOLockUnlock(_lock);
        return false;
    }

    _inBuf = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, kIODirectionIn, 64);
    _reportBuf = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, kIODirectionIn, X360_REPORT_SIZE);
    if (!_inBuf || !_reportBuf) {
        LOG("could not allocate buffers");
        if (_inBuf) { _inBuf->release(); _inBuf = NULL; }
        if (_reportBuf) { _reportBuf->release(); _reportBuf = NULL; }
        if (_pipeIn) { _pipeIn->release(); _pipeIn = NULL; }
        if (_pipeOut) { _pipeOut->release(); _pipeOut = NULL; }
        closeInterface();
        IOLockLock(_lock);
        _interface = NULL;
        IOLockUnlock(_lock);
        return false;
    }

    IOWorkLoop *wl = _interface->getWorkLoop();
    _txTimer = IOTimerEventSource::timerEventSource(this,
        OSMemberFunctionCast(IOTimerEventSource::Action, this, &HORIGIPWheel::txTimerFired));
    if (!_txTimer || !wl || wl->addEventSource(_txTimer) != kIOReturnSuccess) {
        LOG("could not create tx timer (timer=%d wl=%d)", _txTimer ? 1 : 0, wl ? 1 : 0);
        if (_txTimer) { _txTimer->release(); _txTimer = NULL; }
    }

    // Link watchdog: recovers the wheel after the Mac wakes from sleep (the
    // wheel stops sending data then) or after any other silent stall.
    _lastRxMs = continuousMs();
    _wdTimer = IOTimerEventSource::timerEventSource(this,
        OSMemberFunctionCast(IOTimerEventSource::Action, this, &HORIGIPWheel::watchdogFired));
    if (!_wdTimer || !wl || wl->addEventSource(_wdTimer) != kIOReturnSuccess) {
        LOG("could not create watchdog timer (timer=%d wl=%d)", _wdTimer ? 1 : 0, wl ? 1 : 0);
        if (_wdTimer) { _wdTimer->release(); _wdTimer = NULL; }
    } else {
        _wdTimer->setTimeoutMS(kWatchdogIntervalMs);
    }

    const StandardUSB::EndpointDescriptor *epIn = _pipeIn->getEndpointDescriptor();
    const StandardUSB::EndpointDescriptor *epOut = _pipeOut->getEndpointDescriptor();
    LOG("interface opened, ep in=%02x out=%02x same=%d timer=%d",
        epIn ? epIn->bEndpointAddress : 0,
        epOut ? epOut->bEndpointAddress : 0,
        _pipeIn == _pipeOut ? 1 : 0, _txTimer ? 1 : 0);
    return true;
}

void HORIGIPWheel::handleStop(IOService *provider)
{
    _dead = true;

    if (_wdTimer) {
        _wdTimer->cancelTimeout();
        IOWorkLoop *wl = _interface ? _interface->getWorkLoop() : NULL;
        if (wl) wl->removeEventSource(_wdTimer);
        _wdTimer->release();
        _wdTimer = NULL;
    }

    if (_txTimer) {
        _txTimer->cancelTimeout();
        IOWorkLoop *wl = _interface ? _interface->getWorkLoop() : NULL;
        if (wl) wl->removeEventSource(_txTimer);
        _txTimer->release();
        _txTimer = NULL;
    }
    IOLockLock(_lock);
    _txqHead = _txqTail = _txqCount = 0;
    IOLockUnlock(_lock);

    // Abort pending transfers first so no completion can use the buffers after
    // they are released.  If willTerminate() already closed the interface,
    // close() has aborted all IO for this session already.
    if (_ifaceOpen) {
        if (_pipeIn) _pipeIn->abort(IOUSBHostIOSource::kAbortSynchronous, kIOReturnAborted, this);
        if (_pipeOut) _pipeOut->abort(IOUSBHostIOSource::kAbortSynchronous, kIOReturnAborted, this);
    }

    if (_pipeIn) { _pipeIn->release(); _pipeIn = NULL; }
    if (_pipeOut) { _pipeOut->release(); _pipeOut = NULL; }
    closeInterface();
    IOLockLock(_lock);
    _interface = NULL;
    IOLockUnlock(_lock);
    if (_inBuf) { _inBuf->release(); _inBuf = NULL; }
    if (_reportBuf) { _reportBuf->release(); _reportBuf = NULL; }
    if (_chunkBuf) {
        IOFree(_chunkBuf, _chunkAlloc);
        _chunkBuf = NULL;
        _chunkLen = _chunkAlloc = 0;
    }

    super::handleStop(provider);
}

// ---------------------------------------------------------------------------
// USB I/O

void HORIGIPWheel::queueRead(void)
{
    if (_dead || !_pipeIn || !_inBuf) return;

    IOUSBHostCompletion completion;
    completion.owner = this;
    completion.action = &HORIGIPWheel::readComplete;
    completion.parameter = NULL;

    IOReturn r = _pipeIn->io(_inBuf, 64, &completion, 0);
    if (r != kIOReturnSuccess) {
        LOG("read queue failed: 0x%x", r);
    }
}

void HORIGIPWheel::readComplete(void *owner, void *parameter, IOReturn status, uint32_t bytesTransferred)
{
    HORIGIPWheel *self = (HORIGIPWheel *)owner;
    if (self) self->handleRead(status, bytesTransferred);
}

void HORIGIPWheel::handleRead(IOReturn status, uint32_t bytesTransferred)
{
    if (_dead) return;

    if (status == kIOReturnSuccess) {
        IOLockLock(_lock);
        _lastRxMs = continuousMs();
        IOLockUnlock(_lock);
        if (bytesTransferred >= 4 && _inBuf) {
            // Never trust a completion length larger than the 64-byte buffer.
            if (bytesTransferred > 64) bytesTransferred = 64;
            const uint8_t *p = (const uint8_t *)_inBuf->getBytesNoCopy();
            if (p) processPacket(p, bytesTransferred);
        }
    } else if (status == kIOReturnOverrun || status == kIOUSBPipeStalled) {
        LOG("read status 0x%x, clearing stall", status);
        if (_pipeIn) _pipeIn->clearStall(true);
    } else {
        LOG("read error: 0x%x", status);
    }

    if (!_dead) queueRead();
}

void HORIGIPWheel::writeComplete(void *owner, void *parameter, IOReturn status, uint32_t bytesTransferred)
{
    IOBufferMemoryDescriptor *buf = (IOBufferMemoryDescriptor *)parameter;
    if (status != kIOReturnSuccess) {
        LOG("write done: status=0x%x bytes=%u", status, bytesTransferred);
    }
    if (buf) buf->release();
}

// Queue one GIP packet for the TX timer.
void HORIGIPWheel::enqueueTx(const uint8_t *bytes, uint32_t len)
{
    if (_dead || len == 0 || len > 64) return;
    if (!_txTimer) {
        // No timer: send right away.
        writeRaw(bytes, len);
        return;
    }
    bool queued = false;
    IOLockLock(_lock);
    if (_txqCount < kTxQueueSize) {
        memcpy(_txq[_txqTail], bytes, len);
        _txqLen[_txqTail] = len;
        _txqTail = (_txqTail + 1) % kTxQueueSize;
        _txqCount++;
        queued = true;
    }
    IOLockUnlock(_lock);
    if (!queued) {
        LOG("tx queue full, dropped %02x", bytes[0]);
        return;
    }
    _txTimer->setTimeoutMS(1);
}

void HORIGIPWheel::txTimerFired(void)
{
    if (_dead) return;
    for (int n = 0; n < kTxQueueSize; n++) {
        uint8_t pkt[64];
        uint32_t len = 0;
        IOLockLock(_lock);
        if (_txqCount > 0) {
            memcpy(pkt, _txq[_txqHead], _txqLen[_txqHead]);
            len = _txqLen[_txqHead];
            _txqHead = (_txqHead + 1) % kTxQueueSize;
            _txqCount--;
        }
        IOLockUnlock(_lock);
        if (!len) break;
        writeRaw(pkt, len);
        if (_dead) break;
    }
}

void HORIGIPWheel::writeRaw(const uint8_t *bytes, uint32_t len)
{
    if (_dead || !_pipeOut || len == 0 || len > 64) return;

    IOBufferMemoryDescriptor *buf =
        IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, kIODirectionOut, len);
    if (!buf) {
        LOG("tx %u: no buffer", len);
        return;
    }
    // Fill the buffer through its kernel address.  writeBytes() is not
    // reliable on buffers created with kIODirectionOut only.
    void *dst = buf->getBytesNoCopy();
    if (dst) memcpy(dst, bytes, len);

    IOUSBHostCompletion completion;
    completion.owner = this;
    completion.action = &HORIGIPWheel::writeComplete;
    completion.parameter = buf;

    IOReturn r = _pipeOut->io(buf, len, &completion, 0);
    if (r != kIOReturnSuccess) {
        LOG("write failed: 0x%x", r);
        buf->release();
    }
}

// ---------------------------------------------------------------------------
// GIP protocol

void HORIGIPWheel::sendGIP(uint8_t cmd, uint8_t opt, const uint8_t *payload, uint32_t plen)
{
    uint8_t p[64];
    if (plen > sizeof(p) - 4) return;
    p[0] = cmd;
    p[1] = opt;
    p[2] = _outSeq++;
    if (_outSeq == 0) _outSeq = 1;
    p[3] = (uint8_t)plen; // LEB128, all our payloads are < 128 bytes
    if (plen && payload) memcpy(p + 4, payload, plen);
    enqueueTx(p, 4 + plen);
}

void HORIGIPWheel::sendAck(uint8_t cmd, uint8_t seq, uint32_t ackedLen, uint32_t remaining)
{
    // Protocol control ACK: 01 20 <ourSeq> 09 | 00 <cmd> 20 <len16> 00 00 <remaining16>
    // The outer sequence number is our own outgoing sequence (as in the probe).
    (void)seq;
    uint8_t p[13];
    p[0] = GIP_CMD_ACK;
    p[1] = GIP_OPT_INTERNAL;
    p[2] = _outSeq++;
    if (_outSeq == 0) _outSeq = 1;
    p[3] = 9;
    p[4] = 0x00;
    p[5] = cmd;
    p[6] = GIP_OPT_INTERNAL;
    p[7] = (uint8_t)(ackedLen & 0xFF);
    p[8] = (uint8_t)(ackedLen >> 8);
    p[9] = 0x00;
    p[10] = 0x00;
    p[11] = (uint8_t)(remaining & 0xFF);
    p[12] = (uint8_t)(remaining >> 8);
    enqueueTx(p, sizeof(p));
}

void HORIGIPWheel::sendStartup(void)
{
    if (_initSent) return;
    _initSent = true;

    LOG("sending GIP startup: power on, LED on, security passed");
    sendGIP(GIP_CMD_POWER, 0x20, (const uint8_t[]){0x00}, 1);
    sendGIP(GIP_CMD_LED, 0x20, (const uint8_t[]){0x00, 0x01, 0x14}, 3);
    sendGIP(GIP_CMD_AUTHENTICATE, 0x20, (const uint8_t[]){0x01, 0x00}, 2);
    sendGIP(GIP_CMD_RUMBLE, 0x00,
            (const uint8_t[]){0x00, 0x0F, 0x00, 0x00, 0x00, 0x00, 0xFF, 0x00, 0xEB}, 9);
}

void HORIGIPWheel::processPacket(const uint8_t *d, uint32_t len)
{
    if (len < 4) return;

    uint8_t cmd = d[0];
    uint8_t opt = d[1];
    uint8_t seq = d[2];
    uint32_t pos = 3;

    uint32_t plen = decodeVarint(d, len, &pos);
    bool chunked = (opt & GIP_OPT_CHUNK) != 0;
    uint32_t chunkOffset = 0;
    if (chunked) chunkOffset = decodeVarint(d, len, &pos);
    if (pos > len) return;

    const uint8_t *payload = d + pos;
    uint32_t avail = len - pos;
    if (plen > avail) plen = avail;

    if (chunked) {
        const uint32_t kMaxChunkLen = 64 * 1024; // metadata messages are tiny
        uint32_t ackedLen = 0;
        uint32_t remaining = 0;

        if (opt & GIP_OPT_CHUNK_START) {
            if (_chunkBuf) {
                IOFree(_chunkBuf, _chunkAlloc);
                _chunkBuf = NULL;
            }
            _chunkLen = _chunkAlloc = 0;
            if (chunkOffset == 0 || chunkOffset > kMaxChunkLen) {
                LOG("chunk start rejected: total=%u", chunkOffset);
                return;
            }
            _chunkLen = chunkOffset; // total message length
            _chunkAlloc = _chunkLen;
            _chunkBuf = (uint8_t *)IOMalloc(_chunkAlloc);
            if (!_chunkBuf) {
                LOG("chunk alloc failed: total=%u", _chunkLen);
                _chunkLen = _chunkAlloc = 0;
                return;
            }
            memset(_chunkBuf, 0, _chunkAlloc);
            chunkOffset = 0;
            ackedLen = plen;
        }

        // Drop out-of-order or out-of-bounds chunks (overflow-safe) without ACK.
        if (!_chunkBuf || chunkOffset > _chunkLen || plen > _chunkLen - chunkOffset) {
            return;
        }

        if (opt & GIP_OPT_ACK) {
            remaining = _chunkLen - (chunkOffset + plen);
            sendAck(cmd, seq, ackedLen ? ackedLen : chunkOffset + plen, remaining);
        }

        memcpy(_chunkBuf + chunkOffset, payload, plen);
        uint32_t got = chunkOffset + plen;

        if (plen == 0 || got >= _chunkLen) {
            uint8_t finalOpt = opt & ~(GIP_OPT_CHUNK | GIP_OPT_CHUNK_START);
            dispatch(cmd, finalOpt, _chunkBuf, _chunkLen);
            IOFree(_chunkBuf, _chunkAlloc);
            _chunkBuf = NULL;
            _chunkLen = _chunkAlloc = 0;
        }
        return;
    }

    if (opt & GIP_OPT_ACK) {
        sendAck(cmd, seq, plen, 0);
    }
    dispatch(cmd, opt, payload, plen);
}

void HORIGIPWheel::dispatch(uint8_t cmd, uint8_t opt, const uint8_t *payload, uint32_t len)
{
    switch (cmd) {
    case GIP_CMD_ANNOUNCE:
        // Device is connected and waits for host initialization.
        LOG("announce received (initSent=%d)", _initSent ? 1 : 0);
        if (!_initSent) {
            sendGIP(GIP_CMD_IDENTIFY, 0x20, NULL, 0);
        }
        break;

    case GIP_CMD_IDENTIFY:
        // Metadata response complete -> begin startup sequence.
        if ((opt & GIP_OPT_CHUNK) == 0 && !_initSent) {
            sendStartup();
        }
        break;

    case GIP_CMD_GUIDE:
        if (len >= 1) {
            bool pressed = (payload[0] & 0x01) != 0;
            IOLockLock(_lock);
            _guidePressed = pressed;
            recomputeOutputLocked();
            IOLockUnlock(_lock);
            emitReport();
        }
        break;

    case GIP_CMD_INPUT:
        handleGIPInput(payload, len);
        break;

    case GIP_CMD_STATUS:
    case GIP_CMD_ACK:
    default:
        // Status, ACKs and vendor-specific packets: nothing to do.
        break;
    }
}

void HORIGIPWheel::handleGIPInput(const uint8_t *p, uint32_t len)
{
    if (len < 14) {
        LOG("gip input too short: len=%u", len);
        return;
    }

    uint16_t gbtn = (uint16_t)(p[0] | (p[1] << 8));
    uint32_t lt = (uint32_t)(p[2] | (p[3] << 8)); // brake
    uint32_t rt = (uint32_t)(p[4] | (p[5] << 8)); // gas
    int16_t lx = (int16_t)(p[6] | (p[7] << 8));   // steering
    int16_t ly = (int16_t)(p[8] | (p[9] << 8));
    int16_t rx = (int16_t)(p[10] | (p[11] << 8));
    int16_t ry = (int16_t)(p[12] | (p[13] << 8));

    if (lt > 1023) lt = 1023;
    if (rt > 1023) rt = 1023;

    IOLockLock(_lock);
    _inputPackets++;
    _lastInputMs = continuousMs();
    _gipButtons = gbtn;
    _rawBrake10 = lt;
    _rawGas10 = rt;
    _rawSteer = lx;
    _rawLY = ly;
    _rawRX = rx;
    _rawRY = ry;
    recomputeOutputLocked();
    IOLockUnlock(_lock);

    emitReport();
}

// Build the final Xbox 360 report values from the raw GIP state and the
// current configuration.  Caller holds _lock.
void HORIGIPWheel::recomputeOutputLocked(void)
{
    HORIConfigBlob cfg;
    configSnapshot(&cfg);

    uint32_t srcBtn = gipToControl(_gipButtons, _guidePressed);
    uint8_t tl = (uint8_t)(_rawBrake10 >> 2);
    uint8_t tr = (uint8_t)(_rawGas10 >> 2);

    uint16_t outBtn = 0;
    uint8_t outLT = 0;
    uint8_t outRT = 0;

    for (int src = 0; src < HORI_CONTROL_COUNT; src++) {
        uint8_t dst = cfg.remap[src];
        if (dst == HORI_CONTROL_NONE || dst >= HORI_CONTROL_COUNT) continue;

        if (src <= HORI_CTL_GUIDE) {
            if (!(srcBtn & (1u << src))) continue;
            if (dst <= HORI_CTL_GUIDE) outBtn |= kX360ButtonBits[dst];
            else if (dst == HORI_CTL_BRAKE) outLT = 255;
            else outRT = 255;
        } else {
            uint8_t val = (src == HORI_CTL_BRAKE) ? tl : tr;
            if (val == 0) continue;
            if (dst <= HORI_CTL_GUIDE) {
                if (val >= 128) outBtn |= kX360ButtonBits[dst];
            } else if (dst == HORI_CTL_BRAKE) {
                if (val > outLT) outLT = val;
            } else {
                if (val > outRT) outRT = val;
            }
        }
    }

    _buttons = outBtn;
    _trigL = outLT;
    _trigR = outRT;
    _lx = transformSteer(_rawSteer, cfg);
    _ly = _rawLY;
    _rx = _rawRX;
    _ry = _rawRY;
}

void HORIGIPWheel::emitReport(void)
{
    if (_dead || !_reportBuf) return;

    uint8_t rpt[X360_REPORT_SIZE];
    memset(rpt, 0, sizeof(rpt));
    rpt[0] = 0x00;
    rpt[1] = 0x14;

    IOLockLock(_lock);
    rpt[2] = (uint8_t)(_buttons & 0xFF);
    rpt[3] = (uint8_t)(_buttons >> 8);
    rpt[4] = _trigL;
    rpt[5] = _trigR;
    put16(&rpt[6], _lx);
    put16(&rpt[8], _ly);
    put16(&rpt[10], _rx);
    put16(&rpt[12], _ry);
    IOLockUnlock(_lock);

    // Fill the report through the kernel mapping (writeBytes() is unreliable on
    // buffers without kIODirectionIn) and hand it to IOHIDFamily.
    void *dst = _reportBuf->getBytesNoCopy();
    if (dst) memcpy(dst, rpt, sizeof(rpt));
    IOReturn rc = super::handleReport(_reportBuf, kIOHIDReportTypeInput, 0);
    // Log once: a persistent handleReport failure must not flood the log.
    if (!_emitLogged) {
        _emitLogged = true;
        LOG("emit %u bytes -> rc=0x%x buf=%d", (unsigned)sizeof(rpt), rc, dst ? 1 : 0);
    }
}

// ---------------------------------------------------------------------------
// User client API (HORIGIPWheel side)

bool HORIGIPWheel::configIsDefaultLocked(const HORIConfigBlob &cfg) const
{
    HORIConfigBlob def;
    initDefaultConfig(&def);
    for (int i = 0; i < HORI_CONTROL_COUNT; i++) {
        if (cfg.remap[i] != def.remap[i]) return false;
    }
    return cfg.steerCenter == def.steerCenter &&
           cfg.steerLeft == def.steerLeft &&
           cfg.steerRight == def.steerRight &&
           cfg.deadzonePct10 == def.deadzonePct10 &&
           cfg.rangeDeg == def.rangeDeg &&
           cfg.sensitivity == def.sensitivity;
}

IOReturn HORIGIPWheel::ucGetInfo(HORIInfoBlob *out, uint32_t *outSize)
{
    if (!out || !outSize) return kIOReturnBadArgument;
    memset(out, 0, sizeof(*out));
    out->magic = HORI_INFO_MAGIC;
    out->abiVersion = HORI_ABI_VERSION;
    out->size = HORI_INFO_SIZE;
    out->flags = (_dead ? 0u : 1u) | (_recovering ? 2u : 0u);
    out->vendorId = _vendorId;
    out->productId = _productId;
    snprintf(out->model, sizeof(out->model), "%s", _model);
    snprintf(out->version, sizeof(out->version), "%s", HORIGIPWheel_VERSION);

    uint32_t gen = 0, pkts = 0, logLen = 0;
    if (gConfigLock) IOLockLock(gConfigLock);
    gen = gConfigGeneration;
    if (gConfigLock) IOLockUnlock(gConfigLock);
    if (gLogLock) IOLockLock(gLogLock);
    logLen = gLogLen;
    if (gLogLock) IOLockUnlock(gLogLock);
    IOLockLock(_lock);
    pkts = _inputPackets;
    IOLockUnlock(_lock);

    out->configGeneration = gen;
    out->inputPackets = pkts;
    out->logLength = logLen;
    *outSize = HORI_INFO_SIZE;
    return kIOReturnSuccess;
}

IOReturn HORIGIPWheel::ucGetConfig(HORIConfigBlob *out)
{
    if (!out) return kIOReturnBadArgument;
    configSnapshot(out);
    out->size = HORI_CONFIG_SIZE;
    out->version = HORI_CONFIG_VERSION;
    return kIOReturnSuccess;
}

static bool sanitizeConfig(HORIConfigBlob *c)
{
    if (!c || c->size != HORI_CONFIG_SIZE || c->version != HORI_CONFIG_VERSION) return false;
    for (int i = 0; i < HORI_CONTROL_COUNT; i++) {
        if (c->remap[i] != HORI_CONTROL_NONE && c->remap[i] >= HORI_CONTROL_COUNT) return false;
    }
    int32_t center = c->steerCenter;
    int32_t left = c->steerLeft;
    int32_t right = c->steerRight;
    if (center < -30000) center = -30000;
    if (center > 30000) center = 30000;
    if (left > center - 1000) left = center - 1000;
    if (left < -32768) left = -32768;
    if (right < center + 1000) right = center + 1000;
    if (right > 32767) right = 32767;

    c->steerCenter = (int16_t)center;
    c->steerLeft = (int16_t)left;
    c->steerRight = (int16_t)right;
    if (c->deadzonePct10 > 500) c->deadzonePct10 = 500;
    if (c->rangeDeg < 90) c->rangeDeg = 90;
    if (c->rangeDeg > 1080) c->rangeDeg = 1080;
    if (c->sensitivity < 50) c->sensitivity = 50;
    if (c->sensitivity > 200) c->sensitivity = 200;
    return true;
}

IOReturn HORIGIPWheel::ucApplyConfig(const HORIConfigBlob *in, bool saved)
{
    if (!in) return kIOReturnBadArgument;
    HORIConfigBlob c = *in;
    if (!sanitizeConfig(&c)) {
        LOG("config rejected (size=%u version=%u)", c.size, c.version);
        return kIOReturnUnsupported;
    }

    if (gConfigLock) IOLockLock(gConfigLock);
    c.generation = gConfigGeneration + 1;
    gConfig = c;
    gConfigGeneration = c.generation;
    if (gConfigLock) IOLockUnlock(gConfigLock);

    // Apply the new config to the cached output immediately.  Do not call
    // emitReport here: this runs on a user-client thread, while emitReport
    // and handleStop own the report buffer and log state on the workloop.
    // The next input packet (or poll) sends the updated report.
    IOLockLock(_lock);
    recomputeOutputLocked();
    IOLockUnlock(_lock);

    if (saved) {
        int remaps = 0;
        for (int i = 0; i < HORI_CONTROL_COUNT; i++) {
            if (c.remap[i] != (uint8_t)i) remaps++;
        }
        LOG("config saved (gen %u): range=%u deg, sensitivity=%u%%, deadzone=%u.%u%%, center=%d, left=%d, right=%d, remaps=%d",
            c.generation, c.rangeDeg, c.sensitivity,
            c.deadzonePct10 / 10, c.deadzonePct10 % 10,
            c.steerCenter, c.steerLeft, c.steerRight, remaps);
    }
    return kIOReturnSuccess;
}

IOReturn HORIGIPWheel::ucGetState(HORIStateBlob *out)
{
    if (!out) return kIOReturnBadArgument;
    memset(out, 0, sizeof(*out));
    out->magic = HORI_STATE_MAGIC;
    out->size = HORI_STATE_SIZE;

    uint64_t now = continuousMs();
    HORIConfigBlob cfg;

    IOLockLock(_lock);
    out->active = _dead ? 0 : 1;
    out->inputPackets = _inputPackets;
    out->gipButtons = _gipButtons;
    out->rawSteer = _rawSteer;
    out->rawLY = _rawLY;
    out->rawRX = _rawRX;
    out->rawRY = _rawRY;
    out->rawBrake = _rawBrake10;
    out->rawGas = _rawGas10;
    out->guidePressed = _guidePressed ? 1 : 0;
    out->hidButtons = _buttons;
    out->hidLT = _trigL;
    out->hidRT = _trigR;
    out->outLX = _lx;
    out->outLY = _ly;
    out->outRX = _rx;
    out->outRY = _ry;
    if (_lastInputMs && now >= _lastInputMs) {
        uint64_t age = now - _lastInputMs;
        out->inputAgeMs = age > 0xFFFFFFFEULL ? 0xFFFFFFFEu : (uint32_t)age;
    } else {
        out->inputAgeMs = 0xFFFFFFFFu;
    }
    IOLockUnlock(_lock);

    if (gConfigLock) IOLockLock(gConfigLock);
    cfg = gConfig;
    out->configGeneration = gConfigGeneration;
    if (gConfigLock) IOLockUnlock(gConfigLock);
    out->remapActive = configIsDefaultLocked(cfg) ? 0 : 1;
    return kIOReturnSuccess;
}

void HORIGIPWheel::ucGetLog(uint64_t offset, void *dst, uint32_t maxLen, uint32_t *copied)
{
    if (copied) *copied = 0;
    if (!dst || !copied || !maxLen || !gLogLock) return;
    IOLockLock(gLogLock);
    if (offset < gLogLen) {
        uint32_t n = gLogLen - (uint32_t)offset;
        if (n > maxLen) n = maxLen;
        memcpy(dst, gLogRing + offset, n);
        *copied = n;
    }
    IOLockUnlock(gLogLock);
}

void HORIGIPWheel::ucClearLog(void)
{
    if (!gLogLock) return;
    IOLockLock(gLogLock);
    gLogLen = 0;
    gLogRing[0] = 0;
    IOLockUnlock(gLogLock);
}

// ---------------------------------------------------------------------------
// Sleep/wake and link-stall recovery

struct HORIGIPResetJob {
    HORIGIPWheel *self;
    IOUSBHostDevice *device;
};

void HORIGIPWheel::watchdogFired(void)
{
    if (_dead) return;

    IOLockLock(_lock);
    bool recovering = _recovering;
    uint64_t last = _lastRxMs;
    IOLockUnlock(_lock);

    if (!recovering && last) {
        uint64_t now = continuousMs();
        if (now > last && (now - last) > kSilenceTimeoutMs) {
            LOG("watchdog: no data for %llu s, resetting USB device",
                (now - last) / 1000);
            startRecovery();
        }
    }

    if (_wdTimer) _wdTimer->setTimeoutMS(kWatchdogIntervalMs);
}

void HORIGIPWheel::startRecovery(void)
{
    if (_dead) return;

    IOUSBHostDevice *dev = NULL;
    IOLockLock(_lock);
    if (_recovering || _dead) {
        IOLockUnlock(_lock);
        return;
    }
    _recovering = true;
    if (_interface) {
        dev = _interface->getDevice();
        if (dev) dev->retain();
    }
    IOLockUnlock(_lock);

    if (!dev) {
        LOG("recovery: USB device not found");
        recoveryFinished(false);
        return;
    }

    HORIGIPResetJob *job = (HORIGIPResetJob *)IOMalloc(sizeof(HORIGIPResetJob));
    if (!job) {
        LOG("recovery: no memory");
        dev->release();
        recoveryFinished(false);
        return;
    }

    // Keep both objects alive while the reset thread runs; the reset also
    // terminates this instance together with the USB device.
    retain();
    job->self = this;
    job->device = dev;

    if (!IOCreateThread(&HORIGIPWheel::resetThread, job)) {
        LOG("recovery: could not start reset thread");
        dev->release();
        IOFree(job, sizeof(HORIGIPResetJob));
        // Clear _recovering while this instance is still retained, then drop
        // the self-reference last (avoids a use-after-free).
        recoveryFinished(false);
        release();
    }
}

// Runs on its own kernel thread: IOUSBHostDevice::reset() must not be called
// on the USB controller's workloop thread.
void HORIGIPWheel::resetThread(void *arg)
{
    HORIGIPResetJob *job = (HORIGIPResetJob *)arg;
    if (job) {
        HORIGIPWheel *self = job->self;
        IOUSBHostDevice *dev = job->device;
        IOFree(job, sizeof(HORIGIPResetJob));

        IOSleep(kResetDelayMs);
        IOReturn r = dev ? dev->reset() : kIOReturnNotAttached;
        LOG("recovery: USB device reset returned 0x%x", r);
        if (dev) dev->release();
        if (self) {
            // Normally the reset terminates this instance and a fresh one
            // takes over with a new handshake.  If this instance is still
            // alive, arm the watchdog again so a failed recovery is retried
            // after one more silence period.
            self->recoveryFinished(r == kIOReturnSuccess);
            self->release();
        }
    }
    IOExitThread();
}

void HORIGIPWheel::recoveryFinished(bool ok)
{
    IOLockLock(_lock);
    _recovering = false;
    _lastRxMs = continuousMs();
    IOLockUnlock(_lock);
    if (ok) LOG("recovery: USB device was reset");
}

// ---------------------------------------------------------------------------
// IOHIDDevice device description

IOReturn HORIGIPWheel::newReportDescriptor(IOMemoryDescriptor **descriptor) const
{
    IOBufferMemoryDescriptor *buffer = IOBufferMemoryDescriptor::inTaskWithOptions(
        kernel_task, 0, sizeof(HIDReportDescriptor));
    if (!buffer) return kIOReturnNoResources;

    buffer->writeBytes(0, HIDReportDescriptor, sizeof(HIDReportDescriptor));
    *descriptor = buffer;
    return kIOReturnSuccess;
}

OSNumber *HORIGIPWheel::newPrimaryUsagePageNumber() const
{
    return OSNumber::withNumber(0x01, 8); // Generic Desktop
}

OSNumber *HORIGIPWheel::newPrimaryUsageNumber() const
{
    return OSNumber::withNumber(0x05, 8); // Game Pad
}

// Present as an Xbox 360 Wired Controller (045e:028e) so macOS GameController,
// SDL and browsers use their built-in standard gamepad mapping.
OSNumber *HORIGIPWheel::newVendorIDNumber() const
{
    return OSNumber::withNumber(0x045e, 16);
}

OSNumber *HORIGIPWheel::newProductIDNumber() const
{
    return OSNumber::withNumber(0x028e, 16);
}

OSNumber *HORIGIPWheel::newVersionNumber() const
{
    return OSNumber::withNumber(0x0114, 16);
}

OSString *HORIGIPWheel::newManufacturerString() const
{
    return OSString::withCString("Microsoft");
}

OSString *HORIGIPWheel::newProductString() const
{
    return OSString::withCString("Xbox 360 Wired Controller");
}

OSString *HORIGIPWheel::newSerialNumberString() const
{
    IOService *dev = _interface ? _interface->getProvider() : NULL;
    if (dev) {
        OSString *s = OSDynamicCast(OSString, dev->getProperty("USB Serial Number"));
        if (s) return OSString::withCString(s->getCStringNoCopy());
    }
    return OSString::withCString("HORI-RWO-0001");
}

OSString *HORIGIPWheel::newTransportString() const
{
    return OSString::withCString("USB");
}

OSNumber *HORIGIPWheel::newLocationIDNumber() const
{
    if (!_interface) return NULL;
    OSNumber *number = OSDynamicCast(OSNumber, _interface->getProperty("locationID"));
    if (number) return OSNumber::withNumber(number->unsigned32BitValue(), 32);
    return NULL;
}
