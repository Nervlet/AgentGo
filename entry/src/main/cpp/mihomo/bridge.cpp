#include <napi/native_api.h>
#include <cstring>
#include <memory>
#include <string>

extern "C" char* AgentGoProxyCall(char* operation, char* first, char* second);
extern "C" void AgentGoProxyFree(char* result);

namespace {
constexpr size_t kSubscriptionLimit = 4 * 1024 * 1024 + 8192;
struct Job {
    napi_async_work work{};
    napi_deferred deferred{};
    std::string operation, first, second, result;
    ~Job() {
        // Subscription and ephemeral proxy credentials must not remain in reusable buffers.
        volatile char* bytes = first.empty() ? nullptr : first.data();
        for (size_t i = 0; i < first.size(); ++i) bytes[i] = 0;
        bytes = result.empty() ? nullptr : result.data();
        for (size_t i = 0; i < result.size(); ++i) bytes[i] = 0;
    }
};
bool readString(napi_env env, napi_value value, size_t limit, std::string& out) {
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok || length > limit) return false;
    out.resize(length + 1);
    if (napi_get_value_string_utf8(env, value, out.data(), out.size(), &length) != napi_ok) return false;
    out.resize(length);
    return out.find('\0') == std::string::npos;
}
void execute(napi_env, void* data) {
    auto job = static_cast<Job*>(data);
    char* value = AgentGoProxyCall(job->operation.data(), job->first.data(), job->second.data());
    job->result = value ? value : "__ERROR__:AGENTGO_PROXY_CORE_RESPONSE";
    if (value) AgentGoProxyFree(value);
}
void complete(napi_env env, napi_status status, void* data) {
    std::unique_ptr<Job> job(static_cast<Job*>(data));
    napi_value value;
    constexpr const char* marker = "__ERROR__:";
    const bool failed = status != napi_ok || job->result.rfind(marker, 0) == 0;
    if (failed) {
        const char* message = status != napi_ok ? "AGENTGO_PROXY_TASK_INCOMPLETE" : job->result.c_str() + std::strlen(marker);
        napi_value text; napi_create_string_utf8(env, message, NAPI_AUTO_LENGTH, &text);
        napi_create_error(env, nullptr, text, &value);
        napi_reject_deferred(env, job->deferred, value);
    } else {
        napi_create_string_utf8(env, job->result.data(), job->result.size(), &value);
        napi_resolve_deferred(env, job->deferred, value);
    }
    napi_delete_async_work(env, job->work);
}
napi_value invoke(napi_env env, napi_callback_info info) {
    size_t argc = 2; napi_value args[2]; void* operation = nullptr;
    napi_get_cb_info(env, info, &argc, args, nullptr, &operation);
    auto job = std::make_unique<Job>(); job->operation = static_cast<const char*>(operation);
    size_t expected = job->operation == "start" || job->operation == "normalize" || job->operation == "select" ? 1 : job->operation == "test" ? 2 : 0;
    if (argc != expected || (argc > 0 && !readString(env, args[0], expected == 1 && (job->operation == "start" || job->operation == "normalize") ? kSubscriptionLimit : 4096, job->first)) ||
        (argc > 1 && !readString(env, args[1], 4096, job->second))) {
        napi_throw_type_error(env, nullptr, "AGENTGO_PROXY_INVALID_ARGUMENT"); return nullptr;
    }
    napi_value promise, resource; napi_create_promise(env, &job->deferred, &promise);
    napi_create_string_utf8(env, "AgentGoProxy", NAPI_AUTO_LENGTH, &resource);
    if (napi_create_async_work(env, nullptr, resource, execute, complete, job.get(), &job->work) != napi_ok || napi_queue_async_work(env, job->work) != napi_ok) {
        napi_value message, error; napi_create_string_utf8(env, "AGENTGO_PROXY_TASK_START_FAILED", NAPI_AUTO_LENGTH, &message);
        napi_create_error(env, nullptr, message, &error); napi_reject_deferred(env, job->deferred, error);
        if (job->work) napi_delete_async_work(env, job->work);
    } else job.release();
    return promise;
}
napi_value init(napi_env env, napi_value exports) {
    napi_property_descriptor properties[] = {
        {"normalize", nullptr, invoke, nullptr, nullptr, nullptr, napi_default, const_cast<char*>("normalize")},
        {"start", nullptr, invoke, nullptr, nullptr, nullptr, napi_default, const_cast<char*>("start")},
        {"stop", nullptr, invoke, nullptr, nullptr, nullptr, napi_default, const_cast<char*>("stop")},
        {"status", nullptr, invoke, nullptr, nullptr, nullptr, napi_default, const_cast<char*>("status")},
        {"selectNode", nullptr, invoke, nullptr, nullptr, nullptr, napi_default, const_cast<char*>("select")},
        {"testNode", nullptr, invoke, nullptr, nullptr, nullptr, napi_default, const_cast<char*>("test")}
    };
    napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties); return exports;
}
napi_module module = {1, 0, nullptr, init, "agentgo_proxy", nullptr, {0}};
}
extern "C" __attribute__((constructor)) void RegisterAgentGoProxy() { napi_module_register(&module); }
