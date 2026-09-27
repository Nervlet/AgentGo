#include "TunnelSocket.h"
#include <cerrno>
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>

namespace nervlet::ssh {
std::shared_ptr<TunnelSocket> TunnelSocket::create(int& peer) {
    peer = -1;
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair) != 0) return nullptr;
    for (int fd : pair) {
        if (fcntl(fd, F_SETFL, O_NONBLOCK) < 0 || fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) {
            close(pair[0]); close(pair[1]); return nullptr;
        }
#ifdef SO_NOSIGPIPE
        int enabled = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, sizeof(enabled));
#endif
    }
    peer = pair[0];
    return std::shared_ptr<TunnelSocket>(new TunnelSocket(pair[1]));
}
TunnelSocket::~TunnelSocket() { shutdown(fd_, SHUT_RDWR); close(fd_); }
std::vector<unsigned char> TunnelSocket::read() {
    std::vector<unsigned char> bytes(65536);
    ssize_t count;
    do { count = recv(fd_, bytes.data(), bytes.size(), 0); } while (count < 0 && errno == EINTR);
    if (count == 0 || (count < 0 && errno != EAGAIN && errno != EWOULDBLOCK)) ended_ = true;
    bytes.resize(count > 0 ? static_cast<size_t>(count) : 0);
    return bytes;
}
int TunnelSocket::write(const void* data, size_t size) {
    if (ended_ || !size || size > 65536) return -1;
    int flags = 0;
#ifdef MSG_NOSIGNAL
    flags = MSG_NOSIGNAL;
#endif
    ssize_t count;
    do { count = send(fd_, data, size, flags); } while (count < 0 && errno == EINTR);
    if (count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return 0;
    if (count <= 0) { ended_ = true; return -1; }
    return static_cast<int>(count);
}
}
