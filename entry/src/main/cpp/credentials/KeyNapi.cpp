#include "KeyNapi.h"
#include "KeyCodec.h"
#include <openssl/crypto.h>
#include <memory>
namespace {
struct Job {
    napi_async_work work{}; napi_deferred deferred{}; bool generate = false;
    std::string input, passphrase, error; nervlet::credentials::KeyMaterial result;
    ~Job() { OPENSSL_cleanse(input.data(), input.size()); OPENSSL_cleanse(passphrase.data(), passphrase.size()); }
};
void set(napi_env env, napi_value out, const char* name, const std::string& text) {
    napi_value value; napi_create_string_utf8(env, text.data(), text.size(), &value); napi_set_named_property(env, out, name, value);
}
std::string arg(napi_env env, napi_value value, size_t limit) {
    size_t size = 0; if (napi_get_value_string_utf8(env, value, nullptr, 0, &size) != napi_ok || size > limit) return {};
    std::string text(size, '\0'); napi_get_value_string_utf8(env, value, text.data(), size + 1, &size); return text;
}
void execute(napi_env, void* data) {
    auto job = static_cast<Job*>(data);
    try { job->result = job->generate ? nervlet::credentials::generateEd25519() : nervlet::credentials::inspectKey(job->input, job->passphrase); }
    catch (const std::exception& error) { job->error = error.what(); }
    catch (...) { job->error = "[AGENTGO_NATIVE:workspace_native_key_processing_failed]"; }
}
void complete(napi_env env, napi_status status, void* data) {
    std::unique_ptr<Job> job(static_cast<Job*>(data)); napi_value out;
    if (status != napi_ok || !job->error.empty()) {
        napi_value message; napi_create_string_utf8(env, job->error.empty() ? "[AGENTGO_NATIVE:workspace_native_key_processing_failed]" : job->error.c_str(), NAPI_AUTO_LENGTH, &message);
        napi_create_error(env, nullptr, message, &out); napi_reject_deferred(env, job->deferred, out);
    } else {
        napi_create_object(env, &out); set(env, out, "privateKey", job->result.privateKey);
        set(env, out, "publicKey", job->result.publicKey); set(env, out, "fingerprint", job->result.fingerprint); set(env, out, "algorithm", job->result.algorithm);
        napi_value encrypted; napi_get_boolean(env, job->result.encrypted, &encrypted); napi_set_named_property(env, out, "encrypted", encrypted);
        napi_resolve_deferred(env, job->deferred, out);
    }
    napi_delete_async_work(env, job->work);
}
napi_value start(napi_env env, napi_callback_info info, bool generate) {
    auto job = std::make_unique<Job>(); job->generate = generate;
    size_t argc = 2; napi_value args[2]; napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (!generate && argc == 2) { job->input = arg(env, args[0], 65536); job->passphrase = arg(env, args[1], 4096); }
    napi_value promise, name; napi_create_promise(env, &job->deferred, &promise); napi_create_string_utf8(env, "NervletKey", NAPI_AUTO_LENGTH, &name);
    if (napi_create_async_work(env, nullptr, name, execute, complete, job.get(), &job->work) != napi_ok || napi_queue_async_work(env, job->work) != napi_ok) {
        napi_value error, message; napi_create_string_utf8(env, "[AGENTGO_NATIVE:workspace_native_could_not_start_key_processing]", NAPI_AUTO_LENGTH, &message); napi_create_error(env, nullptr, message, &error);
        napi_reject_deferred(env, job->deferred, error); if (job->work) napi_delete_async_work(env, job->work);
    } else job.release();
    return promise;
}
napi_value generate(napi_env env, napi_callback_info info) { return start(env, info, true); }
napi_value inspect(napi_env env, napi_callback_info info) { return start(env, info, false); }
}
void registerKeyFunctions(napi_env env, napi_value exports) {
    napi_property_descriptor functions[] = {
        {"generateKey", nullptr, generate, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inspectKey", nullptr, inspect, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, 2, functions);
}
