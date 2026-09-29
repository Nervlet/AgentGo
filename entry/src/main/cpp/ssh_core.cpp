#include "napi/native_api.h"
#include "ssh/Session.h"
#include "ssh/WebSocketTunnel.h"
#include "credentials/KeyNapi.h"
#include <cmath>
#include <map>
#include <mutex>
#include <vector>
namespace {
std::mutex registryMutex;
std::map<int, std::shared_ptr<nervlet::ssh::Session>> sessions;
int nextId = 1;
std::string stringArg(napi_env env, napi_value value, size_t limit = 262144) {
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok || length > limit) return {};
    std::string result(length, '\0');
    napi_get_value_string_utf8(env, value, result.data(), length + 1, &length); return result;
}
int intArg(napi_env env, napi_value value) { int32_t n = 0; napi_get_value_int32(env, value, &n); return n; }
napi_value number(napi_env env, int value) { napi_value out; napi_create_int32(env, value, &out); return out; }
napi_value boolean(napi_env env, bool value) { napi_value out; napi_get_boolean(env, value, &out); return out; }
void property(napi_env env, napi_value object, const char* key, const std::string& value) {
    napi_value out; napi_create_string_utf8(env, value.data(), value.size(), &out); napi_set_named_property(env, object, key, out);
}
std::shared_ptr<nervlet::ssh::Session> find(int id) {
    std::lock_guard<std::mutex> lock(registryMutex); auto it = sessions.find(id);
    return it == sessions.end() ? nullptr : it->second;
}
napi_value Create(napi_env env, napi_callback_info info) {
    size_t argc = 3; napi_value args[3]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc != 3) return number(env, 0);
    auto host = stringArg(env, args[0], 253), directory = stringArg(env, args[2], 4096); int port = intArg(env, args[1]);
    if (host.empty() || host.find_first_of(" \r\n\t/") != std::string::npos || host.find('\0') != std::string::npos ||
        port < 1 || port > 65535 || directory.find_first_of("\r\n") != std::string::npos || directory.find('\0') != std::string::npos) return number(env, 0);
    std::lock_guard<std::mutex> lock(registryMutex);
    if (sessions.size() >= 16) return number(env, 0);
    auto session = std::make_shared<nervlet::ssh::Session>(host, port, directory);
    if (!session->start()) return number(env, 0);
    int id = nextId++; sessions[id] = session; return number(env, id);
}
napi_value CreateData(napi_env env, napi_callback_info info, nervlet::ssh::Session::Mode mode) {
    size_t argc = 5; napi_value args[5]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const bool upload = mode == nervlet::ssh::Session::Mode::Upload;
    if (upload ? (argc != 4 && argc != 5) : argc != 3) return number(env, 0);
    uint64_t resumeOffset = 0;
    if (upload && argc == 5) {
        napi_valuetype type;
        if (napi_typeof(env, args[4], &type) != napi_ok) return number(env, 0);
        if (type != napi_undefined) {
            double value = 0;
            if (napi_get_value_double(env, args[4], &value) != napi_ok || !std::isfinite(value) ||
                value < 0 || value > 9007199254740991.0 || std::floor(value) != value) return number(env, 0);
            resumeOffset = static_cast<uint64_t>(value);
        }
    }
    auto host = stringArg(env, args[0], 253), target = stringArg(env, args[2], mode == nervlet::ssh::Session::Mode::Upload ? 4096 : 65536);
    int port = intArg(env, args[1]);
    int permissions = mode == nervlet::ssh::Session::Mode::Upload ? intArg(env, args[3]) : 0600;
    if (host.empty() || host.find_first_of(" \r\n\t/") != std::string::npos || host.find('\0') != std::string::npos ||
        port < 1 || port > 65535 || target.empty() || target.find('\0') != std::string::npos) return number(env, 0);
    if (mode == nervlet::ssh::Session::Mode::Download && (target[0] != '/' || target.size() > 4096)) return number(env, 0);
    if (mode == nervlet::ssh::Session::Mode::TextFile && target.size() > 4096) return number(env, 0);
    if (mode == nervlet::ssh::Session::Mode::Upload &&
        (target[0] != '/' || target.find_first_of("\r\n") != std::string::npos ||
        (permissions != 0600 && permissions != 0700))) return number(env, 0);
    std::lock_guard<std::mutex> lock(registryMutex);
    if (sessions.size() >= 16) return number(env, 0);
    auto session = std::make_shared<nervlet::ssh::Session>(host, port, target, mode, permissions, resumeOffset);
    if (!session->start()) return number(env, 0);
    int id = nextId++; sessions[id] = session; return number(env, id);
}
// The endpoint remains the original SSH identity. Tunnel options never enter logs or snapshots.
napi_value CreateTunnel(napi_env env, napi_callback_info info) {
    size_t argc = 10; napi_value args[10]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc != 10) return number(env, 0);
    auto host = stringArg(env, args[0], 253), target = stringArg(env, args[2], 65536);
    int port = intArg(env, args[1]), mode = intArg(env, args[3]), permissions = intArg(env, args[4]);
    double offset = 0;
    if (host.empty() || host.find_first_of(" \r\n\t/") != std::string::npos || host.find('\0') != std::string::npos ||
        port < 1 || port > 65535 || (mode != 0 && mode != 1 && mode != 2 && mode != 4 && mode != 5) || target.find('\0') != std::string::npos ||
        napi_get_value_double(env, args[5], &offset) != napi_ok || !std::isfinite(offset) ||
        offset < 0 || offset > 9007199254740991.0 || std::floor(offset) != offset) return number(env, 0);
    if (mode != 2 && offset != 0) return number(env, 0);
    if (mode == 5 && target.size() > 4096) return number(env, 0);
    if (mode == 0 && (target.size() > 4096 || target.find_first_of("\r\n") != std::string::npos)) return number(env, 0);
    if (mode != 0 && target.empty()) return number(env, 0);
    if (mode == 4 && (target[0] != '/' || target.size() > 4096)) return number(env, 0);
    if (mode == 2 && (target.size() > 4096 || target[0] != '/' || target.find_first_of("\r\n") != std::string::npos ||
        (permissions != 0600 && permissions != 0700))) return number(env, 0);
    std::lock_guard<std::mutex> lock(registryMutex);
    if (sessions.size() >= 16) return number(env, 0);
    nervlet::ssh::CloudflareOptions options{stringArg(env, args[6], 253), stringArg(env, args[7], 512),
        stringArg(env, args[8], 4096), stringArg(env, args[9], 4096)};
    auto tunnel = std::make_shared<nervlet::ssh::WebSocketTunnel>(std::move(options));
    auto session = std::make_shared<nervlet::ssh::Session>(host, port, target,
        static_cast<nervlet::ssh::Session::Mode>(mode), permissions, static_cast<uint64_t>(offset), tunnel);
    if (!session->start()) return number(env, 0);
    int id = nextId++; sessions[id] = session; return number(env, id);
}
napi_value CreateExec(napi_env env, napi_callback_info info) { return CreateData(env, info, nervlet::ssh::Session::Mode::Exec); }
napi_value CreateForward(napi_env env, napi_callback_info info) {
    size_t argc = 11; napi_value args[11]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc != 7 && argc != 11) return number(env, 0);
    const auto host = stringArg(env, args[0], 253), direction = stringArg(env, args[2], 10);
    const int port = intArg(env, args[1]);
    nervlet::ssh::ForwardRule rule;
    rule.remote = direction == "remote"; rule.bindAddress = stringArg(env, args[3], 32);
    rule.listenPort = intArg(env, args[4]); rule.targetHost = stringArg(env, args[5], 253); rule.targetPort = intArg(env, args[6]);
    auto validHost = [](const std::string& value) { return !value.empty() && value.find_first_of(" \r\n\t/") == std::string::npos && value.find('\0') == std::string::npos; };
    if (!validHost(host) || !validHost(rule.targetHost) || port < 1 || port > 65535 ||
        (direction != "local" && direction != "remote") || (rule.bindAddress != "127.0.0.1" && rule.bindAddress != "0.0.0.0") ||
        rule.listenPort < 1 || rule.listenPort > 65535 || rule.targetPort < 1 || rule.targetPort > 65535) return number(env, 0);
    std::lock_guard<std::mutex> lock(registryMutex);
    if (sessions.size() >= 16) return number(env, 0);
    std::shared_ptr<nervlet::ssh::WebSocketTunnel> tunnel;
    if (argc == 11) {
        nervlet::ssh::CloudflareOptions options{stringArg(env, args[7], 253), stringArg(env, args[8], 512),
            stringArg(env, args[9], 4096), stringArg(env, args[10], 4096)};
        tunnel = std::make_shared<nervlet::ssh::WebSocketTunnel>(std::move(options));
    }
    auto session = std::make_shared<nervlet::ssh::Session>(host, port, "", nervlet::ssh::Session::Mode::Forward, 0600, 0, tunnel);
    session->setForwardRule(rule);
    if (!session->start()) return number(env, 0);
    int id = nextId++; sessions[id] = session; return number(env, id);
}
napi_value CreateUpload(napi_env env, napi_callback_info info) { return CreateData(env, info, nervlet::ssh::Session::Mode::Upload); }
napi_value CreateDownload(napi_env env, napi_callback_info info) { return CreateData(env, info, nervlet::ssh::Session::Mode::Download); }
napi_value CreateTextFile(napi_env env, napi_callback_info info) { return CreateData(env, info, nervlet::ssh::Session::Mode::TextFile); }
napi_value PollData(napi_env env, napi_callback_info info) {
    size_t argc = 1; napi_value args[1]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto session = argc ? find(intArg(env, args[0])) : nullptr;
    auto state = session ? session->drain() : nervlet::ssh::Snapshot{"closed", "已断开", "", "", "", "", -1, 0};
    napi_value out, transferred; napi_create_object(env, &out);
    property(env, out, "phase", state.phase); property(env, out, "message", state.message);
    property(env, out, "fingerprint", state.fingerprint); property(env, out, "keyType", state.keyType);
    property(env, out, "stdoutBase64", nervlet::ssh::base64(state.output));
    property(env, out, "stderrBase64", nervlet::ssh::base64(state.stderrOutput));
    napi_set_named_property(env, out, "exitCode", number(env, state.exitCode));
    napi_create_double(env, static_cast<double>(state.bytesTransferred), &transferred);
    napi_set_named_property(env, out, "bytesTransferred", transferred);
    napi_value total; napi_create_double(env, static_cast<double>(state.totalBytes), &total);
    napi_set_named_property(env, out, "totalBytes", total);
    return out;
}
napi_value WriteBytes(napi_env env, napi_callback_info info) {
    size_t argc = 2; napi_value args[2]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto session = argc == 2 ? find(intArg(env, args[0])) : nullptr;
    bool isBuffer = false; void* bytes = nullptr; size_t length = 0;
    if (!session || napi_is_arraybuffer(env, args[1], &isBuffer) != napi_ok || !isBuffer ||
        napi_get_arraybuffer_info(env, args[1], &bytes, &length) != napi_ok || length > 65536 || !length)
        return boolean(env, false);
    return boolean(env, session->write(std::string(static_cast<const char*>(bytes), length)));
}
napi_value FinishInput(napi_env env, napi_callback_info info) {
    size_t argc = 1; napi_value args[1]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto session = argc ? find(intArg(env, args[0])) : nullptr;
    return boolean(env, session && session->finishInput());
}
napi_value Poll(napi_env env, napi_callback_info info) {
    size_t argc = 1; napi_value args[1]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto session = argc ? find(intArg(env, args[0])) : nullptr;
    auto state = session ? session->drain() : nervlet::ssh::Snapshot{"closed", "已断开", "", "", "", "", -1, 0};
    napi_value out; napi_create_object(env, &out);
    property(env, out, "phase", state.phase); property(env, out, "message", state.message);
    property(env, out, "fingerprint", state.fingerprint); property(env, out, "keyType", state.keyType);
    property(env, out, "output", nervlet::ssh::base64(state.output)); return out;
}
napi_value Trust(napi_env env, napi_callback_info info) {
    size_t argc = 2; napi_value args[2]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto session = argc == 2 ? find(intArg(env, args[0])) : nullptr;
    return boolean(env, session && session->trust(stringArg(env, args[1], 128)));
}
napi_value Authenticate(napi_env env, napi_callback_info info) {
    size_t argc = 5; napi_value args[5]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto session = argc == 5 ? find(intArg(env, args[0])) : nullptr;
    return boolean(env, session && session->authenticate(stringArg(env, args[1], 128), stringArg(env, args[2], 20),
        stringArg(env, args[3]), stringArg(env, args[4], 4096)));
}
napi_value Write(napi_env env, napi_callback_info info) {
    size_t argc = 2; napi_value args[2]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto session = argc == 2 ? find(intArg(env, args[0])) : nullptr;
    return boolean(env, session && session->write(stringArg(env, args[1])));
}
napi_value Resize(napi_env env, napi_callback_info info) {
    size_t argc = 3; napi_value args[3]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto session = argc == 3 ? find(intArg(env, args[0])) : nullptr;
    if (session) session->resize(intArg(env, args[1]), intArg(env, args[2])); return boolean(env, session != nullptr);
}
napi_value Close(napi_env env, napi_callback_info info) {
    size_t argc = 1; napi_value args[1]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc) { std::lock_guard<std::mutex> lock(registryMutex); auto it = sessions.find(intArg(env, args[0]));
        if (it != sessions.end()) { it->second->cancel(); sessions.erase(it); } }
    return boolean(env, true);
}
napi_value Init(napi_env env, napi_value exports) {
    registerKeyFunctions(env, exports);
    napi_property_descriptor descriptors[] = {
        {"createForward", nullptr, CreateForward, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"createTunnel", nullptr, CreateTunnel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"createExec", nullptr, CreateExec, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"createUpload", nullptr, CreateUpload, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"createDownload", nullptr, CreateDownload, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"createTextFile", nullptr, CreateTextFile, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"pollData", nullptr, PollData, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"writeBytes", nullptr, WriteBytes, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"finishInput", nullptr, FinishInput, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"create", nullptr, Create, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"poll", nullptr, Poll, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"trust", nullptr, Trust, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"authenticate", nullptr, Authenticate, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"write", nullptr, Write, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"resize", nullptr, Resize, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"close", nullptr, Close, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors); return exports;
}
}
static napi_module sshCoreModule = { .nm_version = 1, .nm_flags = 0, .nm_filename = nullptr,
    .nm_register_func = Init, .nm_modname = "ssh_core", .nm_priv = nullptr, .reserved = {0} };
extern "C" __attribute__((constructor)) void RegisterSshCoreModule() { napi_module_register(&sshCoreModule); }
