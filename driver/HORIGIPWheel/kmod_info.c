/*
 * kmod_info record that Xcode would normally generate for a kext.
 * Bundle identifier and version must match Info.plist.
 */
#include <mach/mach_types.h>

extern kern_return_t _start(kmod_info_t *ki, void *data);
extern kern_return_t _stop(kmod_info_t *ki, void *data);

__attribute__((visibility("default")))
KMOD_EXPLICIT_DECL(com.local.HORIGIPWheel, "1.0.2", _start, _stop)

/* IOKit-style kext: matching and start/stop are driven by IOService. */
__private_extern__ kmod_start_func_t *_realmain = 0;
__private_extern__ kmod_stop_func_t  *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
