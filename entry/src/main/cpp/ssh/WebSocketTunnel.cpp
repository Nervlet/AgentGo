#include "WebSocketTunnel.h"
#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <cctype>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <map>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdexcept>
#include <sys/socket.h>
#include <unistd.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/rand.h>
#include <openssl/x509v3.h>

namespace nervlet::ssh {
using Clock = std::chrono::steady_clock;
namespace {
constexpr size_t LIMIT = 1024 * 1024;
std::string encode(const unsigned char* bytes, size_t size) {
    std::string out(4 * ((size + 2) / 3), '\0');
    EVP_EncodeBlock(reinterpret_cast<unsigned char*>(out.data()), bytes, static_cast<int>(size)); return out;
}
std::string lower(std::string text) {
    std::transform(text.begin(), text.end(), text.begin(), [](unsigned char c) { return std::tolower(c); }); return text;
}
std::string trim(std::string text) {
    const auto begin = text.find_first_not_of(" \t");
    if (begin == std::string::npos) return {};
    return text.substr(begin, text.find_last_not_of(" \t") - begin + 1);
}
bool token(const std::string& input, const std::string& expected) {
    size_t start = 0;
    while (start < input.size()) {
        auto end = input.find(',', start);
        if (lower(trim(input.substr(start, end == std::string::npos ? end : end - start))) == expected) return true;
        if (end == std::string::npos) break;
        start = end + 1;
    }
    return false;
}
bool safeHeader(const std::string& value, size_t max) {
    return !value.empty() && value.size() <= max && std::all_of(value.begin(), value.end(), [](unsigned char c) { return c >= 33 && c <= 126; });
}
void loadTrust(SSL_CTX* ctx, const std::string& directory) {
    SSL_CTX_set_default_verify_paths(ctx);
    if (directory.empty()) return;
    // Harmony's certificate store is not required to use OpenSSL hashed filenames.
    DIR* dir = opendir(directory.c_str());
    if (!dir) throw std::runtime_error("无法读取系统 TLS 证书库");
    while (auto entry = readdir(dir)) {
        if (entry->d_name[0] == '.') continue;
        auto path = directory + "/" + entry->d_name;
        BIO* bio = BIO_new_file(path.c_str(), "rb");
        if (!bio) continue;
        bool found = false;
        while (auto cert = PEM_read_bio_X509(bio, nullptr, nullptr, nullptr)) {
            found = true; X509_STORE_add_cert(SSL_CTX_get_cert_store(ctx), cert); X509_free(cert);
        }
        if (!found) {
            BIO_reset(bio);
            if (auto cert = d2i_X509_bio(bio, nullptr)) { X509_STORE_add_cert(SSL_CTX_get_cert_store(ctx), cert); X509_free(cert); }
        }
        BIO_free(bio);
    }
    closedir(dir);
    ERR_clear_error();
}
}
WebSocketTunnel::WebSocketTunnel(CloudflareOptions options) : options_(std::move(options)) {}
WebSocketTunnel::~WebSocketTunnel() { finish(); }
void WebSocketTunnel::clearCredentials() {
    for (auto value : {&options_.clientId, &options_.clientSecret}) {
        if (!value->empty()) OPENSSL_cleanse(value->data(), value->size());
        value->clear();
    }
}
void WebSocketTunnel::cancel() {
    stopped_ = true;
    std::lock_guard<std::mutex> lock(mutex_);
    if (fd_ >= 0) shutdown(fd_, SHUT_RDWR);
}
void WebSocketTunnel::finish() {
    cancel();
    if (worker_.joinable()) worker_.join();
    bridge_.reset();
    if (ssl_) { SSL_free(ssl_); ssl_ = nullptr; }
    if (context_) { SSL_CTX_free(context_); context_ = nullptr; }
    std::lock_guard<std::mutex> lock(mutex_);
    if (fd_ >= 0) { close(fd_); fd_ = -1; }
    clearCredentials();
}
std::string WebSocketTunnel::error() { std::lock_guard<std::mutex> lock(mutex_); return error_; }
void WebSocketTunnel::fail(const char* message) { std::lock_guard<std::mutex> lock(mutex_); error_ = message; }
void WebSocketTunnel::wait(bool writing, Clock::time_point deadline) {
    if (stopped_) throw std::runtime_error("Cloudflare 连接已取消");
    if (Clock::now() >= deadline) throw std::runtime_error("Cloudflare 连接或传输超时，请重新连接");
    pollfd fd{fd_, static_cast<short>(writing ? POLLOUT : POLLIN), 0};
    if (poll(&fd, 1, 100) < 0 && errno != EINTR) throw std::runtime_error("Cloudflare 网络连接已中断");
    if (fd.revents & (POLLERR | POLLNVAL)) throw std::runtime_error("Cloudflare 网络连接已中断");
}
void WebSocketTunnel::sendAll(const std::string& data) {
    size_t offset = 0; const auto deadline = Clock::now() + std::chrono::seconds(20);
    while (offset < data.size()) {
        if (stopped_) throw std::runtime_error("Cloudflare 连接已取消");
        ERR_clear_error();
        int result = SSL_write(ssl_, data.data() + offset, static_cast<int>(data.size() - offset));
        if (result > 0) { offset += result; continue; }
        int error = SSL_get_error(ssl_, result);
        if (error != SSL_ERROR_WANT_READ && error != SSL_ERROR_WANT_WRITE) throw std::runtime_error("Cloudflare 数据发送失败");
        wait(error == SSL_ERROR_WANT_WRITE, deadline);
    }
}
void WebSocketTunnel::sendFrame(unsigned char opcode, const unsigned char* data, size_t length) {
    std::string frame; frame.push_back(static_cast<char>(0x80 | opcode));
    if (length < 126) frame.push_back(static_cast<char>(0x80 | length));
    else if (length <= 65535) {
        frame.push_back(static_cast<char>(0xfe)); frame.push_back(static_cast<char>(length >> 8)); frame.push_back(static_cast<char>(length));
    } else {
        frame.push_back(static_cast<char>(0xff));
        for (int shift = 56; shift >= 0; shift -= 8) frame.push_back(static_cast<char>(static_cast<uint64_t>(length) >> shift));
    }
    unsigned char mask[4];
    if (RAND_bytes(mask, sizeof(mask)) != 1) throw std::runtime_error("无法生成隧道随机数");
    frame.append(reinterpret_cast<char*>(mask), sizeof(mask));
    for (size_t i = 0; i < length; ++i) frame.push_back(static_cast<char>(data[i] ^ mask[i % 4]));
    sendAll(frame);
}
int WebSocketTunnel::connect() {
    // OpenSSL's socket BIO does not use MSG_NOSIGNAL on Linux. Only block SIGPIPE
    // in this dedicated SSH worker (and the pump thread it creates), not the App.
    sigset_t signals; sigemptyset(&signals); sigaddset(&signals, SIGPIPE);
    pthread_sigmask(SIG_BLOCK, &signals, nullptr);
    try {
        if (options_.hostname.empty() || options_.hostname.size() > 253 ||
            !std::all_of(options_.hostname.begin(), options_.hostname.end(), [](unsigned char c) { return std::isalnum(c) || c == '-' || c == '.'; }) ||
            !safeHeader(options_.clientId, 512) || !safeHeader(options_.clientSecret, 4096))
            throw std::runtime_error("Cloudflare 域名或 Service Token 无效");
        addrinfo hints{}, *addresses = nullptr; hints.ai_family = AF_UNSPEC; hints.ai_socktype = SOCK_STREAM;
        if (getaddrinfo(options_.hostname.c_str(), std::to_string(options_.port).c_str(), &hints, &addresses))
            throw std::runtime_error("无法解析 Cloudflare Tunnel 域名");
        std::unique_ptr<addrinfo, decltype(&freeaddrinfo)> owned(addresses, freeaddrinfo);
        const auto deadline = Clock::now() + std::chrono::seconds(20);
        bool connected = false;
        for (auto address = addresses; address && !stopped_; address = address->ai_next) {
            int fd = socket(address->ai_family, address->ai_socktype, address->ai_protocol);
            if (fd < 0) continue;
            if (fcntl(fd, F_SETFL, O_NONBLOCK) < 0 || fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) { close(fd); continue; }
#ifdef SO_NOSIGPIPE
            int yes = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
#endif
            { std::lock_guard<std::mutex> lock(mutex_); fd_ = fd; }
            int result = ::connect(fd, address->ai_addr, address->ai_addrlen);
            if (result < 0 && errno == EINPROGRESS) {
                // A black-holed IPv6 address must not consume the whole IPv4/TLS budget.
                const auto addressDeadline = std::min(deadline, Clock::now() + std::chrono::seconds(3));
                while (!stopped_ && Clock::now() < addressDeadline) {
                    pollfd p{fd, POLLOUT, 0};
                    if (poll(&p, 1, 100) > 0) { int error = 0; socklen_t size = sizeof(error);
                        result = getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0 && !error ? 0 : -1; break; }
                }
            }
            if (result == 0 && !stopped_) { connected = true; break; }
            { std::lock_guard<std::mutex> lock(mutex_); close(fd_); fd_ = -1; }
            if (Clock::now() >= deadline) break;
        }
        if (!connected) throw std::runtime_error("无法连接 Cloudflare Tunnel，请检查网络");
        context_ = SSL_CTX_new(TLS_client_method());
        if (!context_) throw std::runtime_error("无法创建 TLS 连接");
        SSL_CTX_set_min_proto_version(context_, TLS1_2_VERSION);
        SSL_CTX_set_verify(context_, SSL_VERIFY_PEER, nullptr); loadTrust(context_, options_.caDirectory);
        ssl_ = SSL_new(context_);
        if (!ssl_ || SSL_set_fd(ssl_, fd_) != 1 || SSL_set_tlsext_host_name(ssl_, options_.hostname.c_str()) != 1 ||
            SSL_set1_host(ssl_, options_.hostname.c_str()) != 1) throw std::runtime_error("无法配置 TLS 连接");
        SSL_set_hostflags(ssl_, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS);
        while (true) {
            if (stopped_) throw std::runtime_error("Cloudflare 连接已取消");
            ERR_clear_error();
            int result = SSL_connect(ssl_);
            if (result == 1) break;
            int error = SSL_get_error(ssl_, result);
            if (error != SSL_ERROR_WANT_READ && error != SSL_ERROR_WANT_WRITE) throw std::runtime_error("Cloudflare TLS 验证或握手失败");
            wait(error == SSL_ERROR_WANT_WRITE, deadline);
        }
        unsigned char random[16];
        if (RAND_bytes(random, sizeof(random)) != 1) throw std::runtime_error("无法生成隧道随机数");
        auto key = encode(random, sizeof(random));
        std::string request = "GET / HTTP/1.1\r\nHost: " + options_.hostname + "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: " + key +
            "\r\nCF-Access-Client-Id: " + options_.clientId + "\r\nCF-Access-Client-Secret: " + options_.clientSecret + "\r\nUser-Agent: AgentGo-Tunnel/1\r\n\r\n";
        clearCredentials();
        try { sendAll(request); } catch (...) { OPENSSL_cleanse(request.data(), request.size()); throw; }
        OPENSSL_cleanse(request.data(), request.size()); request.clear();
        // Read only the header; do not consume an immediately following SSH frame.
        std::string response;
        while (response.size() < 16384 && (response.size() < 4 || response.compare(response.size()-4, 4, "\r\n\r\n"))) {
            if (stopped_ || Clock::now() >= deadline) throw std::runtime_error("Cloudflare 握手已取消或超时");
            ERR_clear_error();
            char byte; int result = SSL_read(ssl_, &byte, 1);
            if (result == 1) { response.push_back(byte); continue; }
            int error = SSL_get_error(ssl_, result);
            if (error != SSL_ERROR_WANT_READ && error != SSL_ERROR_WANT_WRITE) throw std::runtime_error("Cloudflare 未返回有效的隧道握手");
            wait(error == SSL_ERROR_WANT_WRITE, deadline);
        }
        if (response.size() >= 16384) throw std::runtime_error("Cloudflare 握手响应过大");
        if (response.compare(0, 12, "HTTP/1.1 101") != 0 || (response[12] != ' ' && response[12] != '\r')) {
            // Never follow a Location header, including Access's interactive login redirects.
            if (response.compare(0, 10, "HTTP/1.1 3") == 0 || response.compare(0, 12, "HTTP/1.1 401") == 0 || response.compare(0, 12, "HTTP/1.1 403") == 0)
                throw std::runtime_error("Cloudflare Access 拒绝连接，请检查 Service Token 和 Service Auth 策略；本版不支持浏览器登录");
            throw std::runtime_error("Cloudflare 未升级为 SSH 隧道，请检查域名、Tunnel 和源站 SSH 服务");
        }
        std::map<std::string, std::string> headers;
        size_t at = response.find("\r\n") + 2;
        while (at + 2 < response.size()) {
            auto end = response.find("\r\n", at), colon = response.find(':', at);
            if (colon == std::string::npos || colon >= end) throw std::runtime_error("Cloudflare 握手头无效");
            auto name = lower(response.substr(at, colon-at));
            const bool critical = name == "sec-websocket-accept" || name == "upgrade" || name == "connection" ||
                name == "sec-websocket-extensions" || name == "sec-websocket-protocol";
            if (critical && headers.count(name)) throw std::runtime_error("Cloudflare 握手头重复");
            if (critical) headers[name] = trim(response.substr(colon+1, end-colon-1));
            at = end + 2;
        }
        auto challenge = key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
        unsigned char hash[EVP_MAX_MD_SIZE]; unsigned int length = 0;
        if (EVP_Digest(challenge.data(), challenge.size(), hash, &length, EVP_sha1(), nullptr) != 1 ||
            headers["sec-websocket-accept"] != encode(hash, length) || !token(headers["upgrade"], "websocket") ||
            !token(headers["connection"], "upgrade") || headers.count("sec-websocket-extensions") || headers.count("sec-websocket-protocol"))
            throw std::runtime_error("Cloudflare WebSocket 握手校验失败");
        int peer = -1; bridge_ = TunnelSocket::create(peer);
        if (!bridge_) throw std::runtime_error("无法创建隧道数据通道");
        try { worker_ = std::thread([this] { pump(); }); }
        catch (...) { close(peer); throw std::runtime_error("无法启动隧道转发"); }
        return peer;
    } catch (...) { clearCredentials(); throw; }
}
void WebSocketTunnel::pump() {
    try {
        std::vector<unsigned char> buffer, pending;
        size_t delivered = 0, fragmentedBytes = 0; bool fragment = false, awaitingPong = false;
        short tlsEvent = POLLIN;
        auto nextPing = Clock::now() + std::chrono::seconds(25), pongDeadline = nextPing;
        while (!stopped_) {
            if (awaitingPong && Clock::now() >= pongDeadline) throw std::runtime_error("Cloudflare 隧道心跳超时，请重新连接");
            if (!awaitingPong && Clock::now() >= nextPing) {
                sendFrame(9, nullptr, 0); awaitingPong = true; pongDeadline = Clock::now() + std::chrono::seconds(30);
            }
            if (delivered < pending.size()) {
                int count = bridge_->write(pending.data()+delivered, std::min<size_t>(65536, pending.size()-delivered));
                if (count < 0) break;
                delivered += count;
            }
            if (delivered == pending.size()) { pending.clear(); delivered = 0; }
            bool blocked = !pending.empty();
            // At most one frame is retained while SSH applies backpressure.
            while (!blocked && buffer.size() >= 2) {
                unsigned char first = buffer[0], second = buffer[1], opcode = first & 15;
                bool fin = first & 128, control = opcode >= 8;
                if ((first & 0x70) || (second & 0x80) || (opcode != 0 && opcode != 2 && opcode != 8 && opcode != 9 && opcode != 10))
                    throw std::runtime_error("Cloudflare 返回了无效的 WebSocket 帧");
                uint64_t size = second & 127; size_t header = 2;
                if (size == 126) {
                    if (buffer.size() < 4) break;
                    size = (buffer[2] << 8) | buffer[3]; header = 4;
                    if (size < 126) throw std::runtime_error("Cloudflare WebSocket 长度无效");
                } else if (size == 127) {
                    if (buffer.size() < 10) break;
                    size = 0; for (size_t i=2;i<10;++i) size = (size << 8) | buffer[i]; header = 10;
                    if (size <= 65535) throw std::runtime_error("Cloudflare WebSocket 长度无效");
                }
                if (size > LIMIT || (control && (!fin || size > 125)) || (opcode == 8 && size == 1))
                    throw std::runtime_error("Cloudflare WebSocket 帧过大或无效");
                if (buffer.size() < header + size) break;
                const auto data = buffer.data() + header;
                if (opcode == 8) { sendFrame(8, data, size); throw std::runtime_error("Cloudflare 隧道已关闭，请重新连接"); }
                if (opcode == 9) sendFrame(10, data, size);
                else if (opcode == 10) { awaitingPong = false; nextPing = Clock::now() + std::chrono::seconds(25); }
                else {
                    if ((opcode == 0 && !fragment) || (opcode == 2 && fragment)) throw std::runtime_error("Cloudflare WebSocket 分片无效");
                    fragmentedBytes += size;
                    if (fragmentedBytes > LIMIT) throw std::runtime_error("Cloudflare WebSocket 消息过大");
                    fragment = !fin; if (fin) fragmentedBytes = 0;
                    pending.assign(data, data + size); blocked = !pending.empty();
                }
                buffer.erase(buffer.begin(), buffer.begin() + header + size);
            }
            pollfd fds[2] = {{fd_, static_cast<short>(blocked ? 0 : tlsEvent), 0},
                {bridge_->fd(), static_cast<short>(POLLIN | (blocked ? POLLOUT : 0)), 0}};
            if (poll(fds, 2, (!blocked && SSL_pending(ssl_) > 0) ? 0 : 50) < 0 && errno != EINTR)
                throw std::runtime_error("Cloudflare 网络连接已中断");
            if (fds[1].revents & POLLIN) {
                auto output = bridge_->read();
                if (!output.empty()) sendFrame(2, output.data(), output.size());
                if (bridge_->ended()) break;
            }
            if (fds[1].revents & (POLLHUP | POLLERR | POLLNVAL)) break;
            if (!blocked && ((fds[0].revents & (tlsEvent | POLLHUP | POLLERR)) || SSL_pending(ssl_) > 0)) {
                std::array<unsigned char, 65536> bytes{};
                ERR_clear_error();
                int count = SSL_read(ssl_, bytes.data(), bytes.size());
                if (count > 0) {
                    tlsEvent = POLLIN;
                    buffer.insert(buffer.end(), bytes.begin(), bytes.begin()+count);
                    if (buffer.size() > LIMIT + 65546) throw std::runtime_error("Cloudflare 接收缓冲区超限");
                } else {
                    int error = SSL_get_error(ssl_, count);
                    tlsEvent = error == SSL_ERROR_WANT_WRITE ? POLLOUT : POLLIN;
                    if (error != SSL_ERROR_WANT_READ && error != SSL_ERROR_WANT_WRITE) throw std::runtime_error("Cloudflare 网络连接已中断，请重新连接");
                }
            }
        }
    } catch (const std::exception& e) { if (!stopped_) fail(e.what()); }
    shutdown(bridge_->fd(), SHUT_RDWR);
}
}
