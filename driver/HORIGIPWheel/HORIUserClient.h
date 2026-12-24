/*
 * HORIUserClient - IOKit user client used by HORIDriver Tool to talk to the
 * driver (read live wheel state, apply remap/sensitivity settings, read logs).
 */

#ifndef HORIUSERCLIENT_H
#define HORIUSERCLIENT_H

#include <IOKit/IOUserClient.h>
#include "HORIProtocol.h"

class HORIGIPWheel;

class HORIUserClient : public IOUserClient
{
    OSDeclareDefaultStructors(HORIUserClient)

public:
    virtual bool init(void) APPLE_KEXT_OVERRIDE;
    virtual bool initWithTask(task_t owningTask, void *securityToken, UInt32 type,
                              OSDictionary *properties) APPLE_KEXT_OVERRIDE;
    virtual bool start(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual void stop(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual void free(void) APPLE_KEXT_OVERRIDE;
    virtual IOReturn clientClose(void) APPLE_KEXT_OVERRIDE;
    virtual IOReturn clientDied(void) APPLE_KEXT_OVERRIDE;
    virtual IOReturn externalMethod(uint32_t selector, IOExternalMethodArguments *arguments,
                                    IOExternalMethodDispatch *dispatch = NULL,
                                    OSObject *target = NULL, void *reference = NULL) APPLE_KEXT_OVERRIDE;

private:
    HORIGIPWheel *_wheel;
};

#endif /* HORIUSERCLIENT_H */
