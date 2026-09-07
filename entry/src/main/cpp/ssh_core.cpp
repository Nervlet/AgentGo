#include "napi/native_api.h"

namespace {
napi_value BackendStatus(napi_env env, napi_callback_info info) {
    napi_value result = nullptr;
    napi_create_string_utf8(env, "not-implemented", NAPI_AUTO_LENGTH, &result);
    return result;
}

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor descriptors[] = {
        { "backendStatus", nullptr, BackendStatus, nullptr, nullptr, nullptr, napi_default, nullptr }
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    return exports;
}
}

static napi_module sshCoreModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "ssh_core",
    .nm_priv = nullptr,
    .reserved = { 0 }
};

extern "C" __attribute__((constructor)) void RegisterSshCoreModule() {
    napi_module_register(&sshCoreModule);
}
