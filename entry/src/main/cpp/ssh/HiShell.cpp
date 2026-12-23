#include "Session.h"
#include <openssl/ssl.h>
#include <openssl/err.h>
#include <arpa/inet.h>
#include <charconv>
#include <cstring>
#include <poll.h>
#include <stdexcept>

namespace nervlet::ssh {
namespace {
using Clock = std::chrono::steady_clock;
constexpr auto unavailable = "[AGENTGO_NATIVE:workspace_native_hishell_offline]";
constexpr auto linkError = "[AGENTGO_NATIVE:workspace_native_hishell_channel_error]";
constexpr auto pairingError = "[AGENTGO_NATIVE:workspace_native_hishell_pair_error]";
constexpr auto closed = "[AGENTGO_NATIVE:workspace_native_disconnected]";

struct Identity { const char* name; const std::string& key; };
unsigned int supplyKey(SSL* tls, const char*, char* id, unsigned int idSize, unsigned char* key, unsigned int capacity) {
    const auto& auth = *static_cast<const Identity*>(SSL_get_app_data(tls));
    if (strlen(auth.name) >= idSize || auth.key.size() > capacity) return 0;
    std::strcpy(id, auth.name);
    std::memcpy(key, auth.key.data(), auth.key.size());
    return static_cast<unsigned int>(auth.key.size());
}

// type + unsigned big-endian length + payload, one TLS connection per channel.
std::string frame(char type, const std::string& payload) {
    uint32_t size = htonl(static_cast<uint32_t>(payload.size()));
    std::string result(1, type);
    result.append(reinterpret_cast<char*>(&size), 4);
    return result.append(payload);
}
uint64_t decimal(const std::string& value) {
    uint64_t result = 0;
    const auto end = value.data() + value.size();
    const auto parsed = std::from_chars(value.data(), end, result);
    if (parsed.ec != std::errc() || parsed.ptr != end || result > 9007199254740991ULL) throw std::runtime_error(linkError);
    return result;
}
}

bool Session::startHiShell(std::string key) {
    if (hostname_ != "127.0.0.1" || mode_ == Mode::Forward || key.size() != (mode_ == Mode::Pair ? 32 : 64) ||
        key.find_first_not_of("0123456789abcdef") != std::string::npos) return false;
    secret_ = std::move(key);
    phase("connecting", "[AGENTGO_NATIVE:workspace_native_hishell_connecting]");
    return launch(&Session::runHiShell);
}

void Session::runHiShell() {
    try {
        try { openSocket(); } catch (...) { throw std::runtime_error(unavailable); }
        std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)> context(SSL_CTX_new(TLS_client_method()), SSL_CTX_free);
        if (!context || !SSL_CTX_set_min_proto_version(context.get(), TLS1_3_VERSION) ||
            !SSL_CTX_set_ciphersuites(context.get(), "TLS_AES_128_GCM_SHA256")) throw std::runtime_error(linkError);
        SSL_CTX_set_psk_client_callback(context.get(), supplyKey);
        SSL_CTX_set_verify(context.get(), SSL_VERIFY_PEER, nullptr);
        Identity identity{mode_ == Mode::Pair ? "pair" : "agentgo-v1", secret_};
        std::unique_ptr<SSL, decltype(&SSL_free)> tls(SSL_new(context.get()), SSL_free);
        if (!tls || !SSL_set_fd(tls.get(), socket_)) throw std::runtime_error(linkError);
        SSL_set_app_data(tls.get(), &identity);
        const auto limit = Clock::now() + std::chrono::seconds(6);
        for (;;) {
            ERR_clear_error();
            const int rc = SSL_connect(tls.get());
            if (rc == 1) break;
            const int reason = SSL_get_error(tls.get(), rc);
            if (stopped_ || Clock::now() >= limit || (reason != SSL_ERROR_WANT_WRITE && reason != SSL_ERROR_WANT_READ))
                throw std::runtime_error(pairingError);
            pollfd fd{socket_, static_cast<short>(reason == SSL_ERROR_WANT_WRITE ? POLLOUT : POLLIN), 0};
            poll(&fd, 1, 100);
        }
        // Never fall back to a certificate-only handshake with an unrelated local listener.
        if (!SSL_session_reused(tls.get()) || SSL_get0_peer_certificate(tls.get())) throw std::runtime_error(pairingError);
        exchangeHiShell(tls.get());
    } catch (const std::exception& error) {
        phase(stopped_ ? "closed" : "error", stopped_ ? closed : error.what());
    }
    cleanup();
}

