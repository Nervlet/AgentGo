#pragma once
#include <cstddef>
#include <memory>
#include <vector>

namespace nervlet::ssh {
// App-private socketpair, never a listening TCP port. The SSH worker owns the
// peer descriptor after start(); the ArkTS WebSocket pump owns this endpoint.
class TunnelSocket {
public:
    static std::shared_ptr<TunnelSocket> create(int& peer);
    ~TunnelSocket();
    std::vector<unsigned char> read();
    int write(const void* data, size_t size);
    bool ended() const { return ended_; }
    int fd() const { return fd_; }
private:
    explicit TunnelSocket(int fd) : fd_(fd) {}
    int fd_;
    bool ended_ = false;
};
}
