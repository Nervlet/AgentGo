#include "terminal.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <fcntl.h>
#include <cerrno>
#include <cstring>
#include <map>
#include <string>
#include <vector>

namespace {
// These sockets are nonblocking and only touched on the ArkTS thread. QEMU owns
// the other end; guest terminal lifetime is managed separately from view lifetime.
struct Stream { int fd; std::string pending; };
std::map<int, Stream> streams;
int sequence = 0;
constexpr size_t LIMIT = 65536;
napi_value fail(napi_env env, const char *message) { napi_throw_error(env, nullptr, message); return nullptr; }
bool flush(Stream &stream) {
    while (!stream.pending.empty()) {
        auto count = send(stream.fd, stream.pending.data(), stream.pending.size(), MSG_NOSIGNAL);
        if (count < 0 && errno == EINTR) continue;
        if (count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return true;
        if (count <= 0) return false;
        stream.pending.erase(0, count);
    }
    return true;
}
napi_value openStream(napi_env env, napi_callback_info info) {
    size_t argc = 1, length = 0; napi_value argv[1];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    sockaddr_un address {}; address.sun_family = AF_UNIX;
    if (argc != 1 || napi_get_value_string_utf8(env, argv[0], nullptr, 0, &length) != napi_ok ||
        !length || length >= sizeof(address.sun_path) || streams.size() >= 8) return fail(env, "Invalid Linux terminal path or terminal limit reached");
    napi_get_value_string_utf8(env, argv[0], address.sun_path, sizeof(address.sun_path), &length);
    if (strlen(address.sun_path) != length || address.sun_path[0] != '/') return fail(env, "Invalid Linux terminal path");
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return fail(env, "Cannot create Linux terminal socket");
    fcntl(fd, F_SETFL, O_NONBLOCK);
    if (connect(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0) { close(fd); return fail(env, "Linux terminal is unavailable"); }
    int id = ++sequence; streams.emplace(id, Stream {fd, {}});
    napi_value result; napi_create_int32(env, id, &result); return result;
}
napi_value pollStream(napi_env env, napi_callback_info info) {
    size_t argc = 1; napi_value argv[1]; int id = 0;
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc != 1 || napi_get_value_int32(env, argv[0], &id) != napi_ok || !streams.count(id)) return fail(env, "Linux terminal is closed");
    auto &stream = streams.at(id); bool closed = !flush(stream); std::vector<char> data(LIMIT); size_t size = 0;
    while (!closed && size < LIMIT) {
        auto count = recv(stream.fd, data.data() + size, LIMIT - size, 0);
        if (count < 0 && errno == EINTR) continue;
        if (count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) break;
        if (count <= 0) { closed = true; break; }
        size += count;
    }
    napi_value result, bytes, ended; void *buffer;
    napi_create_object(env, &result); napi_create_arraybuffer(env, size, &buffer, &bytes);
    if (size) memcpy(buffer, data.data(), size);
    napi_get_boolean(env, closed, &ended);
    napi_set_named_property(env, result, "output", bytes); napi_set_named_property(env, result, "closed", ended);
    return result;
}
napi_value writeStream(napi_env env, napi_callback_info info) {
    size_t argc = 2, size = 0; napi_value argv[2], result; int id = 0; void *buffer;
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc != 2 || napi_get_value_int32(env, argv[0], &id) != napi_ok || !streams.count(id) ||
        napi_get_arraybuffer_info(env, argv[1], &buffer, &size) != napi_ok) return fail(env, "Invalid Linux terminal input");
    auto &stream = streams.at(id);
    bool accepted = size <= LIMIT && stream.pending.size() + size <= LIMIT;
    if (accepted) { if (size) stream.pending.append(static_cast<const char *>(buffer), size); accepted = flush(stream); }
    napi_get_boolean(env, accepted, &result); return result;
}
napi_value closeStream(napi_env env, napi_callback_info info) {
    size_t argc = 1; napi_value argv[1], result; int id = 0;
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc == 1 && napi_get_value_int32(env, argv[0], &id) == napi_ok) {
        auto item = streams.find(id); if (item != streams.end()) { close(item->second.fd); streams.erase(item); }
    }
    napi_get_undefined(env, &result); return result;
}
}
void registerLinuxTerminals(napi_env env, napi_value exports) {
    napi_property_descriptor properties[] {
        {"terminalOpen", nullptr, openStream, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"terminalPoll", nullptr, pollStream, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"terminalWrite", nullptr, writeStream, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"terminalClose", nullptr, closeStream, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, 4, properties);
}
