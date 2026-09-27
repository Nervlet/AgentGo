#pragma once
#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <openssl/ssl.h>
#include "TunnelSocket.h"

namespace nervlet::ssh {
struct CloudflareOptions {
    std::string hostname, clientId, clientSecret, caDirectory;
    int port = 443; // Only the native fixture can override this; App always uses 443.
};
// Strict WSS byte-stream carrier: verifies TLS + hostname + Upgrade, never follows
// redirects, never logs response bodies/credentials, and never falls back to TCP.
class WebSocketTunnel {
public:
    explicit WebSocketTunnel(CloudflareOptions options);
    ~WebSocketTunnel();
    int connect();
    void cancel();
    void finish();
    std::string error();
private:
    void pump();
    void wait(bool writing, std::chrono::steady_clock::time_point deadline);
    void sendAll(const std::string& data);
    void sendFrame(unsigned char opcode, const unsigned char* data, size_t length);
    void fail(const char* message);
    void clearCredentials();
    CloudflareOptions options_;
    std::atomic<bool> stopped_{false};
    std::mutex mutex_;
    int fd_ = -1;
    std::string error_;
    SSL_CTX* context_ = nullptr;
    SSL* ssl_ = nullptr;
    std::shared_ptr<TunnelSocket> bridge_;
    std::thread worker_;
};
}
