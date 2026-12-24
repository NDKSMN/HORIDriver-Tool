/*
 * HORIGIPWheel - macOS kext for the HORI Racing Wheel Overdrive for Xbox Series X
 * (USB 0F0D:0151 / 0F0D:0152).
 *
 * The wheel is an Xbox GIP device (vendor-specific class FF/47/D0), not USB HID.
 * This driver speaks GIP over the interrupt endpoints and publishes a virtual
 * Xbox 360 Wired Controller (IOHIDDevice) so macOS and games see a gamepad.
 *
 * Version 1.0.0 includes the HORIDriver Tool user client: remapping, steering
 * sensitivity/calibration, live state and an in-kernel log ring.
 */

#ifndef HORIGIPWHEEL_H
#define HORIGIPWHEEL_H

#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOWorkLoop.h>
#include <IOKit/IOTimerEventSource.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/hid/IOHIDDevice.h>
#include <IOKit/usb/IOUSBHostInterface.h>
#include <IOKit/usb/IOUSBHostPipe.h>
#include <IOKit/usb/IOUSBHostDevice.h>
#include "HORIProtocol.h"

#define HORIGIPWheel_VERSION "1.0.1"

class HORIGIPWheel : public IOHIDDevice
{
    OSDeclareDefaultStructors(HORIGIPWheel)

public:
    // IOService
    virtual bool init(OSDictionary *dictionary = 0) APPLE_KEXT_OVERRIDE;
    virtual void free(void) APPLE_KEXT_OVERRIDE;
    virtual bool start(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual void stop(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual bool willTerminate(IOService *provider, IOOptionBits options) APPLE_KEXT_OVERRIDE;
    virtual IOReturn newUserClient(task_t owningTask, void *securityID, UInt32 type,
                                   OSDictionary *properties, IOUserClient **handler) APPLE_KEXT_OVERRIDE;

    // IOHIDDevice
    virtual bool handleStart(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual void handleStop(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual IOReturn newReportDescriptor(IOMemoryDescriptor **descriptor) const APPLE_KEXT_OVERRIDE;
    virtual OSNumber *newPrimaryUsagePageNumber() const APPLE_KEXT_OVERRIDE;
    virtual OSNumber *newPrimaryUsageNumber() const APPLE_KEXT_OVERRIDE;
    virtual OSNumber *newVendorIDNumber() const APPLE_KEXT_OVERRIDE;
    virtual OSNumber *newProductIDNumber() const APPLE_KEXT_OVERRIDE;
    virtual OSNumber *newVersionNumber() const APPLE_KEXT_OVERRIDE;
    virtual OSString *newManufacturerString() const APPLE_KEXT_OVERRIDE;
    virtual OSString *newProductString() const APPLE_KEXT_OVERRIDE;
    virtual OSString *newSerialNumberString() const APPLE_KEXT_OVERRIDE;
    virtual OSString *newTransportString() const APPLE_KEXT_OVERRIDE;
    virtual OSNumber *newLocationIDNumber() const APPLE_KEXT_OVERRIDE;

    // User client API (HORIUserClient)
    bool isDead(void) const { return _dead; }
    IOReturn ucGetInfo(HORIInfoBlob *out, uint32_t *outSize);
    IOReturn ucGetConfig(HORIConfigBlob *out);
    IOReturn ucApplyConfig(const HORIConfigBlob *in, bool saved);
    IOReturn ucGetState(HORIStateBlob *out);
    void ucGetLog(uint64_t offset, void *dst, uint32_t maxLen, uint32_t *copied);
    void ucClearLog(void);

private:
    IOUSBHostInterface *_interface;
    IOUSBHostPipe *_pipeIn;
    IOUSBHostPipe *_pipeOut;
    IOBufferMemoryDescriptor *_inBuf;
    IOBufferMemoryDescriptor *_reportBuf;
    IOLock *_lock;
    volatile bool _dead;
    bool _ifaceOpen;
    bool _initSent;
    bool _guidePressed;

    // Device identity for the app
    char _model[64];
    uint32_t _vendorId;
    uint32_t _productId;

    // GIP metadata chunk reassembly
    uint8_t *_chunkBuf;
    uint32_t _chunkLen;
    uint32_t _chunkAlloc;

    // Raw GIP input state
    uint16_t _gipButtons;
    uint32_t _rawBrake10;   // 0..1023
    uint32_t _rawGas10;     // 0..1023
    int16_t _rawSteer;
    int16_t _rawLY;
    int16_t _rawRX;
    int16_t _rawRY;

    // Final state sent to macOS (after remap + steering transform)
    uint16_t _buttons;
    uint8_t _trigL;
    uint8_t _trigR;
    int16_t _lx;
    int16_t _ly;
    int16_t _rx;
    int16_t _ry;

    // Diagnostics
    uint32_t _inputPackets;
    uint64_t _lastInputMs;
    bool _emitLogged;

    // Sleep/wake and link-stall recovery.  The wheel sends a status packet
    // every 20 s while it is healthy; a long silence means the wheel stopped
    // talking (for example after the Mac wakes from sleep).  The watchdog then
    // resets the USB device so it enumerates again and the GIP handshake runs.
    IOTimerEventSource *_wdTimer;
    uint64_t _lastRxMs;
    bool _recovering;
    void watchdogFired(void);
    void startRecovery(void);
    void recoveryFinished(bool ok);
    void closeInterface(void);
    static void resetThread(void *arg);

    // USB I/O
    void queueRead(void);
    static void readComplete(void *owner, void *parameter, IOReturn status, uint32_t bytesTransferred);
    void handleRead(IOReturn status, uint32_t bytesTransferred);
    static void writeComplete(void *owner, void *parameter, IOReturn status, uint32_t bytesTransferred);
    void writeRaw(const uint8_t *bytes, uint32_t len);

    // Outgoing GIP packets are queued and sent from a timer callback on the
    // workloop (not from inside the IN completion callback).
    enum { kTxQueueSize = 24 };
    IOTimerEventSource *_txTimer;
    uint8_t _txq[kTxQueueSize][64];
    uint32_t _txqLen[kTxQueueSize];
    uint32_t _txqHead;
    uint32_t _txqTail;
    uint32_t _txqCount;
    void enqueueTx(const uint8_t *bytes, uint32_t len);
    void txTimerFired(void);

    // GIP protocol
    uint8_t _outSeq;
    void sendGIP(uint8_t cmd, uint8_t opt, const uint8_t *payload, uint32_t plen);
    void sendAck(uint8_t cmd, uint8_t seq, uint32_t ackedLen, uint32_t remaining);
    void sendStartup(void);
    void processPacket(const uint8_t *data, uint32_t len);
    void dispatch(uint8_t cmd, uint8_t opt, const uint8_t *payload, uint32_t len);
    void handleGIPInput(const uint8_t *p, uint32_t len);

    // Remap + steering transform (caller holds _lock)
    void recomputeOutputLocked(void);
    bool configIsDefaultLocked(const HORIConfigBlob &cfg) const;

    // HID output
    void emitReport(void);
};

#endif // HORIGIPWHEEL_H
