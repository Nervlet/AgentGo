#pragma once
#include <atomic>
#include <chrono>
#include <functional>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <string>
#include <libssh2.h>
#include <libssh2_sftp.h>
#include <cstdint>
#include <openssl/types.h>

namespace nervlet::ssh {
struct ForwardRule {
    bool remote = false;
    std::string bindAddress = "127.0.0.1";
    int listenPort = 0;
    std::string targetHost = "127.0.0.1";
    int targetPort = 0;
};
struct Snapshot {
    std::string phase, message, fingerprint, keyType, output;
    std::string stderrOutput;
    int exitCode = -1;
    uint64_t bytesTransferred = 0;
    int64_t totalBytes = -1;
};
class Session : public std::enable_shared_from_this<Session> {
public:
    enum class Mode { Terminal, Exec, Upload, Forward, Download, TextFile, Pair, HiShellControl };
    Session(std::string hostname, int port, std::string target, Mode mode = Mode::Terminal, int permissions = 0600, uint64_t resumeOffset = 0);
    bool start();
    bool startHiShell(std::string key);
    void setForwardRule(ForwardRule rule) { forward_ = std::move(rule); }
    void cancel();
    bool trust(const std::string& fingerprint);
    bool authenticate(std::string username, std::string kind, std::string secret, std::string passphrase);
    bool write(std::string data);
    bool finishInput();
    void resize(int columns, int rows);
    Snapshot drain();
private:
    bool launch(void (Session::*worker)());
    void run();
    void runHiShell();
    void exchangeHiShell(SSL* stream);
    void runTerminal();
    void runExec();
    void runUpload();
    void runDownload();
    void runTextFile();
    void runForward();
    void openChannel();
    void requireAuthenticationConnection(int code);
    void phase(const std::string& phase, const std::string& message = "");
    void waitSocket(std::chrono::steady_clock::time_point deadline);
    void retry(const std::function<int()>& operation, const char* failure, int seconds = 15);
    int openSocket();
    void cleanup();
    static void keyboard(const char*, int, const char*, int, int prompts,
        const LIBSSH2_USERAUTH_KBDINT_PROMPT*, LIBSSH2_USERAUTH_KBDINT_RESPONSE*, void**);
    std::string hostname_, target_;
    int port_;
    Mode mode_;
    int permissions_;
    uint64_t resumeOffset_;
    ForwardRule forward_;
    std::mutex mutex_, socketMutex_;
    std::condition_variable changed_;
    std::atomic<bool> stopped_{false};
    Snapshot snapshot_{"connecting", "[AGENTGO_NATIVE:workspace_native_establishing_ssh_connection]", "", "", "", "", -1, 0};
    bool trusted_ = false, credentialsReady_ = false, inputEofRequested_ = false;
    std::string username_, kind_, secret_, passphrase_, input_, keyboardSecret_;
    int columns_ = 80, rows_ = 24, socket_ = -1;
    LIBSSH2_SESSION* session_ = nullptr;
    LIBSSH2_CHANNEL* channel_ = nullptr;
    LIBSSH2_SFTP* sftp_ = nullptr;
    LIBSSH2_SFTP_HANDLE* upload_ = nullptr;
};
std::string base64(const std::string& bytes);
}
