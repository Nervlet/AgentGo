#include "Session.h"
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <algorithm>
#include <stdexcept>
#include <vector>

namespace nervlet::ssh {
namespace {
using Clock = std::chrono::steady_clock;
constexpr size_t LIMIT = 65536;
constexpr unsigned long REQUIRED = LIBSSH2_SFTP_ATTR_SIZE | LIBSSH2_SFTP_ATTR_PERMISSIONS |
    LIBSSH2_SFTP_ATTR_UIDGID | LIBSSH2_SFTP_ATTR_ACMODTIME;
std::timed_mutex saves;
std::string digest(const std::string& data) {
    unsigned char bytes[EVP_MAX_MD_SIZE]; unsigned int size = 0;
    if (!EVP_Digest(data.data(), data.size(), bytes, &size, EVP_sha256(), nullptr) || size != 32)
        throw std::runtime_error("无法计算文件校验值");
    const char* hex = "0123456789abcdef"; std::string value;
    for (unsigned int i = 0; i < size; ++i) { value += hex[bytes[i] >> 4]; value += hex[bytes[i] & 15]; }
    return value;
}
std::string field(const std::string& value) { return std::to_string(value.size()) + ":" + value; }
std::string metadata(const LIBSSH2_SFTP_ATTRIBUTES& a) {
    return std::to_string(a.filesize) + ":" + std::to_string(a.permissions) + ":" + std::to_string(a.uid) + ":" +
        std::to_string(a.gid) + ":" + std::to_string(a.mtime);
}
void regular(const LIBSSH2_SFTP_ATTRIBUTES& a) {
    if ((a.flags & REQUIRED) != REQUIRED || !LIBSSH2_SFTP_S_ISREG(a.permissions))
        throw std::runtime_error("仅支持提供完整普通属性的文件，不编辑符号链接、目录或设备");
    if ((a.permissions & 07000) || (a.flags & LIBSSH2_SFTP_ATTR_EXTENDED))
        throw std::runtime_error("文件包含特殊权限或扩展属性，保持只读");
    if (a.filesize > LIMIT) throw std::runtime_error("仅支持不超过 64 KiB 的完整文本文件");
}
bool bom(const std::string& text) { return text.compare(0, 3, "\xef\xbb\xbf") == 0; }
// Strict UTF-8, with a reversible LF/CRLF normalization. Never decode damaged bytes with replacement characters.
std::string text(const std::string& raw) {
    if (raw.size() > LIMIT) throw std::runtime_error("文本超过 64 KiB");
    std::string result; bool crlf = false, lf = false; size_t lines = 1;
    for (size_t i = bom(raw) ? 3 : 0; i < raw.size();) {
        const auto byte = static_cast<unsigned char>(raw[i]);
        if (byte < 128) {
            if ((byte < 32 && byte != '\t' && byte != '\n' && byte != '\r') || byte == 127)
                throw std::runtime_error("不能编辑二进制或含控制字符的文件");
            if (byte == '\r') {
                if (i + 1 >= raw.size() || raw[i + 1] != '\n') throw std::runtime_error("不支持单独 CR 换行");
                crlf = true; result += '\n'; i += 2; ++lines;
            } else { if (byte == '\n') { lf = true; ++lines; } result += raw[i++]; }
        } else {
            const size_t width = byte >= 0xc2 && byte <= 0xdf ? 2 : byte >= 0xe0 && byte <= 0xef ? 3 : byte >= 0xf0 && byte <= 0xf4 ? 4 : 0;
            if (!width || i + width > raw.size()) throw std::runtime_error("仅支持有效 UTF-8 文本");
            uint32_t code = byte & (width == 2 ? 0x1f : width == 3 ? 0x0f : 0x07);
            for (size_t k = 1; k < width; ++k) {
                const auto next = static_cast<unsigned char>(raw[i + k]);
                if ((next & 0xc0) != 0x80) throw std::runtime_error("仅支持有效 UTF-8 文本");
                code = (code << 6) | (next & 63);
            }
            if ((width == 3 && code < 0x800) || (width == 4 && code < 0x10000) ||
                (code >= 0xd800 && code <= 0xdfff) || code > 0x10ffff) throw std::runtime_error("仅支持有效 UTF-8 文本");
            result.append(raw, i, width); i += width;
        }
    }
    if (crlf && lf) throw std::runtime_error("不支持混合 LF / CRLF 换行");
    if (lines > 4000) throw std::runtime_error("仅支持不超过 4,000 行的完整文本文件");
    return result;
}
struct File { LIBSSH2_SFTP_ATTRIBUTES attributes{}; std::string bytes, revision; };
}

void Session::runTextFile() {
    if (target_.empty() || target_.size() > 4096 || target_.find('\0') != std::string::npos ||
        (target_[0] != '/' && target_ != "~" && target_ != "." && target_.rfind("~/", 0) != 0))
        throw std::runtime_error("编辑工作目录无效");
    auto deadline = Clock::now() + std::chrono::seconds(15);
    while (!(sftp_ = libssh2_sftp_init(session_))) {
        if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("服务器未提供 SFTP");
        waitSocket(deadline);
    }
    phase("ready", "正在准备 SFTP 文件编辑");
    std::string request;
    {
        std::unique_lock<std::mutex> lock(mutex_);
        const auto until = Clock::now() + std::chrono::seconds(30);
        while (!stopped_ && !inputEofRequested_) {
            if (input_.size() > LIMIT + 8192) throw std::runtime_error("编辑请求过大");
            if (changed_.wait_until(lock, until) == std::cv_status::timeout) throw std::runtime_error("编辑请求超时");
        }
        if (stopped_) return;
        request.swap(input_);
    }
    if (request.size() > LIMIT + 8192) throw std::runtime_error("编辑请求过大");
    const auto first = request.find('\n'), second = first == std::string::npos ? first : request.find('\n', first + 1);
    if (first == std::string::npos || second == std::string::npos) throw std::runtime_error("编辑请求不完整");
    const std::string expected = request.substr(0, first), length = request.substr(first + 1, second - first - 1);
    if ((!expected.empty() && (expected.size() != 64 || expected.find_first_not_of("0123456789abcdef") != std::string::npos)) ||
        length.empty() || length.size() > 4 || length.find_first_not_of("0123456789") != std::string::npos)
        throw std::runtime_error("编辑版本或路径无效");
    const auto pathLength = static_cast<size_t>(std::stoul(length));
    if (!pathLength || pathLength > 4096 || request.size() < second + 1 + pathLength) throw std::runtime_error("编辑路径不完整");
    const auto relative = request.substr(second + 1, pathLength), draft = request.substr(second + 1 + pathLength);
    if (relative[0] == '/' || relative.find('\0') != std::string::npos || (expected.empty() && !draft.empty()))
        throw std::runtime_error("编辑路径或内容无效");
    std::vector<std::string> parts; size_t from = 0;
    while (from <= relative.size()) {
        auto end = relative.find('/', from); if (end == std::string::npos) end = relative.size();
        auto part = relative.substr(from, end - from);
        if (part.empty() || part == "." || part == "..") throw std::runtime_error("无效的相对文件路径");
        parts.push_back(part); from = end + 1;
    }
    auto canonical = [&](const std::string& path) {
        char value[4097]; int count = 0;
        retry([&] { count = libssh2_sftp_realpath(sftp_, path.c_str(), value, sizeof(value) - 1); return count < 0 ? count : 0; }, "无法解析 SFTP 路径");
        if (count <= 0 || count >= 4096 || value[0] != '/' || std::string(value, count).find('\0') != std::string::npos)
            throw std::runtime_error("服务器返回了无效路径");
        return std::string(value, count);
    };
    std::string root = target_ == "~" || target_ == "." ? canonical(".") : target_.rfind("~/", 0) == 0 ? canonical(canonical(".") + "/" + target_.substr(2)) : canonical(target_);
    while (root.size() > 1 && root.back() == '/') root.pop_back();
    const std::string path = (root == "/" ? "" : root) + "/" + relative;
    if (path.size() > 4096) throw std::runtime_error("文件路径过长");
    const auto parent = path.substr(0, path.rfind('/') + 1);
    auto statPath = [&](const std::string& name) {
        LIBSSH2_SFTP_ATTRIBUTES a{};
        retry([&] { return libssh2_sftp_lstat(sftp_, name.c_str(), &a); }, "无法读取文件属性，请检查路径和权限"); return a;
    };
    auto parents = [&] {
        std::string current = root, signature;
        for (size_t i = 0; i < parts.size(); ++i) {
            const auto a = statPath(current);
            if (!(a.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) || !LIBSSH2_SFTP_S_ISDIR(a.permissions) || canonical(current) != current)
                throw std::runtime_error("目录包含符号链接或已经变化，拒绝写入");
            signature += field(current) + field(std::to_string(a.permissions)) + field(std::to_string(a.uid)) + field(std::to_string(a.gid));
            if (i + 1 < parts.size()) current = (current == "/" ? "" : current) + "/" + parts[i];
        }
        return signature;
    };
    const std::string parentVersion = parents();
    auto closeHandle = [&] {
        if (!upload_) return;
        retry([&] { int rc = libssh2_sftp_close_handle(upload_); if (rc != LIBSSH2_ERROR_EAGAIN) upload_ = nullptr; return rc; }, "无法确认文件关闭");
    };
    auto open = [&](const std::string& name, unsigned long flags, long mode) {
        const auto until = Clock::now() + std::chrono::seconds(15);
        while (!(upload_ = libssh2_sftp_open_ex(sftp_, name.c_str(), name.size(), flags, mode, LIBSSH2_SFTP_OPENFILE))) {
            if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("无法打开 SFTP 文件，请检查权限");
            waitSocket(until);
        }
    };
    auto readFile = [&](const std::string& name) {
        if (parents() != parentVersion) throw std::runtime_error("目录属性已变化，请重新读取");
        File file; const auto before = statPath(name); regular(before);
        if (canonical(name) != name) throw std::runtime_error("文件路径包含符号链接，保持只读");
        open(name, LIBSSH2_FXF_READ, 0);
        retry([&] { return libssh2_sftp_fstat(upload_, &file.attributes); }, "无法核对文件属性"); regular(file.attributes);
        if (metadata(before) != metadata(file.attributes)) throw std::runtime_error("文件已变化，请重新读取");
        char buffer[8192]; auto until = Clock::now() + std::chrono::seconds(30);
        while (!stopped_) {
            const ssize_t count = libssh2_sftp_read(upload_, buffer, sizeof(buffer));
            if (count == LIBSSH2_ERROR_EAGAIN) { waitSocket(until); continue; }
            if (count < 0) throw std::runtime_error("文件读取中断");
            if (!count) break;
            file.bytes.append(buffer, count);
            if (file.bytes.size() > LIMIT) throw std::runtime_error("文件超过 64 KiB");
            until = Clock::now() + std::chrono::seconds(30);
        }
        if (stopped_) throw std::runtime_error("编辑已取消");
        LIBSSH2_SFTP_ATTRIBUTES after{};
        retry([&] { return libssh2_sftp_fstat(upload_, &after); }, "无法核对文件状态"); regular(after);
        const auto named = statPath(name); regular(named);
        if (file.bytes.size() != before.filesize || metadata(before) != metadata(after) || metadata(before) != metadata(named) || parents() != parentVersion)
            throw std::runtime_error("读取期间文件已变化，请重新读取");
        closeHandle(); text(file.bytes);
        file.revision = digest("agentgo-sftp-edit-v1\n" + field(name) + field(parentVersion) + field(metadata(after)) + field(file.bytes));
        return file;
    };
    // Serializes this process only. SFTP v3 offers no cross-device compare-and-swap or reliable inode/ACL/nlink queries.
    std::unique_lock<std::timed_mutex> localLock(saves, std::defer_lock);
    if (!expected.empty()) while (!localLock.try_lock_for(std::chrono::milliseconds(100))) {
        if (stopped_) throw std::runtime_error("编辑已取消");
    }
    auto file = readFile(path);
    std::string temporary;
    try {
        if (!expected.empty()) {
            if (file.revision != expected) throw std::runtime_error("远端内容或普通属性已变化，请核对后重新读取");
            if (!(file.attributes.permissions & 0200)) throw std::runtime_error("文件为只读，未保存");
            if (text(draft) != draft || draft.find('\r') != std::string::npos) throw std::runtime_error("编辑内容必须是无 BOM 的 UTF-8 / LF 文本");
            std::string output = bom(file.bytes) ? "\xef\xbb\xbf" : "";
            const bool windows = file.bytes.find("\r\n") != std::string::npos;
            for (char byte : draft) { if (windows && byte == '\n') output += '\r'; output += byte; }
            text(output);
            unsigned char random[16]; if (RAND_bytes(random, sizeof(random)) != 1) throw std::runtime_error("无法创建安全临时文件名");
            const auto candidate = parent + ".agentgo-edit-" + digest(std::string(reinterpret_cast<char*>(random), sizeof(random))).substr(0, 32);
            open(candidate, LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_EXCL, 0600); temporary = candidate;
            LIBSSH2_SFTP_ATTRIBUTES created{};
            retry([&] { return libssh2_sftp_fstat(upload_, &created); }, "无法确认临时文件属性"); regular(created);
            if (created.filesize != 0 || created.uid != file.attributes.uid || (created.permissions & 0777) != 0600)
                throw std::runtime_error("无法保持文件所有者或私有临时权限，拒绝保存");
            size_t offset = 0; auto until = Clock::now() + std::chrono::seconds(30);
            while (offset < output.size()) {
                if (stopped_) throw std::runtime_error("编辑已取消");
                const auto count = libssh2_sftp_write(upload_, output.data() + offset, output.size() - offset);
                if (count == LIBSSH2_ERROR_EAGAIN) { waitSocket(until); continue; }
                if (count <= 0) throw std::runtime_error("临时文件写入失败");
                offset += count; until = Clock::now() + std::chrono::seconds(30);
            }
            LIBSSH2_SFTP_ATTRIBUTES permissions{}; permissions.flags = LIBSSH2_SFTP_ATTR_PERMISSIONS | LIBSSH2_SFTP_ATTR_UIDGID;
            permissions.permissions = file.attributes.permissions & 0777; permissions.uid = file.attributes.uid; permissions.gid = file.attributes.gid;
            retry([&] { return libssh2_sftp_fsetstat(upload_, &permissions); }, "无法保持原有普通权限或所属组");
            retry([&] { return libssh2_sftp_fsync(upload_); }, "服务器不支持 fsync 或临时写入未完成，未替换原文件");
            retry([&] { return libssh2_sftp_fstat(upload_, &created); }, "无法确认临时写入"); regular(created);
            if (created.filesize != output.size() || (created.permissions & 0777) != permissions.permissions || created.uid != permissions.uid || created.gid != permissions.gid)
                throw std::runtime_error("临时文件大小或普通属性不匹配");
            closeHandle();
            if (readFile(temporary).bytes != output) throw std::runtime_error("临时文件内容校验失败，未替换原文件");
            if (readFile(path).revision != expected) throw std::runtime_error("保存前检测到远端改动，请核对；未替换原文件");
            if (stopped_) throw std::runtime_error("编辑已取消");
            // Explicit extension, NOT libssh2_sftp_rename (which can fall back to weaker semantics).
            retry([&] { return libssh2_sftp_posix_rename_ex(sftp_, temporary.c_str(), temporary.size(), path.c_str(), path.size()); },
                "原子替换未确认：需要 posix-rename@openssh.com；不会退回截断写入");
            temporary.clear();
            file = readFile(path);
            if (file.bytes != output) throw std::runtime_error("保存后远端内容不同，请核对；不要盲目重试");
        }
    } catch (const std::exception& error) {
        bool residue = !temporary.empty();
        if (residue && !stopped_) {
            try { closeHandle(); retry([&] { return libssh2_sftp_unlink(sftp_, temporary.c_str()); }, "临时清理失败", 3); residue = false; } catch (...) {}
        }
        throw std::runtime_error(std::string(error.what()) + (residue ? "；可能残留 .agentgo-edit-* 临时文件" : ""));
    }
    if (stopped_) return;
    std::lock_guard<std::mutex> lock(mutex_);
    snapshot_.output = file.revision + "\n" + base64(file.bytes);
    snapshot_.exitCode = 0; snapshot_.phase = "closed"; snapshot_.message = expected.empty() ? "文件已读取" : "文件已保存并核对";
}
}
