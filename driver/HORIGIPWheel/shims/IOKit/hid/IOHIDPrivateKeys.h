/*
 * Shim for a private header that ships with the full Xcode kernel SDK but not
 * with the Command Line Tools SDK.  IOHIDDevice.h includes it only for legacy
 * key names; nothing in this driver uses those names.
 */
#ifndef _IOKIT_HID_IOHIDPRIVATEKEYS_H_
#define _IOKIT_HID_IOHIDPRIVATEKEYS_H_
#endif
