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
        throw std::runtime_error("仅支持下载普通文件，不支持目录或特殊设备");
    if (attributes.filesize > 9007199254740991ULL) throw std::runtime_error("文件过大，无法安全处理");
}
}
void Session::runDownload() {
    if (target_.empty() || target_[0] != '/' || target_.find('\0') != std::string::npos)
        throw std::runtime_error("下载路径无效");
    auto deadline = Clock::now() + std::chrono::seconds(15);
    while (!(sftp_ = libssh2_sftp_init(session_))) {
        if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN)
            throw std::runtime_error("服务器未提供 SFTP 文件传输");
        waitSocket(deadline);
    }
    // Reject devices/FIFOs before opening. Check the opened handle again for races.
    LIBSSH2_SFTP_ATTRIBUTES before{};
    retry([&] { return libssh2_sftp_stat(sftp_, target_.c_str(), &before); }, "无法读取下载文件：请检查路径和权限");
    requireFile(before);
    deadline = Clock::now() + std::chrono::seconds(15);
    while (!(upload_ = libssh2_sftp_open_ex(sftp_, target_.c_str(), target_.size(), LIBSSH2_FXF_READ, 0, LIBSSH2_SFTP_OPENFILE))) {
        if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN)
            throw std::runtime_error("无法打开下载文件：请检查读取权限");
        waitSocket(deadline);
    }
    retry([&] { return libssh2_sftp_fstat(upload_, &before); }, "无法确认下载文件状态");
    requireFile(before);
    { std::lock_guard<std::mutex> lock(mutex_); snapshot_.totalBytes = static_cast<int64_t>(before.filesize); }
    phase("ready", "正在下载文件");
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
        if (count < 0) throw std::runtime_error("文件下载失败，连接可能已中断");
        if (!count) break;
        received += count;
        if (received > before.filesize) throw std::runtime_error("下载期间文件大小已变化，请重试");
        { std::lock_guard<std::mutex> lock(mutex_); snapshot_.output.append(bytes, count); snapshot_.bytesTransferred = received; }
        deadline = Clock::now() + std::chrono::seconds(30);
    }
    if (stopped_) return;
    LIBSSH2_SFTP_ATTRIBUTES after{};
    retry([&] { return libssh2_sftp_fstat(upload_, &after); }, "无法验证下载文件状态");
    requireFile(after);
    if (received != before.filesize || after.filesize != before.filesize ||
        ((before.flags & LIBSSH2_SFTP_ATTR_ACMODTIME) &&
         (!(after.flags & LIBSSH2_SFTP_ATTR_ACMODTIME) || before.mtime != after.mtime)))
        throw std::runtime_error("下载期间文件已变化或读取不完整，请重试");
    retry([&] {
        int rc = libssh2_sftp_close_handle(upload_);
        if (rc != LIBSSH2_ERROR_EAGAIN) upload_ = nullptr;
        return rc;
    }, "无法完成文件下载");
    std::lock_guard<std::mutex> lock(mutex_);
    snapshot_.exitCode = 0; snapshot_.phase = "closed"; snapshot_.message = "文件接收完成";
}
}
