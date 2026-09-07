#pragma once
#include <atomic>
#include <chrono>
#include <functional>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <string>
#include <libssh2.h>

namespace nervlet::ssh {
struct Snapshot {
    std::string phase, message, fingerprint, keyType, output;
};
class Session : public std::enable_shared_from_this<Session> {
public:
    Session(std::string hostname, int port, std::string directory);
    bool start();
    void cancel();
    bool trust(const std::string& fingerprint);
    bool authenticate(std::string username, std::string kind, std::string secret, std::string passphrase);
    bool write(std::string data);
    void resize(int columns, int rows);
    Snapshot drain();
private:
    void run();
    void phase(const std::string& phase, const std::string& message = "");
    void waitSocket(std::chrono::steady_clock::time_point deadline);
    void retry(const std::function<int()>& operation, const char* failure, int seconds = 15);
    int openSocket();
    void cleanup();
    static void keyboard(const char*, int, const char*, int, int prompts,
        const LIBSSH2_USERAUTH_KBDINT_PROMPT*, LIBSSH2_USERAUTH_KBDINT_RESPONSE*, void**);
    std::string hostname_, directory_;
    int port_;
    std::mutex mutex_, socketMutex_;
    std::condition_variable changed_;
    std::atomic<bool> stopped_{false};
    Snapshot snapshot_{"connecting", "正在建立 SSH 连接", "", "", ""};
    bool trusted_ = false, credentialsReady_ = false;
    std::string username_, kind_, secret_, passphrase_, input_, keyboardSecret_;
    int columns_ = 80, rows_ = 24, socket_ = -1;
    LIBSSH2_SESSION* session_ = nullptr;
    LIBSSH2_CHANNEL* channel_ = nullptr;
};
std::string base64(const std::string& bytes);
}
