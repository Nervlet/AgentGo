#include "Session.h"
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <algorithm>
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <stdexcept>
#include <sys/socket.h>
#include <thread>
#include <unistd.h>
#ifdef NERVLET_HARMONY
#include <hilog/log.h>
#endif

namespace nervlet::ssh {
using Clock = std::chrono::steady_clock;
static constexpr size_t OUTPUT_LIMIT = 2 * 1024 * 1024;
static void eraseSecret(std::string& value) {
    if (!value.empty()) OPENSSL_cleanse(value.data(), value.size());
    value.clear();
}
std::string base64(const std::string& bytes) {
    if (bytes.empty()) return {};
    std::string encoded(4 * ((bytes.size() + 2) / 3), '\0');
    EVP_EncodeBlock(reinterpret_cast<unsigned char*>(encoded.data()),
        reinterpret_cast<const unsigned char*>(bytes.data()), static_cast<int>(bytes.size()));
    return encoded;
}
static std::string quote(const std::string& value) {
    std::string result = "'";
    for (char ch : value) result += ch == '\'' ? "'\\''" : std::string(1, ch);
    return result + "'";
}
Session::Session(std::string hostname, int port, std::string target, Mode mode, int permissions, uint64_t resumeOffset)
    : hostname_(std::move(hostname)), target_(std::move(target)), port_(port), mode_(mode),
      permissions_(permissions), resumeOffset_(resumeOffset) {}
bool Session::start() { return launch(&Session::run); }
bool Session::launch(void (Session::*worker)()) {
    // Count workers, including cancelled DNS lookups which have not returned yet.
    static std::atomic<int> workers{0};
    if (workers.fetch_add(1) >= 16) { --workers; return false; }
    try { std::thread([self = shared_from_this(), worker] { (self.get()->*worker)(); --workers; }).detach(); }
    catch (...) { --workers; return false; }
    return true;
}
void Session::phase(const std::string& value, const std::string& message) {
    std::lock_guard<std::mutex> lock(mutex_);
    snapshot_.phase = value; snapshot_.message = message;
}
void Session::cancel() {
    stopped_ = true;
    { std::lock_guard<std::mutex> lock(socketMutex_); if (socket_ >= 0) shutdown(socket_, SHUT_RDWR); }
    changed_.notify_all();
}
bool Session::trust(const std::string& fingerprint) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (snapshot_.phase != "verify" || fingerprint != snapshot_.fingerprint) return false;
    trusted_ = true; changed_.notify_all(); return true;
}
bool Session::authenticate(std::string username, std::string kind, std::string secret, std::string passphrase) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (snapshot_.phase != "auth" || credentialsReady_ || username.empty() || secret.empty() ||
        (kind != "password" && kind != "privateKey")) {
        eraseSecret(secret); eraseSecret(passphrase); return false;
    }
    username_ = std::move(username); kind_ = std::move(kind);
    secret_ = std::move(secret); passphrase_ = std::move(passphrase);
    // Publish submission before returning so a fast retry cannot look like the previous auth snapshot.
    snapshot_.phase = "authenticating";
    snapshot_.message = "[AGENTGO_NATIVE:workspace_native_authenticating]";
    credentialsReady_ = true; changed_.notify_all(); return true;
}
bool Session::write(std::string data) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (mode_ == Mode::Forward || snapshot_.phase != "ready" || inputEofRequested_ || input_.size() + data.size() > 262144) { eraseSecret(data); return false; }
    input_ += data; eraseSecret(data); changed_.notify_all(); return true;
}
bool Session::finishInput() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (mode_ == Mode::Terminal || mode_ == Mode::Forward || snapshot_.phase != "ready") return false;
    inputEofRequested_ = true; changed_.notify_all(); return true;
}
void Session::resize(int columns, int rows) {
    if (mode_ != Mode::Terminal) return;
    std::lock_guard<std::mutex> lock(mutex_);
    columns_ = std::clamp(columns, 10, 500); rows_ = std::clamp(rows, 2, 300);
}
Snapshot Session::drain() {
    std::lock_guard<std::mutex> lock(mutex_);
    Snapshot result = snapshot_; snapshot_.output.clear(); snapshot_.stderrOutput.clear(); return result;
}
int Session::openSocket() {
    addrinfo hints{}, *addresses = nullptr;
    hints.ai_family = AF_UNSPEC; hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(hostname_.c_str(), std::to_string(port_).c_str(), &hints, &addresses) != 0)
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_resolve_host_address]");
    std::unique_ptr<addrinfo, decltype(&freeaddrinfo)> owned(addresses, freeaddrinfo);
    const auto deadline = Clock::now() + std::chrono::seconds(12);
    for (auto address = addresses; address && !stopped_; address = address->ai_next) {
        int fd = socket(address->ai_family, address->ai_socktype, address->ai_protocol);
        if (fd < 0) continue;
        fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
        { std::lock_guard<std::mutex> lock(socketMutex_); socket_ = fd; }
        int rc = ::connect(fd, address->ai_addr, address->ai_addrlen);
        if (rc != 0 && errno == EINPROGRESS) {
            while (!stopped_ && Clock::now() < deadline) {
                pollfd pfd{fd, POLLOUT, 0};
                if (poll(&pfd, 1, 100) > 0) {
                    int error = 0; socklen_t length = sizeof(error);
                    rc = getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 && error == 0 ? 0 : -1;
                    break;
                }
            }
        }
        if (rc == 0 && !stopped_) return fd;
        { std::lock_guard<std::mutex> lock(socketMutex_); close(fd); socket_ = -1; }
        if (Clock::now() >= deadline) break;
    }
    throw std::runtime_error(stopped_ ? "[AGENTGO_NATIVE:workspace_native_connection_cancelled]" : "[AGENTGO_NATIVE:workspace_native_connection_failed_or_timed_out_check_the_address]");
}
void Session::waitSocket(Clock::time_point deadline) {
    if (stopped_) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_connection_cancelled]");
    if (Clock::now() >= deadline) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_ssh_operation_timed_out_try_again]");
    int directions = libssh2_session_block_directions(session_);
    short events = ((directions & LIBSSH2_SESSION_BLOCK_INBOUND) ? POLLIN : 0) |
        ((directions & LIBSSH2_SESSION_BLOCK_OUTBOUND) ? POLLOUT : 0);
    pollfd fd{socket_, static_cast<short>(events ? events : POLLIN), 0};
    if (poll(&fd, 1, 50) < 0 && errno != EINTR) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_network_connection_interrupted]");
    if (fd.revents & (POLLERR | POLLNVAL)) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_network_connection_interrupted]");
}
void Session::retry(const std::function<int()>& operation, const char* failure, int seconds) {
    const auto deadline = Clock::now() + std::chrono::seconds(seconds);
    int rc;
    while ((rc = operation()) == LIBSSH2_ERROR_EAGAIN) waitSocket(deadline);
    if (rc != 0) throw std::runtime_error(failure);
}
void Session::keyboard(const char*, int, const char*, int, int count,
    const LIBSSH2_USERAUTH_KBDINT_PROMPT* prompts, LIBSSH2_USERAUTH_KBDINT_RESPONSE* responses, void** abstract) {
    if (count != 1 || prompts[0].echo || !abstract || !*abstract) return;
    auto* self = static_cast<Session*>(*abstract);
    responses[0].text = static_cast<char*>(malloc(self->keyboardSecret_.size() + 1));
    if (!responses[0].text) return;
    memcpy(responses[0].text, self->keyboardSecret_.c_str(), self->keyboardSecret_.size() + 1);
    responses[0].length = static_cast<unsigned int>(self->keyboardSecret_.size());
}
// A dead transport cannot accept another credential or keyboard-interactive fallback.
void Session::requireAuthenticationConnection(int code) {
    switch (code) {
        case LIBSSH2_ERROR_SOCKET_NONE:
        case LIBSSH2_ERROR_SOCKET_SEND:
        case LIBSSH2_ERROR_SOCKET_DISCONNECT:
        case LIBSSH2_ERROR_SOCKET_RECV:
        case LIBSSH2_ERROR_BAD_SOCKET:
        case LIBSSH2_ERROR_TIMEOUT:
        case LIBSSH2_ERROR_SOCKET_TIMEOUT:
        case LIBSSH2_ERROR_INVALID_MAC:
        case LIBSSH2_ERROR_MAC_FAILURE:
        case LIBSSH2_ERROR_DECRYPT:
        case LIBSSH2_ERROR_ENCRYPT:
        case LIBSSH2_ERROR_PROTO:
        case LIBSSH2_ERROR_KEX_FAILURE:
        case LIBSSH2_ERROR_KEY_EXCHANGE_FAILURE:
#ifdef NERVLET_HARMONY
            OH_LOG_Print(LOG_APP, LOG_WARN, 0, "NervletSSH",
                "SSH authentication transport failed: code=%{public}d", code);
#endif
            throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_connection_interrupted_or_timed_out_during_authentication_reconnect]");
        default: break;
    }
    if (code == 0) return;
    // libssh2 can wrap a failed public-key response read as PUBLICKEY_UNVERIFIED.
    // Peek without consuming SSH bytes to distinguish a dead socket from a real rejection.
    char pending;
    const auto count = recv(socket_, &pending, 1, MSG_PEEK);
    if (count == 0 || (count < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR))
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_connection_interrupted_during_authentication_reconnect]");
}
void Session::run() {
    try {
        static std::once_flag initialized;
        std::call_once(initialized, [] { if (libssh2_init(0)) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_ssh_initialization_failed]"); });
        openSocket();
        session_ = libssh2_session_init_ex(nullptr, nullptr, nullptr, this);
        if (!session_) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_create_ssh_session]");
        libssh2_session_set_blocking(session_, 0);
        retry([&] { return libssh2_session_handshake(session_, socket_); }, "[AGENTGO_NATIVE:workspace_native_ssh_handshake_failed_the_server_may_be_incompatible]");
        size_t keyLength = 0; int keyType = 0;
        if (!libssh2_session_hostkey(session_, &keyLength, &keyType)) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_server_did_not_provide_a_host_key]");
        const char* hash = libssh2_hostkey_hash(session_, LIBSSH2_HOSTKEY_HASH_SHA256);
        if (!hash) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_calculate_host_fingerprint]");
        {
            std::unique_lock<std::mutex> lock(mutex_);
            snapshot_.fingerprint = "SHA256:" + base64(std::string(hash, 32));
            while (snapshot_.fingerprint.back() == '=') snapshot_.fingerprint.pop_back();
            snapshot_.keyType = keyType == LIBSSH2_HOSTKEY_TYPE_ED25519 ? "Ed25519" :
                keyType == LIBSSH2_HOSTKEY_TYPE_RSA ? "RSA" : "ECDSA";
            snapshot_.phase = "verify"; snapshot_.message = "[AGENTGO_NATIVE:workspace_native_confirm_the_remote_host_s_fingerprint]";
            changed_.wait(lock, [&] { return stopped_ || trusted_; });
            if (stopped_) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_connection_cancelled]");
            snapshot_.phase = "auth"; snapshot_.message = "[AGENTGO_NATIVE:workspace_native_awaiting_authentication]";
        }
        while (!stopped_) {
            std::string username, kind, secret, passphrase;
            {
                std::unique_lock<std::mutex> lock(mutex_);
                changed_.wait(lock, [&] { return stopped_ || credentialsReady_; });
                if (stopped_) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_connection_cancelled]");
                username = username_; kind = kind_; secret.swap(secret_); passphrase.swap(passphrase_);
                credentialsReady_ = false;
            }
            int rc = -1;
            try {
                const auto deadline = Clock::now() + std::chrono::seconds(20);
                do {
                    if (kind == "privateKey") {
                        rc = libssh2_userauth_publickey_frommemory(session_, username.c_str(), username.size(),
                            nullptr, 0, secret.data(), secret.size(), passphrase.empty() ? nullptr : passphrase.c_str());
                    } else rc = libssh2_userauth_password(session_, username.c_str(), secret.c_str());
                    if (rc == LIBSSH2_ERROR_EAGAIN) waitSocket(deadline);
                } while (rc == LIBSSH2_ERROR_EAGAIN);
                requireAuthenticationConnection(rc);
                if (rc != 0 && kind == "password") {
                    keyboardSecret_ = secret;
                    do {
                        rc = libssh2_userauth_keyboard_interactive(session_, username.c_str(), keyboard);
                        if (rc == LIBSSH2_ERROR_EAGAIN) waitSocket(deadline);
                    } while (rc == LIBSSH2_ERROR_EAGAIN);
                    requireAuthenticationConnection(rc);
                }
            } catch (...) { eraseSecret(secret); eraseSecret(passphrase); eraseSecret(keyboardSecret_); throw; }
            #ifdef NERVLET_HARMONY
            if (rc != 0) OH_LOG_Print(LOG_APP, LOG_WARN, 0, "NervletSSH",
                "SSH authentication failed: code=%{public}d kind=%{public}s bytes=%{public}zu keyHeader=%{public}d",
                rc, kind.c_str(), secret.size(), secret.rfind("-----BEGIN ", 0) == 0);
            #endif
            eraseSecret(secret); eraseSecret(passphrase); eraseSecret(keyboardSecret_);
            if (rc == 0) break;
            phase("auth", "[AGENTGO_NATIVE:workspace_native_authentication_failed_check_the_username_credentials_and_authentication]");
        }
        if (stopped_) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_connection_cancelled]");
        if (mode_ == Mode::Forward) runForward();
        else if (mode_ == Mode::Upload) runUpload();
        else if (mode_ == Mode::Download) runDownload();
        else if (mode_ == Mode::TextFile) runTextFile();
        else { openChannel(); if (mode_ == Mode::Exec) runExec(); else runTerminal(); }
        if (stopped_) phase("closed", "[AGENTGO_NATIVE:workspace_native_disconnected]");
    } catch (const std::exception& error) {
        phase(stopped_ ? "closed" : "error", stopped_ ? "[AGENTGO_NATIVE:workspace_native_disconnected]" : error.what());
    }
    cleanup();
}
void Session::openChannel() {
    auto deadline = Clock::now() + std::chrono::seconds(15);
    while (!(channel_ = libssh2_channel_open_session(session_))) {
        if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_server_could_not_open_an_ssh_channel]");
        waitSocket(deadline);
    }
}
void Session::runTerminal() {
    int columns, rows;
    { std::lock_guard<std::mutex> lock(mutex_); columns = columns_; rows = rows_; }
    retry([&] { return libssh2_channel_request_pty_ex(channel_, "xterm-256color", 14, nullptr, 0, columns, rows, 0, 0); }, "[AGENTGO_NATIVE:workspace_native_the_server_refused_to_allocate_a_pty]");
    retry([&] { return libssh2_channel_shell(channel_); }, "[AGENTGO_NATIVE:workspace_native_the_server_refused_to_open_a_shell]");
    libssh2_keepalive_config(session_, 1, 20);
    phase("ready", "[AGENTGO_NATIVE:workspace_native_connected]");
    std::string pending;
    if (!target_.empty()) {
        std::string path = target_.rfind("~/", 0) == 0 ? "\"$HOME\"/" + quote(target_.substr(2)) : quote(target_);
        pending = "cd -- " + path + "\r";
    }
    size_t offset = 0;
    auto alive = Clock::now();
    while (!stopped_) {
        int desiredColumns, desiredRows; bool room;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (pending.empty()) { pending.swap(input_); offset = 0; }
            desiredColumns = columns_; desiredRows = rows_;
            room = snapshot_.output.size() < OUTPUT_LIMIT;
        }
        if (offset < pending.size()) {
            ssize_t count = libssh2_channel_write(channel_, pending.data() + offset, pending.size() - offset);
            if (count > 0) offset += count;
            else if (count < 0 && count != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_terminal_write_failed_the_connection_may_have_closed]");
            if (offset == pending.size()) { eraseSecret(pending); offset = 0; }
        }
        if (desiredColumns != columns || desiredRows != rows) {
            // A bounded retry retains the same arguments throughout EAGAIN.
            retry([&] { return libssh2_channel_request_pty_size(channel_, desiredColumns, desiredRows); }, "[AGENTGO_NATIVE:workspace_native_could_not_update_terminal_dimensions]", 5);
            columns = desiredColumns; rows = desiredRows;
        }
        bool readAny = false;
        if (room) {
            char buffer[32768];
            for (int stream = 0; stream <= 1; ++stream) {
                ssize_t count = libssh2_channel_read_ex(channel_, stream, buffer, sizeof(buffer));
                if (count > 0) { readAny = true; std::lock_guard<std::mutex> lock(mutex_); snapshot_.output.append(buffer, count); }
                else if (count < 0 && count != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_terminal_connection_interrupted]");
            }
        }
        if (room && !readAny && libssh2_channel_eof(channel_)) { phase("closed", "[AGENTGO_NATIVE:workspace_native_remote_shell_exited]"); break; }
        if (Clock::now() - alive > std::chrono::seconds(20)) {
            int seconds = 0;
            retry([&] { return libssh2_keepalive_send(session_, &seconds); }, "[AGENTGO_NATIVE:workspace_native_the_remote_host_is_not_responding_reconnect]", 10);
            alive = Clock::now();
        }
        std::unique_lock<std::mutex> lock(mutex_);
        changed_.wait_for(lock, std::chrono::milliseconds(16));
    }
    eraseSecret(pending);
}
// A bridge uses an exec channel without PTY. EOF only closes stdin: stdout and
// stderr remain readable until the remote command has exited and closed its side.
void Session::runExec() {
    retry([&] { return libssh2_channel_exec(channel_, target_.c_str()); }, "[AGENTGO_NATIVE:workspace_native_the_remote_host_refused_the_data_channel_command]");
    libssh2_keepalive_config(session_, 1, 20);
    phase("ready", "[AGENTGO_NATIVE:workspace_native_data_channel_connected]");
    struct Pending { std::string data; ~Pending() { eraseSecret(data); } } pending;
    size_t offset = 0;
    bool eofSent = false;
    auto alive = Clock::now();
    auto writeDeadline = Clock::now() + std::chrono::seconds(30);
    while (!stopped_) {
        bool finish, room;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (pending.data.empty() && !input_.empty()) {
                pending.data.swap(input_); offset = 0;
                writeDeadline = Clock::now() + std::chrono::seconds(30);
            }
            finish = inputEofRequested_ && pending.data.empty() && input_.empty();
            room = snapshot_.output.size() + snapshot_.stderrOutput.size() < OUTPUT_LIMIT;
        }
        if (offset < pending.data.size()) {
            // Do not mutate pending data or the offset while libssh2 returns EAGAIN.
            ssize_t count = libssh2_channel_write(channel_, pending.data.data() + offset, pending.data.size() - offset);
            if (count > 0) {
                offset += count; writeDeadline = Clock::now() + std::chrono::seconds(30);
                std::lock_guard<std::mutex> lock(mutex_); snapshot_.bytesTransferred += count;
            } else if (count < 0 && count != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_data_channel_write_failed]");
            else if (Clock::now() >= writeDeadline) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_data_channel_write_timed_out]");
            if (offset == pending.data.size()) { eraseSecret(pending.data); offset = 0; }
        }
        if (finish && !eofSent) {
            retry([&] { return libssh2_channel_send_eof(channel_); }, "[AGENTGO_NATIVE:workspace_native_could_not_finish_data_channel_input]");
            eofSent = true;
        }
        bool readAny = false;
        if (room) {
            char buffer[32768];
            for (int stream = 0; stream <= 1; ++stream) {
                ssize_t count = libssh2_channel_read_ex(channel_, stream, buffer, sizeof(buffer));
                if (count > 0) {
                    readAny = true;
                    std::lock_guard<std::mutex> lock(mutex_);
                    (stream == 0 ? snapshot_.output : snapshot_.stderrOutput).append(buffer, count);
                } else if (count < 0 && count != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_data_channel_read_failed]");
            }
        }
        if (room && !readAny && libssh2_channel_eof(channel_)) {
            retry([&] { return libssh2_channel_close(channel_); }, "[AGENTGO_NATIVE:workspace_native_remote_command_close_timed_out]");
            retry([&] { return libssh2_channel_wait_closed(channel_); }, "[AGENTGO_NATIVE:workspace_native_remote_command_exit_status_unavailable]");
            std::lock_guard<std::mutex> lock(mutex_);
            snapshot_.exitCode = libssh2_channel_has_exit_status(channel_) ? libssh2_channel_get_exit_status(channel_) : -1;
            snapshot_.phase = "closed"; snapshot_.message = "[AGENTGO_NATIVE:workspace_native_remote_command_exited]";
            return;
        }
        if (Clock::now() - alive > std::chrono::seconds(20)) {
            int seconds = 0;
            retry([&] { return libssh2_keepalive_send(session_, &seconds); }, "[AGENTGO_NATIVE:workspace_native_remote_data_channel_is_not_responding]", 10);
            alive = Clock::now();
        }
        std::unique_lock<std::mutex> lock(mutex_);
        changed_.wait_for(lock, std::chrono::milliseconds(8));
    }
}
static void requireResumeFile(const LIBSSH2_SFTP_ATTRIBUTES& attributes, uint64_t offset, int permissions) {
    const auto required = LIBSSH2_SFTP_ATTR_SIZE | LIBSSH2_SFTP_ATTR_PERMISSIONS;
    if ((attributes.flags & required) != required || !LIBSSH2_SFTP_S_ISREG(attributes.permissions) ||
        (attributes.permissions & 07777) != static_cast<unsigned long>(permissions))
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_resume_file_type_or_permissions_changed_prepare_the]");
    if (attributes.filesize != offset)
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_resume_file_size_changed_check_upload_progress_again]");
}
void Session::runUpload() {
    if (target_.empty() || target_[0] != '/' || target_.find('\0') != std::string::npos ||
        (permissions_ != 0600 && permissions_ != 0700)) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_invalid_upload_path_or_permissions]");
    auto deadline = Clock::now() + std::chrono::seconds(15);
    while (!(sftp_ = libssh2_sftp_init(session_))) {
        if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_server_does_not_provide_sftp_file_transfer]");
        waitSocket(deadline);
    }
    if (resumeOffset_ > 0) {
        LIBSSH2_SFTP_ATTRIBUTES attributes{};
        retry([&] { return libssh2_sftp_lstat(sftp_, target_.c_str(), &attributes); },
            "[AGENTGO_NATIVE:workspace_native_could_not_check_the_resume_file_prepare_the]");
        requireResumeFile(attributes, resumeOffset_, permissions_);
    }
    deadline = Clock::now() + std::chrono::seconds(15);
    // Offset zero always creates exclusively. Resuming never creates or truncates a file.
    const unsigned long flags = LIBSSH2_FXF_WRITE |
        (resumeOffset_ == 0 ? LIBSSH2_FXF_CREAT | LIBSSH2_FXF_EXCL : 0);
    while (!(upload_ = libssh2_sftp_open_ex(sftp_, target_.c_str(), target_.size(),
        flags, permissions_, LIBSSH2_SFTP_OPENFILE))) {
        if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN)
            throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_open_the_temporary_upload_file_check]");
        waitSocket(deadline);
    }
    if (resumeOffset_ > 0) {
        // Check the opened handle again: the file may have changed since the probe/LSTAT.
        LIBSSH2_SFTP_ATTRIBUTES attributes{};
        retry([&] { return libssh2_sftp_fstat(upload_, &attributes); }, "[AGENTGO_NATIVE:workspace_native_could_not_confirm_resume_file_state]");
        requireResumeFile(attributes, resumeOffset_, permissions_);
        libssh2_sftp_seek64(upload_, resumeOffset_);
        std::lock_guard<std::mutex> lock(mutex_);
        snapshot_.bytesTransferred = resumeOffset_;
    }
    libssh2_keepalive_config(session_, 1, 20);
    phase("ready", "[AGENTGO_NATIVE:workspace_native_uploading_runtime_package]");
    struct Pending { std::string data; ~Pending() { eraseSecret(data); } } pending;
    size_t offset = 0;
    auto alive = Clock::now();
    auto writeDeadline = Clock::now() + std::chrono::seconds(30);
    while (!stopped_) {
        bool finish;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (pending.data.empty() && !input_.empty()) {
                pending.data.swap(input_); offset = 0;
                writeDeadline = Clock::now() + std::chrono::seconds(30);
            }
            finish = inputEofRequested_ && pending.data.empty() && input_.empty();
        }
        if (offset < pending.data.size()) {
            ssize_t count = libssh2_sftp_write(upload_, pending.data.data() + offset, pending.data.size() - offset);
            if (count > 0) {
                offset += count; writeDeadline = Clock::now() + std::chrono::seconds(30);
                std::lock_guard<std::mutex> lock(mutex_); snapshot_.bytesTransferred += count;
            } else if (count < 0 && count != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_runtime_package_upload_failed_storage_may_be_full]");
            else if (Clock::now() >= writeDeadline) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_runtime_package_upload_timed_out]");
            if (offset == pending.data.size()) { eraseSecret(pending.data); offset = 0; }
        }
        if (finish) {
            // libssh2 consumes the handle on every non-EAGAIN result, including failure.
            retry([&] {
                int rc = libssh2_sftp_close_handle(upload_);
                if (rc != LIBSSH2_ERROR_EAGAIN) upload_ = nullptr;
                return rc;
            }, "[AGENTGO_NATIVE:workspace_native_could_not_finish_writing_the_uploaded_file]");
            retry([&] {
                int rc = libssh2_sftp_shutdown(sftp_);
                if (rc != LIBSSH2_ERROR_EAGAIN) sftp_ = nullptr;
                return rc;
            }, "[AGENTGO_NATIVE:workspace_native_could_not_finish_file_transfer]");
            std::lock_guard<std::mutex> lock(mutex_);
            snapshot_.exitCode = 0; snapshot_.phase = "closed"; snapshot_.message = "[AGENTGO_NATIVE:workspace_native_runtime_package_uploaded]";
            return;
        }
        if (Clock::now() - alive > std::chrono::seconds(20)) {
            int seconds = 0;
            retry([&] { return libssh2_keepalive_send(session_, &seconds); }, "[AGENTGO_NATIVE:workspace_native_file_transfer_connection_is_not_responding]", 10);
            alive = Clock::now();
        }
        std::unique_lock<std::mutex> lock(mutex_);
        changed_.wait_for(lock, std::chrono::milliseconds(4));
    }
}
void Session::cleanup() {
    if (session_) {
        libssh2_session_set_blocking(session_, 1); libssh2_session_set_timeout(session_, 500);
        if (upload_) { libssh2_sftp_close_handle(upload_); upload_ = nullptr; }
        if (sftp_) { libssh2_sftp_shutdown(sftp_); sftp_ = nullptr; }
        if (channel_) { libssh2_channel_free(channel_); channel_ = nullptr; }
        libssh2_session_disconnect(session_, "Client disconnected"); libssh2_session_free(session_); session_ = nullptr;
    }
    { std::lock_guard<std::mutex> lock(socketMutex_); if (socket_ >= 0) close(socket_); socket_ = -1; }
    std::lock_guard<std::mutex> lock(mutex_);
    eraseSecret(secret_); eraseSecret(passphrase_); eraseSecret(keyboardSecret_); eraseSecret(input_);
}
}
