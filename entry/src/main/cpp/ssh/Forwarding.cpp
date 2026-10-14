#include "Session.h"
#include <arpa/inet.h>
#include <cerrno>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <stdexcept>
#include <sys/socket.h>
#include <unistd.h>
#include <vector>

namespace nervlet::ssh {
namespace {
using Clock = std::chrono::steady_clock;
constexpr size_t BUFFER_SIZE = 32768;
constexpr size_t MAX_PEERS = 16;
void nonblocking(int fd) {
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
#ifdef SO_NOSIGPIPE
    int yes = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
#endif
}
struct Peer {
    int fd = -1;
    LIBSSH2_CHANNEL* channel = nullptr;
    bool connecting = false, socketEof = false, channelEof = false, sentEof = false, failed = false, closing = false, writeClosed = false;
    addrinfo* nextAddress = nullptr;
    std::string toChannel, toSocket;
    size_t channelOffset = 0, socketOffset = 0;
    Clock::time_point opened = Clock::now();
};
bool connectNext(Peer& peer) {
    if (peer.fd >= 0) ::close(peer.fd);
    peer.fd = -1; peer.connecting = false;
    while (peer.nextAddress) {
        auto address = peer.nextAddress; peer.nextAddress = address->ai_next;
        peer.fd = socket(address->ai_family, SOCK_STREAM, address->ai_protocol);
        if (peer.fd < 0) continue;
        nonblocking(peer.fd);
        int rc = ::connect(peer.fd, address->ai_addr, address->ai_addrlen);
        if (rc == 0 || errno == EINPROGRESS) {
            peer.connecting = rc != 0; peer.opened = Clock::now(); return true;
        }
        ::close(peer.fd); peer.fd = -1;
    }
    return false;
}
// All forwarding channels are owned and accessed by the SSH session worker only.
struct Resources {
    int listener = -1;
    LIBSSH2_LISTENER* remote = nullptr;
    LIBSSH2_SESSION* session;
    std::vector<Peer> peers;
    explicit Resources(LIBSSH2_SESSION* value) : session(value) { peers.reserve(MAX_PEERS); }
    ~Resources() {
        if (listener >= 0) ::close(listener);
        // Bound cleanup even when a peer or the SSH server disappeared.
        libssh2_session_set_blocking(session, 1); libssh2_session_set_timeout(session, 100);
        if (remote) libssh2_channel_forward_cancel(remote);
        for (auto& peer : peers) {
            if (peer.fd >= 0) ::close(peer.fd);
            if (peer.channel) libssh2_channel_free(peer.channel);
        }
        libssh2_session_set_blocking(session, 0);
    }
};
int localListener(const ForwardRule& rule) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_create_listening_port]");
    nonblocking(fd);
    int yes = 1; setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    sockaddr_in address{}; address.sin_family = AF_INET; address.sin_port = htons(rule.listenPort);
    inet_pton(AF_INET, rule.bindAddress.c_str(), &address.sin_addr);
    if (bind(fd, reinterpret_cast<sockaddr*>(&address), sizeof(address)) || listen(fd, 16)) {
        int error = errno; ::close(fd);
        throw std::runtime_error(error == EADDRINUSE ? "[AGENTGO_NATIVE:workspace_native_the_listening_port_is_in_use_choose_another]" : "[AGENTGO_NATIVE:workspace_native_could_not_listen_on_this_port_check_the]");
    }
    return fd;
}
}
void Session::runForward() {
    if ((forward_.bindAddress != "127.0.0.1" && forward_.bindAddress != "0.0.0.0") ||
        forward_.listenPort < 1 || forward_.listenPort > 65535 || forward_.targetPort < 1 || forward_.targetPort > 65535 ||
        forward_.targetHost.empty() || forward_.targetHost.size() > 253 ||
        forward_.targetHost.find_first_of(" \t\r\n/\0", 0, 6) != std::string::npos)
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_invalid_port_forwarding_parameters]");
    Resources resources(session_);
    addrinfo* addresses = nullptr;
    std::unique_ptr<addrinfo, decltype(&freeaddrinfo)> owned(nullptr, freeaddrinfo);
    if (forward_.remote) {
        // Resolve on the phone for -R; -L target names are resolved by the SSH server.
        addrinfo hints{}; hints.ai_family = AF_UNSPEC; hints.ai_socktype = SOCK_STREAM;
        if (getaddrinfo(forward_.targetHost.c_str(), std::to_string(forward_.targetPort).c_str(), &hints, &addresses))
            throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_resolve_the_phone_side_target_address]");
        owned.reset(addresses);
        int bound = 0;
        const auto deadline = Clock::now() + std::chrono::seconds(15);
        while (!stopped_ && !(resources.remote = libssh2_channel_forward_listen_ex(session_,
            forward_.bindAddress.c_str(), forward_.listenPort, &bound, 16))) {
            if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN)
                throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_remote_listener_failed_the_port_is_in_use]");
            waitSocket(deadline);
        }
    } else resources.listener = localListener(forward_);
    if (stopped_) return;
    phase("ready", "[AGENTGO_NATIVE:workspace_native_forwarding_started]");
    libssh2_keepalive_config(session_, 1, 15);
    auto keepalive = Clock::now();
    int pendingWrite = -1;
    while (!stopped_) {
        if (resources.peers.size() < MAX_PEERS && pendingWrite < 0) {
            Peer peer;
            if (forward_.remote) {
                peer.channel = libssh2_channel_forward_accept(resources.remote);
                if (peer.channel) {
                    peer.nextAddress = addresses; peer.failed = !connectNext(peer);
                    if (peer.failed) phase("ready", "[AGENTGO_NATIVE:workspace_native_phone_side_target_connection_failed_check_the_address]");
                    resources.peers.push_back(std::move(peer));
                } else if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN)
                    throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_ssh_forwarding_connection_interrupted_restart_forwarding]");
            } else {
                peer.fd = accept(resources.listener, nullptr, nullptr);
                if (peer.fd >= 0) {
                    nonblocking(peer.fd);
                    const auto deadline = Clock::now() + std::chrono::seconds(10);
                    try {
                        while (!(peer.channel = libssh2_channel_direct_tcpip_ex(session_, forward_.targetHost.c_str(),
                            forward_.targetPort, "127.0.0.1", 0))) {
                            if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN) break;
                            waitSocket(deadline);
                        }
                    } catch (...) { ::close(peer.fd); throw; }
                    if (!peer.channel) { ::close(peer.fd); phase("ready", "[AGENTGO_NATIVE:workspace_native_target_connection_failed_check_the_target_service_or]"); }
                    else { resources.peers.push_back(std::move(peer)); phase("ready", "[AGENTGO_NATIVE:workspace_native_forwarding_started]"); }
                }
            }
        }
        bool progress = false;
        for (size_t index = 0; index < resources.peers.size(); ++index) {
            auto& peer = resources.peers[index];
            if (peer.closing) {
                if (pendingWrite >= 0) continue;
                int rc = libssh2_channel_free(peer.channel);
                if (rc == LIBSSH2_ERROR_EAGAIN) continue;
                peer.channel = nullptr;
                if (peer.fd >= 0) ::close(peer.fd);
                resources.peers.erase(resources.peers.begin() + index); --index; progress = true;
                continue;
            }
            if (peer.connecting) {
                pollfd pfd{peer.fd, POLLOUT, 0};
                if (poll(&pfd, 1, 0) > 0) {
                    int error = 0; socklen_t length = sizeof(error);
                    peer.connecting = false;
                    if (getsockopt(peer.fd, SOL_SOCKET, SO_ERROR, &error, &length) != 0 || error != 0)
                        peer.failed = !connectNext(peer);
                } else if (Clock::now() - peer.opened > std::chrono::seconds(10)) peer.failed = !connectNext(peer);
                if (peer.failed) phase("ready", "[AGENTGO_NATIVE:workspace_native_phone_side_target_connection_failed_check_the_address]");
                if (peer.connecting && !peer.failed) continue;
            }
            char buffer[BUFFER_SIZE];
            if (!peer.failed && !peer.socketEof && peer.toChannel.empty()) {
                ssize_t n = recv(peer.fd, buffer, sizeof(buffer), 0);
                if (n > 0) { peer.toChannel.assign(buffer, n); progress = true; }
                else if (n == 0) peer.socketEof = true;
                else if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) peer.failed = true;
            }
            // A libssh2 write returning EAGAIN must resume with the same buffer first.
            if (!peer.failed && !peer.toChannel.empty() && (pendingWrite < 0 || pendingWrite == static_cast<int>(index))) {
                ssize_t n = libssh2_channel_write(peer.channel, peer.toChannel.data() + peer.channelOffset,
                    peer.toChannel.size() - peer.channelOffset);
                if (n > 0) {
                    pendingWrite = -1; peer.channelOffset += n; progress = true;
                    if (peer.channelOffset == peer.toChannel.size()) { peer.toChannel.clear(); peer.channelOffset = 0; }
                } else if (n == LIBSSH2_ERROR_EAGAIN) pendingWrite = static_cast<int>(index);
                else if (n < 0) { peer.failed = true; pendingWrite = -1; }
            }
            if (!peer.failed && !peer.channelEof && peer.toSocket.empty()) {
                ssize_t n = libssh2_channel_read(peer.channel, buffer, sizeof(buffer));
                if (n > 0) { peer.toSocket.assign(buffer, n); progress = true; }
                else if (n < 0 && n != LIBSSH2_ERROR_EAGAIN) peer.failed = true;
                else if (libssh2_channel_eof(peer.channel)) peer.channelEof = true;
            }
            if (!peer.failed && !peer.toSocket.empty()) {
#ifdef MSG_NOSIGNAL
                constexpr int flags = MSG_NOSIGNAL;
#else
                constexpr int flags = 0;
#endif
                ssize_t n = send(peer.fd, peer.toSocket.data() + peer.socketOffset, peer.toSocket.size() - peer.socketOffset, flags);
                if (n > 0) {
                    peer.socketOffset += n; progress = true;
                    if (peer.socketOffset == peer.toSocket.size()) { peer.toSocket.clear(); peer.socketOffset = 0; }
                } else if (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) peer.failed = true;
            }
            if (pendingWrite < 0 && !peer.failed && peer.socketEof && peer.toChannel.empty() && !peer.sentEof) {
                int rc = libssh2_channel_send_eof(peer.channel);
                if (rc == 0) peer.sentEof = true;
                else if (rc != LIBSSH2_ERROR_EAGAIN) peer.failed = true;
            }
            if (!peer.failed && peer.channelEof && peer.toSocket.empty() && !peer.writeClosed) {
                shutdown(peer.fd, SHUT_WR); peer.writeClosed = true;
            }
            if (peer.failed || (peer.sentEof && peer.channelEof && peer.toSocket.empty())) {
                if (peer.failed && pendingWrite == static_cast<int>(index))
                    throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_forwarding_connection_write_interrupted_restart_forwarding]");
                peer.closing = true; progress = true;
            }
        }
        if (pendingWrite < 0 && Clock::now() - keepalive >= std::chrono::seconds(15)) {
            int seconds = 0;
            retry([&] { return libssh2_keepalive_send(session_, &seconds); }, "[AGENTGO_NATIVE:workspace_native_ssh_forwarding_connection_is_not_responding]", 10);
            keepalive = Clock::now();
        }
        // Detect disconnects even with no forwarded traffic; never busy-spin on an idle listener.
        char byte;
        auto n = recv(socket_, &byte, 1, MSG_PEEK);
        if (n == 0 || (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR))
            throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_ssh_forwarding_disconnected_restart_forwarding]");
        if (!progress) {
            std::vector<pollfd> events;
            // An idle local listener does not call a libssh2 read operation. In
            // that case unread keepalive replies must not cause an immediate
            // POLLIN wakeup loop; disconnects are still detected above.
            bool readSsh = forward_.remote || pendingWrite >= 0;
            for (const auto& peer : resources.peers)
                if (peer.closing || (!peer.failed && !peer.channelEof && peer.toSocket.empty())) readSsh = true;
            short sshEvents = readSsh ? POLLIN : 0;
            if (libssh2_session_block_directions(session_) & LIBSSH2_SESSION_BLOCK_OUTBOUND) sshEvents |= POLLOUT;
            events.push_back({socket_, sshEvents, 0});
            if (resources.listener >= 0 && resources.peers.size() < MAX_PEERS && pendingWrite < 0)
                events.push_back({resources.listener, POLLIN, 0});
            for (const auto& peer : resources.peers) {
                if (peer.failed || peer.closing || peer.fd < 0) continue;
                short flags = 0;
                if (!peer.socketEof && peer.toChannel.empty()) flags |= POLLIN;
                if (peer.connecting || !peer.toSocket.empty()) flags |= POLLOUT;
                if (flags) events.push_back({peer.fd, flags, 0});
            }
            // cancel() shuts down the SSH socket, waking poll immediately.
            poll(events.data(), events.size(), 100);
        }
    }
}
}
