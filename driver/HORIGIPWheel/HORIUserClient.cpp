/*
 * HORIUserClient - user client glue.  All real work lives in HORIGIPWheel.
 */

#include <string.h>
#include <IOKit/IOLib.h>
#include "HORIUserClient.h"
#include "HORIGIPWheel.h"

#define super IOUserClient
OSDefineMetaClassAndStructors(HORIUserClient, IOUserClient)

bool HORIUserClient::init(void)
{
    if (!super::init()) return false;
    _wheel = NULL;
    return true;
}

bool HORIUserClient::initWithTask(task_t owningTask, void *securityToken, UInt32 type,
                                  OSDictionary *properties)
{
    if (!super::initWithTask(owningTask, securityToken, type, properties)) return false;
    return true;
}

bool HORIUserClient::start(IOService *provider)
{
    if (!super::start(provider)) return false;
    _wheel = OSDynamicCast(HORIGIPWheel, provider);
    if (!_wheel) return false;
    _wheel->retain();
    return true;
}

void HORIUserClient::stop(IOService *provider)
{
    if (_wheel) {
        _wheel->release();
        _wheel = NULL;
    }
    super::stop(provider);
}

void HORIUserClient::free(void)
{
    if (_wheel) {
        _wheel->release();
        _wheel = NULL;
    }
    super::free();
}

IOReturn HORIUserClient::clientClose(void)
{
    if (!isInactive()) terminate(0);
    return kIOReturnSuccess;
}

IOReturn HORIUserClient::clientDied(void)
{
    return clientClose();
}

IOReturn HORIUserClient::externalMethod(uint32_t selector, IOExternalMethodArguments *args,
                                        IOExternalMethodDispatch *dispatch,
                                        OSObject *target, void *reference)
{
    (void)dispatch;
    (void)target;
    (void)reference;

    if (!_wheel || !args) return kIOReturnNotAttached;
    if (_wheel->isDead()) return kIOReturnNotAttached;

    switch (selector) {
    case kHORISelGetInfo: {
        if (!args->structureOutput || args->structureOutputSize < HORI_INFO_SIZE) {
            return kIOReturnBadArgument;
        }
        uint32_t outSize = 0;
        IOReturn r = _wheel->ucGetInfo((HORIInfoBlob *)args->structureOutput, &outSize);
        if (r == kIOReturnSuccess) args->structureOutputSize = outSize;
        return r;
    }

    case kHORISelGetConfig: {
        if (!args->structureOutput || args->structureOutputSize < HORI_CONFIG_SIZE) {
            return kIOReturnBadArgument;
        }
        IOReturn r = _wheel->ucGetConfig((HORIConfigBlob *)args->structureOutput);
        if (r == kIOReturnSuccess) args->structureOutputSize = HORI_CONFIG_SIZE;
        return r;
    }

    case kHORISelApplyConfig:
    case kHORISelSetConfig: {
        if (!args->structureInput || args->structureInputSize != HORI_CONFIG_SIZE) {
            return kIOReturnBadArgument;
        }
        return _wheel->ucApplyConfig((const HORIConfigBlob *)args->structureInput,
                                     selector == kHORISelSetConfig);
    }

    case kHORISelGetState: {
        if (!args->structureOutput || args->structureOutputSize < HORI_STATE_SIZE) {
            return kIOReturnBadArgument;
        }
        IOReturn r = _wheel->ucGetState((HORIStateBlob *)args->structureOutput);
        if (r == kIOReturnSuccess) args->structureOutputSize = HORI_STATE_SIZE;
        return r;
    }

    case kHORISelGetLog: {
        if (args->scalarInputCount < 1 || !args->structureOutput) {
            return kIOReturnBadArgument;
        }
        uint64_t offset = args->scalarInput[0];
        uint32_t maxLen = args->structureOutputSize;
        if (maxLen > HORI_LOG_CHUNK_MAX) maxLen = HORI_LOG_CHUNK_MAX;
        uint32_t copied = 0;
        _wheel->ucGetLog(offset, args->structureOutput, maxLen, &copied);
        args->structureOutputSize = copied;
        return kIOReturnSuccess;
    }

    case kHORISelClearLog:
        _wheel->ucClearLog();
        return kIOReturnSuccess;

    default:
        return kIOReturnUnsupported;
    }
}
