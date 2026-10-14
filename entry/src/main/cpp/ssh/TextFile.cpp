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
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_calculate_the_file_checksum]");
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
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_only_regular_files_with_complete_attributes_can_be]");
    if ((a.permissions & 07000) || (a.flags & LIBSSH2_SFTP_ATTR_EXTENDED))
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_file_has_special_permissions_or_extended_attributes]");
    if (a.filesize > LIMIT) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_only_complete_text_files_up_to_64_kib]");
}
bool bom(const std::string& text) { return text.compare(0, 3, "\xef\xbb\xbf") == 0; }
// Strict UTF-8, with a reversible LF/CRLF normalization. Never decode damaged bytes with replacement characters.
std::string text(const std::string& raw) {
    if (raw.size() > LIMIT) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_text_exceeds_64_kib]");
    std::string result; bool crlf = false, lf = false; size_t lines = 1;
    for (size_t i = bom(raw) ? 3 : 0; i < raw.size();) {
        const auto byte = static_cast<unsigned char>(raw[i]);
        if (byte < 128) {
            if ((byte < 32 && byte != '\t' && byte != '\n' && byte != '\r') || byte == 127)
                throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_binary_files_and_files_containing_control_characters_cannot]");
            if (byte == '\r') {
                if (i + 1 >= raw.size() || raw[i + 1] != '\n') throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_cr_only_line_endings_are_not_supported]");
                crlf = true; result += '\n'; i += 2; ++lines;
            } else { if (byte == '\n') { lf = true; ++lines; } result += raw[i++]; }
        } else {
            const size_t width = byte >= 0xc2 && byte <= 0xdf ? 2 : byte >= 0xe0 && byte <= 0xef ? 3 : byte >= 0xf0 && byte <= 0xf4 ? 4 : 0;
            if (!width || i + width > raw.size()) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_only_valid_utf_8_text_is_supported]");
            uint32_t code = byte & (width == 2 ? 0x1f : width == 3 ? 0x0f : 0x07);
            for (size_t k = 1; k < width; ++k) {
                const auto next = static_cast<unsigned char>(raw[i + k]);
                if ((next & 0xc0) != 0x80) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_only_valid_utf_8_text_is_supported]");
                code = (code << 6) | (next & 63);
            }
            if ((width == 3 && code < 0x800) || (width == 4 && code < 0x10000) ||
                (code >= 0xd800 && code <= 0xdfff) || code > 0x10ffff) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_only_valid_utf_8_text_is_supported]");
            result.append(raw, i, width); i += width;
        }
    }
    if (crlf && lf) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_mixed_lf_crlf_line_endings_are_not_supported]");
    if (lines > 4000) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_only_complete_text_files_up_to_4_000]");
    return result;
}
struct File { LIBSSH2_SFTP_ATTRIBUTES attributes{}; std::string bytes, revision; };
}