void Session::exchangeHiShell(SSL* tls) {
    const char kind = mode_ == Mode::HiShellControl ? 'S' : mode_ == Mode::Pair ? 'P' : mode_ == Mode::Terminal ? 'T' : mode_ == Mode::Upload ? 'U' :
        mode_ == Mode::Download ? 'D' : mode_ == Mode::TextFile ? 'F' : 'C';
    std::string pending = frame(kind, std::to_string(resumeOffset_) + "\n" + target_);
    std::string received;
    int cols = 0, rows = 0;
    bool ended = false, ready = false;
    auto deadline = Clock::now() + std::chrono::seconds(12);
    while (!stopped_) {
        bool room;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            room = snapshot_.output.size() + snapshot_.stderrOutput.size() < 2 * 1024 * 1024;
            if (pending.empty() && ready) {
                if (kind == 'T' && (cols != columns_ || rows != rows_)) {
                    cols = columns_; rows = rows_;
                    pending = frame('W', std::to_string(cols) + " " + std::to_string(rows));
                } else if (!input_.empty()) {
                    pending = frame('I', input_);
                    OPENSSL_cleanse(input_.data(), input_.size()); input_.clear();
                } else if (inputEofRequested_ && !ended) {
                    pending = frame('E', ""); ended = true;
                }
            }
        }
        if (!ready && Clock::now() > deadline) throw std::runtime_error(linkError);
        short events = room ? POLLIN : 0;
        if (!pending.empty()) {
            ERR_clear_error();
            const int sent = SSL_write(tls, pending.data(), static_cast<int>(pending.size()));
            if (sent > 0) {
                OPENSSL_cleanse(pending.data(), pending.size());
                pending.clear();
            } else {
                const int reason = SSL_get_error(tls, sent);
                if (reason == SSL_ERROR_WANT_WRITE) events |= POLLOUT;
                else if (reason != SSL_ERROR_WANT_READ) throw std::runtime_error(linkError);
            }
        }
        if (room) {
            char bytes[32768];
            ERR_clear_error();
            const int n = SSL_read(tls, bytes, sizeof(bytes));
            if (n > 0) {
                received.append(bytes, n);
                size_t offset = 0;
                while (received.size() - offset >= 5) {
                    uint32_t size;
                    std::memcpy(&size, received.data() + offset + 1, 4);
                    size = ntohl(size);
                    if (size > 262144) throw std::runtime_error(linkError);
                    if (received.size() - offset < size + 5) break;
                    const char type = received[offset];
                    const std::string value = received.substr(offset + 5, size);
                    offset += 5 + size;
                    std::lock_guard<std::mutex> lock(mutex_);
                    if (type == 'R' && !ready) {
                        ready = true;
                        snapshot_.phase = "ready";
                        snapshot_.message = "[AGENTGO_NATIVE:workspace_native_connected]";
                        if (kind == 'D') snapshot_.totalBytes = static_cast<int64_t>(decimal(value));
                    } else if (type == 'O' && ready) {
                        snapshot_.output += value;
                        if (kind == 'D') snapshot_.bytesTransferred += size;
                    } else if (type == 'E' && ready) snapshot_.stderrOutput += value;
                    else if (type == 'B' && kind == 'U' && ready) snapshot_.bytesTransferred = decimal(value);
                    else if (type == 'X' && ready) {
                        const auto code = decimal(value);
                        if (code > 255) throw std::runtime_error(linkError);
                        snapshot_.exitCode = static_cast<int>(code);
                        snapshot_.phase = "closed"; snapshot_.message = closed; return;
                    } else if (type == '!' && value == "python") throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_hishell_python]");
                    else if (type == '!' && value == "conflict") throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_hishell_conflict]");
                    else throw std::runtime_error(linkError);
                }
                received.erase(0, offset);
                continue;
            }
            const int reason = SSL_get_error(tls, n);
            if (reason == SSL_ERROR_WANT_WRITE) events |= POLLOUT;
            else if (reason != SSL_ERROR_WANT_READ) throw std::runtime_error(linkError);
        }
        pollfd fd{socket_, events, 0};
        poll(&fd, 1, 10);
    }
    phase("closed", closed);
}
}
