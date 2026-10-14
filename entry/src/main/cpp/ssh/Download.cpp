#include "Session.h"
#include <algorithm>
#include <stdexcept>

namespace nervlet::ssh {
namespace {
using Clock = std::chrono::steady_clock;
constexpr size_t DOWNLOAD_BUFFER_LIMIT = 256 * 1024;
void requireFile(const LIBSSH2_SFTP_ATTRIBUTES& attributes) {
    constexpr unsigned long required = LIBSSH2_SFTP_ATTR_SIZE | LIBSSH2_SFTP_ATTR_PERMISSIONS;
    if ((attributes.flags & required) != required || !LIBSSH2_SFTP_S_ISREG(attributes.permissions))
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_only_regular_files_can_be_downloaded_folders_and]");
    if (attributes.filesize > 9007199254740991ULL) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_file_is_too_large_to_handle_safely]");
}
}
void Session::runDownload() {
    if (target_.empty() || target_[0] != '/' || target_.find('\0') != std::string::npos)
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_invalid_download_path]");
    auto deadline = Clock::now() + std::chrono::seconds(15);
    while (!(sftp_ = libssh2_sftp_init(session_))) {
        if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN)
            throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_server_does_not_provide_sftp_file_transfer]");
        waitSocket(deadline);
    }
    // Reject devices/FIFOs before opening. Check the opened handle again for races.
    LIBSSH2_SFTP_ATTRIBUTES before{};
    retry([&] { return libssh2_sftp_stat(sftp_, target_.c_str(), &before); }, "[AGENTGO_NATIVE:workspace_native_could_not_read_the_download_file_check_the]");
    requireFile(before);
    deadline = Clock::now() + std::chrono::seconds(15);
    while (!(upload_ = libssh2_sftp_open_ex(sftp_, target_.c_str(), target_.size(), LIBSSH2_FXF_READ, 0, LIBSSH2_SFTP_OPENFILE))) {
        if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN)
            throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_open_the_download_file_check_read]");
        waitSocket(deadline);
    }
    retry([&] { return libssh2_sftp_fstat(upload_, &before); }, "[AGENTGO_NATIVE:workspace_native_could_not_confirm_download_file_state]");
    requireFile(before);
    { std::lock_guard<std::mutex> lock(mutex_); snapshot_.totalBytes = static_cast<int64_t>(before.filesize); }
    phase("ready", "[AGENTGO_NATIVE:workspace_native_downloading_file]");
    uint64_t received = 0;
    char bytes[32768];
    deadline = Clock::now() + std::chrono::seconds(30);
    while (!stopped_) {
        {
            std::unique_lock<std::mutex> lock(mutex_);
            if (snapshot_.output.size() >= DOWNLOAD_BUFFER_LIMIT) {
                changed_.wait_for(lock, std::chrono::milliseconds(10));
                // Local storage backpressure is not a remote read timeout.
                deadline = Clock::now() + std::chrono::seconds(30);
                continue;
            }
        }
        ssize_t count = libssh2_sftp_read(upload_, bytes, sizeof(bytes));
        if (count == LIBSSH2_ERROR_EAGAIN) { waitSocket(deadline); continue; }
        if (count < 0) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_file_download_failed_the_connection_may_have_been]");
        if (!count) break;
        received += count;
        if (received > before.filesize) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_file_size_changed_during_download_try_again]");
        { std::lock_guard<std::mutex> lock(mutex_); snapshot_.output.append(bytes, count); snapshot_.bytesTransferred = received; }
        deadline = Clock::now() + std::chrono::seconds(30);
    }
    if (stopped_) return;
    LIBSSH2_SFTP_ATTRIBUTES after{};
    retry([&] { return libssh2_sftp_fstat(upload_, &after); }, "[AGENTGO_NATIVE:workspace_native_could_not_verify_download_file_state]");
    requireFile(after);
    if (received != before.filesize || after.filesize != before.filesize ||
        ((before.flags & LIBSSH2_SFTP_ATTR_ACMODTIME) &&
         (!(after.flags & LIBSSH2_SFTP_ATTR_ACMODTIME) || before.mtime != after.mtime)))
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_file_changed_during_download_or_the_read]");
    retry([&] {
        int rc = libssh2_sftp_close_handle(upload_);
        if (rc != LIBSSH2_ERROR_EAGAIN) upload_ = nullptr;
        return rc;
    }, "[AGENTGO_NATIVE:workspace_native_could_not_finish_file_download]");
    std::lock_guard<std::mutex> lock(mutex_);
    snapshot_.exitCode = 0; snapshot_.phase = "closed"; snapshot_.message = "[AGENTGO_NATIVE:workspace_native_file_received]";
}
}