void Session::runTextFile() {
    if (target_.empty() || target_.size() > 4096 || target_.find('\0') != std::string::npos ||
        (target_[0] != '/' && target_ != "~" && target_ != "." && target_.rfind("~/", 0) != 0))
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_invalid_working_directory_for_editing]");
    auto deadline = Clock::now() + std::chrono::seconds(15);
    while (!(sftp_ = libssh2_sftp_init(session_))) {
        if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_server_does_not_provide_sftp]");
        waitSocket(deadline);
    }
    phase("ready", "[AGENTGO_NATIVE:workspace_native_preparing_sftp_file_editing]");
    std::string request;
    {
        std::unique_lock<std::mutex> lock(mutex_);
        const auto until = Clock::now() + std::chrono::seconds(30);
        while (!stopped_ && !inputEofRequested_) {
            if (input_.size() > LIMIT + 8192) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_edit_request_is_too_large]");
            if (changed_.wait_until(lock, until) == std::cv_status::timeout) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_edit_request_timed_out]");
        }
        if (stopped_) return;
        request.swap(input_);
    }
    if (request.size() > LIMIT + 8192) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_edit_request_is_too_large]");
    const auto first = request.find('\n'), second = first == std::string::npos ? first : request.find('\n', first + 1);
    if (first == std::string::npos || second == std::string::npos) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_incomplete_edit_request]");
    const std::string expected = request.substr(0, first), length = request.substr(first + 1, second - first - 1);
    if ((!expected.empty() && (expected.size() != 64 || expected.find_first_not_of("0123456789abcdef") != std::string::npos)) ||
        length.empty() || length.size() > 4 || length.find_first_not_of("0123456789") != std::string::npos)
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_invalid_edit_revision_or_path]");
    const auto pathLength = static_cast<size_t>(std::stoul(length));
    if (!pathLength || pathLength > 4096 || request.size() < second + 1 + pathLength) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_incomplete_edit_path]");
    const auto relative = request.substr(second + 1, pathLength), draft = request.substr(second + 1 + pathLength);
    if (relative[0] == '/' || relative.find('\0') != std::string::npos || (expected.empty() && !draft.empty()))
        throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_invalid_edit_path_or_content]");
    std::vector<std::string> parts; size_t from = 0;
    while (from <= relative.size()) {
        auto end = relative.find('/', from); if (end == std::string::npos) end = relative.size();
        auto part = relative.substr(from, end - from);
        if (part.empty() || part == "." || part == "..") throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_invalid_relative_file_path]");
        parts.push_back(part); from = end + 1;
    }
    auto canonical = [&](const std::string& path) {
        char value[4097]; int count = 0;
        retry([&] { count = libssh2_sftp_realpath(sftp_, path.c_str(), value, sizeof(value) - 1); return count < 0 ? count : 0; }, "[AGENTGO_NATIVE:workspace_native_could_not_resolve_sftp_path]");
        if (count <= 0 || count >= 4096 || value[0] != '/' || std::string(value, count).find('\0') != std::string::npos)
            throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_server_returned_an_invalid_path]");
        return std::string(value, count);
    };
    std::string root = target_ == "~" || target_ == "." ? canonical(".") : target_.rfind("~/", 0) == 0 ? canonical(canonical(".") + "/" + target_.substr(2)) : canonical(target_);
    while (root.size() > 1 && root.back() == '/') root.pop_back();
    const std::string path = (root == "/" ? "" : root) + "/" + relative;
    if (path.size() > 4096) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_file_path_is_too_long]");
    const auto parent = path.substr(0, path.rfind('/') + 1);
    auto statPath = [&](const std::string& name) {
        LIBSSH2_SFTP_ATTRIBUTES a{};
        retry([&] { return libssh2_sftp_lstat(sftp_, name.c_str(), &a); }, "[AGENTGO_NATIVE:workspace_native_could_not_read_file_attributes_check_the_path]"); return a;
    };
    auto parents = [&] {
        std::string current = root, signature;
        for (size_t i = 0; i < parts.size(); ++i) {
            const auto a = statPath(current);
            if (!(a.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) || !LIBSSH2_SFTP_S_ISDIR(a.permissions) || canonical(current) != current)
                throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_folder_contains_symbolic_links_or_has_changed]");
            signature += field(current) + field(std::to_string(a.permissions)) + field(std::to_string(a.uid)) + field(std::to_string(a.gid));
            if (i + 1 < parts.size()) current = (current == "/" ? "" : current) + "/" + parts[i];
        }
        return signature;
    };
    const std::string parentVersion = parents();
    auto closeHandle = [&] {
        if (!upload_) return;
        retry([&] { int rc = libssh2_sftp_close_handle(upload_); if (rc != LIBSSH2_ERROR_EAGAIN) upload_ = nullptr; return rc; }, "[AGENTGO_NATIVE:workspace_native_could_not_confirm_the_file_was_closed]");
    };
    auto open = [&](const std::string& name, unsigned long flags, long mode) {
        const auto until = Clock::now() + std::chrono::seconds(15);
        while (!(upload_ = libssh2_sftp_open_ex(sftp_, name.c_str(), name.size(), flags, mode, LIBSSH2_SFTP_OPENFILE))) {
            if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_open_the_sftp_file_check_permissions]");
            waitSocket(until);
        }
    };
    auto readFile = [&](const std::string& name) {
        if (parents() != parentVersion) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_folder_attributes_changed_read_the_file_again]");
        File file; const auto before = statPath(name); regular(before);
        if (canonical(name) != name) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_file_path_contains_symbolic_links_and_remains]");
        open(name, LIBSSH2_FXF_READ, 0);
        retry([&] { return libssh2_sftp_fstat(upload_, &file.attributes); }, "[AGENTGO_NATIVE:workspace_native_could_not_verify_file_attributes]"); regular(file.attributes);
        if (metadata(before) != metadata(file.attributes)) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_file_changed_read_it_again]");
        char buffer[8192]; auto until = Clock::now() + std::chrono::seconds(30);
        while (!stopped_) {
            const ssize_t count = libssh2_sftp_read(upload_, buffer, sizeof(buffer));
            if (count == LIBSSH2_ERROR_EAGAIN) { waitSocket(until); continue; }
            if (count < 0) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_file_read_interrupted]");
            if (!count) break;
            file.bytes.append(buffer, count);
            if (file.bytes.size() > LIMIT) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_file_exceeds_64_kib]");
            until = Clock::now() + std::chrono::seconds(30);
        }
        if (stopped_) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_editing_cancelled]");
        LIBSSH2_SFTP_ATTRIBUTES after{};
        retry([&] { return libssh2_sftp_fstat(upload_, &after); }, "[AGENTGO_NATIVE:workspace_native_could_not_verify_file_state]"); regular(after);
        const auto named = statPath(name); regular(named);
        if (file.bytes.size() != before.filesize || metadata(before) != metadata(after) || metadata(before) != metadata(named) || parents() != parentVersion)
            throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_file_changed_while_being_read_read_it]");
        closeHandle(); text(file.bytes);
        file.revision = digest("agentgo-sftp-edit-v1\n" + field(name) + field(parentVersion) + field(metadata(after)) + field(file.bytes));
        return file;
    };
    // Serializes this process only. SFTP v3 offers no cross-device compare-and-swap or reliable inode/ACL/nlink queries.
    std::unique_lock<std::timed_mutex> localLock(saves, std::defer_lock);
    if (!expected.empty()) while (!localLock.try_lock_for(std::chrono::milliseconds(100))) {
        if (stopped_) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_editing_cancelled]");
    }
    auto file = readFile(path);
    std::string temporary;
    try {
        if (!expected.empty()) {
            if (file.revision != expected) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_remote_content_or_regular_attributes_changed_verify_and]");
            if (!(file.attributes.permissions & 0200)) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_the_file_is_read_only_and_was_not]");
            if (text(draft) != draft || draft.find('\r') != std::string::npos) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_edited_content_must_be_utf_8_lf_text]");
            std::string output = bom(file.bytes) ? "\xef\xbb\xbf" : "";
            const bool windows = file.bytes.find("\r\n") != std::string::npos;
            for (char byte : draft) { if (windows && byte == '\n') output += '\r'; output += byte; }
            text(output);
            unsigned char random[16]; if (RAND_bytes(random, sizeof(random)) != 1) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_create_a_secure_temporary_file_name]");
            const auto candidate = parent + ".agentgo-edit-" + digest(std::string(reinterpret_cast<char*>(random), sizeof(random))).substr(0, 32);
            open(candidate, LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_EXCL, 0600); temporary = candidate;
            LIBSSH2_SFTP_ATTRIBUTES created{};
            retry([&] { return libssh2_sftp_fstat(upload_, &created); }, "[AGENTGO_NATIVE:workspace_native_could_not_confirm_temporary_file_attributes]"); regular(created);
            if (created.filesize != 0 || created.uid != file.attributes.uid || (created.permissions & 0777) != 0600)
                throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_could_not_preserve_ownership_or_private_temporary_permissions]");
            size_t offset = 0; auto until = Clock::now() + std::chrono::seconds(30);
            while (offset < output.size()) {
                if (stopped_) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_editing_cancelled]");
                const auto count = libssh2_sftp_write(upload_, output.data() + offset, output.size() - offset);
                if (count == LIBSSH2_ERROR_EAGAIN) { waitSocket(until); continue; }
                if (count <= 0) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_temporary_file_write_failed]");
                offset += count; until = Clock::now() + std::chrono::seconds(30);
            }
            LIBSSH2_SFTP_ATTRIBUTES permissions{}; permissions.flags = LIBSSH2_SFTP_ATTR_PERMISSIONS | LIBSSH2_SFTP_ATTR_UIDGID;
            permissions.permissions = file.attributes.permissions & 0777; permissions.uid = file.attributes.uid; permissions.gid = file.attributes.gid;
            retry([&] { return libssh2_sftp_fsetstat(upload_, &permissions); }, "[AGENTGO_NATIVE:workspace_native_could_not_preserve_original_regular_permissions_or_group]");
            retry([&] { return libssh2_sftp_fsync(upload_); }, "[AGENTGO_NATIVE:workspace_native_the_server_does_not_support_fsync_or_the]");
            retry([&] { return libssh2_sftp_fstat(upload_, &created); }, "[AGENTGO_NATIVE:workspace_native_could_not_confirm_the_temporary_write]"); regular(created);
            if (created.filesize != output.size() || (created.permissions & 0777) != permissions.permissions || created.uid != permissions.uid || created.gid != permissions.gid)
                throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_temporary_file_size_or_regular_attributes_do_not]");
            closeHandle();
            if (readFile(temporary).bytes != output) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_temporary_file_content_verification_failed_the_original_file]");
            if (readFile(path).revision != expected) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_remote_changes_detected_before_saving_verify_the_file]");
            if (stopped_) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_editing_cancelled]");
            // Explicit extension, NOT libssh2_sftp_rename (which can fall back to weaker semantics).
            retry([&] { return libssh2_sftp_posix_rename_ex(sftp_, temporary.c_str(), temporary.size(), path.c_str(), path.size()); },
                "[AGENTGO_NATIVE:workspace_native_atomic_replacement_not_confirmed_posix_rename_openssh_com]");
            temporary.clear();
            file = readFile(path);
            if (file.bytes != output) throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_remote_content_differs_after_saving_verify_the_file]");
        }
    } catch (const std::exception& error) {
        bool residue = !temporary.empty();
        if (residue && !stopped_) {
            try { closeHandle(); retry([&] { return libssh2_sftp_unlink(sftp_, temporary.c_str()); }, "[AGENTGO_NATIVE:workspace_native_temporary_file_cleanup_failed]", 3); residue = false; } catch (...) {}
        }
        throw std::runtime_error(std::string(error.what()) + (residue ? "[AGENTGO_NATIVE:workspace_native_temporary_agentgo_edit_files_may_remain]" : ""));
    }
    if (stopped_) return;
    std::lock_guard<std::mutex> lock(mutex_);
    snapshot_.output = file.revision + "\n" + base64(file.bytes);
    snapshot_.exitCode = 0; snapshot_.phase = "closed"; snapshot_.message = expected.empty() ? "[AGENTGO_NATIVE:workspace_native_file_read]" : "[AGENTGO_NATIVE:workspace_native_file_saved_and_verified]";
}
}
