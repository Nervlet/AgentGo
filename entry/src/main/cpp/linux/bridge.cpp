#include <napi/native_api.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <memory>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
#include <atomic>
#include <thread>
#include <cctype>
#include "terminal.h"

namespace {
constexpr size_t MAX_REPLY = 2 * 1024 * 1024;
std::mutex guestMutex, monitorMutex;
std::atomic<uint64_t> syncSequence { static_cast<uint64_t>(std::chrono::steady_clock::now().time_since_epoch().count()) & 0x1fffffffffffULL };
struct Socket {
    int fd = -1;
    ~Socket() { if (fd >= 0) close(fd); }
};
class Channel {
    Socket socket;
    std::string buffer;
    std::chrono::steady_clock::time_point deadline = std::chrono::steady_clock::now() + std::chrono::seconds(15);
    void wait(short events) {
        auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(deadline - std::chrono::steady_clock::now()).count();
        if (remaining <= 0) throw std::runtime_error("Linux control request timed out");
        pollfd entry { socket.fd, events, 0 };
        int result;
        do { result = poll(&entry, 1, static_cast<int>(remaining)); } while (result < 0 && errno == EINTR);
        if (result <= 0 || (entry.revents & (POLLERR | POLLNVAL))) throw std::runtime_error("Linux control connection unavailable");
    }
public:
    explicit Channel(const std::string &path) {
        sockaddr_un address {};
        if (path.empty() || path.size() >= sizeof(address.sun_path)) throw std::runtime_error("Invalid Linux control path");
        address.sun_family = AF_UNIX;
        memcpy(address.sun_path, path.c_str(), path.size() + 1);
        socket.fd = ::socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
        if (socket.fd < 0 || connect(socket.fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0)
            throw std::runtime_error("Linux is starting or has stopped");
        fcntl(socket.fd, F_SETFL, O_NONBLOCK);
    }
    void send(const std::string &data) {
        size_t offset = 0;
        while (offset < data.size()) {
            wait(POLLOUT);
            ssize_t count = ::send(socket.fd, data.data() + offset, data.size() - offset, MSG_NOSIGNAL);
            if (count < 0 && (errno == EAGAIN || errno == EINTR)) continue;
            if (count <= 0) throw std::runtime_error("Linux control write failed");
            offset += count;
        }
    }
    std::string line() {
        for (;;) {
            auto newline = buffer.find('\n');
            if (newline != std::string::npos) {
                std::string result = buffer.substr(0, newline); buffer.erase(0, newline + 1);
                auto start = result.find('{');
                if (start != std::string::npos) return result.substr(start);
                continue;
            }
            wait(POLLIN);
            char bytes[8192]; ssize_t count = recv(socket.fd, bytes, sizeof(bytes), 0);
            if (count < 0 && (errno == EAGAIN || errno == EINTR)) continue;
            if (count <= 0) throw std::runtime_error("Linux control connection closed");
            if (buffer.size() + count > MAX_REPLY) throw std::runtime_error("Linux response exceeds limit");
            buffer.append(bytes, count);
        }
    }
    std::string response() {
        for (int i = 0; i < 100; ++i) {
            auto value = line();
            if (value.find("\"return\"") != std::string::npos || value.find("\"error\"") != std::string::npos) return value;
        }
        throw std::runtime_error("Invalid Linux control response");
    }
};
struct Work { napi_async_work work; napi_deferred deferred; std::string path, channel, request, result, error; };
std::string stringArg(napi_env env, napi_value value) {
    size_t size = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &size) != napi_ok || size > MAX_REPLY)
        throw std::runtime_error("Invalid Linux argument");
    std::string result(size, '\0'); napi_get_value_string_utf8(env, value, result.data(), size + 1, &size);
    if (result.find('\0') != std::string::npos) throw std::runtime_error("Invalid Linux argument");
    return result;
}
napi_value request(napi_env env, napi_callback_info info) {
    size_t argc = 3; napi_value argv[3], promise, label;
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    auto data = std::make_unique<Work>();
    try {
        if (argc != 3) throw std::runtime_error("Linux request requires three arguments");
        data->path = stringArg(env, argv[0]); data->channel = stringArg(env, argv[1]); data->request = stringArg(env, argv[2]);
        if (data->channel != "guest" && data->channel != "monitor") throw std::runtime_error("Invalid Linux channel");
    } catch (const std::exception &error) { napi_throw_error(env, nullptr, error.what()); return nullptr; }
    napi_create_promise(env, &data->deferred, &promise);
    napi_create_string_utf8(env, "linuxRequest", NAPI_AUTO_LENGTH, &label);
    napi_create_async_work(env, nullptr, label, [](napi_env, void *raw) {
        auto &data = *static_cast<Work *>(raw);
        try {
            std::lock_guard<std::mutex> lock(data.channel == "guest" ? guestMutex : monitorMutex);
            Channel channel(data.path);
            if (data.channel == "monitor") {
                channel.line(); channel.send("{\"execute\":\"qmp_capabilities\"}\n"); channel.response();
            } else {
                // QGA documents this delimiter handshake for reconnecting after a lost response.
                const auto id = std::to_string(++syncSequence);
                channel.send(std::string(1, '\xff') + "{\"execute\":\"guest-sync-delimited\",\"arguments\":{\"id\":" + id + "}}\n");
                // Drain stale replies from a previous connection, including a previous handshake.
                for (;;) {
                    const auto response = channel.response(); std::string compact;
                    for (unsigned char c : response) if (!std::isspace(c)) compact += c;
                    if (compact == "{\"return\":" + id + "}") break;
                }
            }
            channel.send(data.request + "\n"); data.result = channel.response();
        } catch (const std::exception &error) { data.error = error.what(); }
    }, [](napi_env env, napi_status status, void *raw) {
        std::unique_ptr<Work> data(static_cast<Work *>(raw)); napi_value value;
        if (status != napi_ok && data->error.empty()) data->error = "Linux request cancelled";
        napi_create_string_utf8(env, data->error.empty() ? data->result.c_str() : data->error.c_str(), NAPI_AUTO_LENGTH, &value);
        if (data->error.empty()) napi_resolve_deferred(env, data->deferred, value);
        else { napi_value error; napi_create_error(env, nullptr, value, &error); napi_reject_deferred(env, data->deferred, error); }
        napi_delete_async_work(env, data->work);
    }, data.get(), &data->work);
    napi_queue_async_work(env, data->work); data.release(); return promise;
}
// HarmonyOS phones do not expose native child processes. Like HiSH, own one QEMU
// instance on a native worker for the lifetime of the App; QEMU cannot be reinitialized.
std::atomic<int> vmState { 0 }; // idle, running, stopped, failed
std::mutex stateMutex;
std::string vmError;
void launch(std::string options) {
    std::istringstream input(options); std::string directory, part;
    std::getline(input, directory);
    int log = open((directory + "/boot.log").c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    auto fail = [&](const std::string &error) {
        if (log >= 0) dprintf(log, "%s\n", error.c_str());
        { std::lock_guard<std::mutex> lock(stateMutex); vmError = error; }
        vmState = 3;
    };
    auto library = dlopen("libqemu-system-aarch64-tci.so", RTLD_NOW | RTLD_LOCAL);
    if (!library) { fail(std::string("QEMU load failed: ") + dlerror()); if (log >= 0) close(log); return; }
    auto entry = reinterpret_cast<int (*)(int, char **)>(dlsym(library, "qemu_system_entry"));
    if (!entry) { fail("QEMU entry missing"); if (log >= 0) close(log); return; }
    std::vector<std::string> values { "agentgo-linux" };
    while (std::getline(input, part)) values.push_back(part);
    std::vector<char *> argv;
    for (auto &value : values) argv.push_back(value.data()); argv.push_back(nullptr);
    if (log >= 0) dprintf(log, "Starting QEMU TCI worker\n");
    const int result = entry(static_cast<int>(values.size()), argv.data());
    if (log >= 0) { dprintf(log, "QEMU stopped: %d\n", result); close(log); }
    vmState = 2;
    // Do not dlclose: QEMU keeps global state and may still own cleanup callbacks.
}
napi_value start(napi_env env, napi_callback_info info) {
    size_t count = 1; napi_value arg, result;
    napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr);
    try {
        if (count != 1) throw std::runtime_error("Missing Linux startup options");
        const auto options = stringArg(env, arg);
        if (options.empty() || options[0] != '/' || options.find('\n') == std::string::npos)
            throw std::runtime_error("Invalid Linux startup options");
        int expected = 0;
        if (!vmState.compare_exchange_strong(expected, 1)) throw std::runtime_error("Linux was already initialized; restart AgentGo to start it again");
        try { std::thread(launch, options).detach(); }
        catch (...) { vmState = 0; throw; }
    } catch (const std::exception &error) { napi_throw_error(env, nullptr, error.what()); return nullptr; }
    napi_get_undefined(env, &result); return result;
}
napi_value initialize(napi_env env, napi_value exports) {
    napi_property_descriptor properties[] {
        { "request", nullptr, request, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "start", nullptr, start, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "state", nullptr, [](napi_env env, napi_callback_info) -> napi_value {
            const char *states[] = { "idle", "running", "stopped", "failed" }; napi_value value;
            napi_create_string_utf8(env, states[vmState.load()], NAPI_AUTO_LENGTH, &value); return value;
        }, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "lastError", nullptr, [](napi_env env, napi_callback_info) -> napi_value {
            std::lock_guard<std::mutex> lock(stateMutex); napi_value value;
            napi_create_string_utf8(env, vmError.c_str(), NAPI_AUTO_LENGTH, &value); return value;
        }, nullptr, nullptr, nullptr, napi_default, nullptr }
    };
    napi_define_properties(env, exports, 4, properties); registerLinuxTerminals(env, exports); return exports;
}
}
static napi_module module = { 1, 0, nullptr, initialize, "agentgo_linux", nullptr, { nullptr } };
extern "C" __attribute__((constructor)) void registerLinuxModule() { napi_module_register(&module); }
