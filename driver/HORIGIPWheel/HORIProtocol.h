/*
 * Shared protocol between HORIGIPWheel.kext and HORIDriver Tool.
 *
 * All multibyte fields are little-endian host order (x86_64).  Every blob has
 * a fixed size checked by both sides; the app encodes and decodes the bytes by
 * hand so C padding never matters.
 */

#ifndef HORIPROTOCOL_H
#define HORIPROTOCOL_H

#include <stdint.h>

#define HORI_ABI_VERSION        3u
#define HORI_CONFIG_VERSION     1u

#define HORI_INFO_MAGIC         0x48445249u  /* 'HDRI' */
#define HORI_STATE_MAGIC        0x48445354u  /* 'HDST' */

#define HORI_CONFIG_SIZE        44u
#define HORI_INFO_SIZE          124u
#define HORI_STATE_SIZE         104u

#define HORI_UC_TYPE            0x48495249u  /* 'HIRI' */

#define HORI_LOG_CHUNK_MAX      4000u
#define HORI_LOG_RING_SIZE      32768u

/* User client selectors */
enum {
    kHORISelGetInfo     = 0,  /* no input, HORIInfoBlob output */
    kHORISelGetConfig   = 1,  /* no input, HORIConfigBlob output */
    kHORISelApplyConfig = 2,  /* HORIConfigBlob input, live preview, no log */
    kHORISelSetConfig   = 3,  /* HORIConfigBlob input, apply + log "saved" */
    kHORISelGetState    = 4,  /* no input, HORIStateBlob output */
    kHORISelGetLog      = 5,  /* scalar input: byte offset; up to 4000 bytes out */
    kHORISelClearLog    = 6   /* no input, clears the driver log ring */
};

/* Logical controls, in the order used by remap[].  Keep in sync with the app. */
enum {
    HORI_CTL_A = 0,
    HORI_CTL_B,
    HORI_CTL_X,
    HORI_CTL_Y,
    HORI_CTL_LB,
    HORI_CTL_RB,
    HORI_CTL_START,
    HORI_CTL_BACK,
    HORI_CTL_LS,
    HORI_CTL_RS,
    HORI_CTL_DUP,
    HORI_CTL_DDOWN,
    HORI_CTL_DLEFT,
    HORI_CTL_DRIGHT,
    HORI_CTL_GUIDE,
    HORI_CTL_BRAKE,
    HORI_CTL_GAS,
    HORI_CONTROL_COUNT
};
#define HORI_CONTROL_NONE 255u

/*
 * Configuration blob, 44 bytes:
 *   0  u32 size (44)
 *   4  u32 version (1)
 *   8  u8  remap[17]   remap[source] = destination control, or 255 = disabled
 *  25  u8  pad[3]
 *  28  i16 steerCenter  raw steering value at straight-ahead
 *  30  i16 steerLeft    raw steering value at full left (normal)
 *  32  i16 steerRight   raw steering value at full right (normal)
 *  34  u16 deadzonePct10  0..500 = 0.0..50.0 % around center
 *  36  u16 rangeDeg       90..1080 steering lock-to-lock degrees
 *  38  u16 sensitivity    50..200 extra steering multiplier in percent
 *  40  u32 generation     set by the driver
 */
typedef struct {
    uint32_t size;
    uint32_t version;
    uint8_t  remap[HORI_CONTROL_COUNT];
    uint8_t  pad[3];
    int16_t  steerCenter;
    int16_t  steerLeft;
    int16_t  steerRight;
    uint16_t deadzonePct10;
    uint16_t rangeDeg;
    uint16_t sensitivity;
    uint32_t generation;
} HORIConfigBlob;

/*
 * Driver info blob, 124 bytes:
 *   0  u32 magic (HORI_INFO_MAGIC)
 *   4  u32 abiVersion
 *   8  u32 size (124)
 *  12  u32 flags (1 = wheel active, 2 = recovery running)
 *  16  u32 vendorId
 *  20  u32 productId
 *  24  char model[64]      UTF-8, NUL padded
 *  88  char version[24]    driver version, NUL padded
 * 112  u32 configGeneration
 * 116  u32 inputPackets
 * 120  u32 logLength       bytes in the driver log ring
 */
typedef struct {
    uint32_t magic;
    uint32_t abiVersion;
    uint32_t size;
    uint32_t flags;
    uint32_t vendorId;
    uint32_t productId;
    char     model[64];
    char     version[24];
    uint32_t configGeneration;
    uint32_t inputPackets;
    uint32_t logLength;
} HORIInfoBlob;

/*
 * Live state blob, 104 bytes (26 little-endian u32/i32 words):
 *   0  magic (HORI_STATE_MAGIC)   4  size (104)
 *   8  active                     12 inputAgeMs (0xFFFFFFFF = none yet)
 *  16  inputPackets               20 gipButtons (raw GIP bits)
 *  24  rawSteer (i32)             28 rawLY (i32)
 *  32  rawRX (i32)                36 rawRY (i32)
 *  40  rawBrake (0..1023)         44 rawGas (0..1023)
 *  48  guidePressed               52 hidButtons (final, after remap)
 *  56  hidLT (0..255)             60 hidRT (0..255)
 *  64  outLX (i32)                68 outLY (i32)
 *  72  outRX (i32)                76 outRY (i32)
 *  80  configGeneration           84 remapActive
 *  88  reserved[4]
 */
typedef struct {
    uint32_t magic;
    uint32_t size;
    uint32_t active;
    uint32_t inputAgeMs;
    uint32_t inputPackets;
    uint32_t gipButtons;
    int32_t  rawSteer;
    int32_t  rawLY;
    int32_t  rawRX;
    int32_t  rawRY;
    uint32_t rawBrake;
    uint32_t rawGas;
    uint32_t guidePressed;
    uint32_t hidButtons;
    uint32_t hidLT;
    uint32_t hidRT;
    int32_t  outLX;
    int32_t  outLY;
    int32_t  outRX;
    int32_t  outRY;
    uint32_t configGeneration;
    uint32_t remapActive;
    uint32_t reserved[4];
} HORIStateBlob;

#endif /* HORIPROTOCOL_H */
