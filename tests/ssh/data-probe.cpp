#include "ssh/Session.h"
#include <chrono>
#include <fstream>
#include <filesystem>
#include <openssl/evp.h>
#include <iostream>
#include <stdexcept>
#include <thread>
#include <vector>
using nervlet::ssh::Session;
using nervlet::ssh::Snapshot;
using Clock = std::chrono::steady_clock;
std::string file(const std::string& path) { std::ifstream in(path, std::ios::binary); return {std::istreambuf_iterator<char>(in), {}}; }
void expect(bool ok, const char* reason) { if (!ok) throw std::runtime_error(reason); }
std::string sha256(const std::string& bytes) {
    unsigned char digest[EVP_MAX_MD_SIZE]; unsigned int length = 0;
    expect(EVP_Digest(bytes.data(), bytes.size(), digest, &length, EVP_sha256(), nullptr) == 1, "SHA256");
    return {reinterpret_cast<const char*>(digest), length};
}
Snapshot waitTransferred(std::shared_ptr<Session> s, uint64_t bytes) {
    const auto deadline = Clock::now() + std::chrono::seconds(15);
    while (Clock::now() < deadline) {
        auto state = s->drain();
        if (state.bytesTransferred == bytes) return state;
        expect(state.phase == "ready" && state.bytesTransferred < bytes, "unexpected upload progress");
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    throw std::runtime_error("upload progress timeout");
}
Snapshot wait(std::shared_ptr<Session> s, const std::string& phase) {
    auto deadline = Clock::now() + std::chrono::seconds(15);
    while (Clock::now() < deadline) {
        auto state = s->drain();
        if (state.phase == phase) return state;
        if (state.phase == "closed" || state.phase == "error") throw std::runtime_error(state.message);
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    throw std::runtime_error("phase timeout: " + phase);
}
Snapshot collect(std::shared_ptr<Session> s, bool allowError = false) {
    Snapshot all;
    auto deadline = Clock::now() + std::chrono::seconds(25);
    while (Clock::now() < deadline) {
        auto v = s->drain(); all.output += v.output; all.stderrOutput += v.stderrOutput;
        all.phase = v.phase; all.message = v.message; all.exitCode = v.exitCode; all.bytesTransferred = v.bytesTransferred;
        if (v.phase == "closed" || (allowError && v.phase == "error")) return all;
        if (v.phase == "error") throw std::runtime_error(v.message);
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    throw std::runtime_error("data collection timeout");
}
int main(int argc, char** argv) {
    if (argc != 5) return 2;
    std::vector<std::shared_ptr<Session>> sessions;
    auto make = [&](Session::Mode mode, const std::string& target, int permissions = 0600, uint64_t resumeOffset = 0,
                    const std::string& username = "nervlet-test", const std::string& kind = "password") {
        auto s = std::make_shared<Session>("127.0.0.1", std::stoi(argv[1]), target, mode, permissions, resumeOffset); sessions.push_back(s);
        expect(s->start(), "worker start"); auto host = wait(s, "verify");
        expect(host.fingerprint == argv[2], "fingerprint");
        expect(!s->trust("SHA256:wrong"), "wrong fingerprint accepted");
        expect(s->trust(host.fingerprint), "host trust"); wait(s, "auth");
        expect(s->authenticate(username, kind, kind == "password" ? file(argv[3]) : file(std::string(argv[4]) + "/client_key"), ""), "authentication");
        return s;
    };
    auto send = [&](std::shared_ptr<Session> s, const std::string& data, bool finish = true) {
        size_t offset = 0; auto deadline = Clock::now() + std::chrono::seconds(20);
        while (offset < data.size()) {
            auto chunk = data.substr(offset, 65536);
            if (s->write(chunk)) offset += chunk.size();
            else {
                expect(Clock::now() < deadline, "input queue deadline");
                std::this_thread::sleep_for(std::chrono::milliseconds(3));
            }
        }
        if (!finish) return;
        expect(s->finishInput(), "finish input");
        expect(!s->write("late-input"), "input accepted after EOF request");
    };
    try {
        for (const auto& kind : {std::string("password"), std::string("privateKey")}) {
            const auto started = Clock::now();
            auto disconnected = make(Session::Mode::Exec, "nervlet-test:wait", 0600, 0,
                kind == "password" ? "disconnect-password" : "disconnect-key", kind);
            auto failed = collect(disconnected, true);
            expect(failed.phase == "error" && (failed.message == "[AGENTGO_NATIVE:workspace_native_connection_interrupted_during_authentication_reconnect]" ||
                failed.message == "[AGENTGO_NATIVE:workspace_native_connection_interrupted_or_timed_out_during_authentication_reconnect]"),
                "authentication disconnect did not terminate the connection");
            expect(Clock::now() - started < std::chrono::seconds(5), "authentication disconnect waited for timeout");
        }
        std::cout << "PASS password/key authentication transport disconnect terminates without credential retry\n";
        std::string bytes; bytes.reserve(1024 * 1024 + 37);
        for (size_t i = 0; i < 1024 * 1024 + 37; ++i) bytes.push_back(static_cast<char>(i % 256));
        auto exec = make(Session::Mode::Exec, "nervlet-test:binary"); wait(exec, "ready");
        send(exec, bytes); auto reply = collect(exec);
        expect(reply.output == bytes + std::string("\x00" "EOF-TAIL" "\xff", 10), "exec binary/EOF tail mismatch");
        expect(reply.stderrOutput == std::string("STERR-ONLY\x00\xff", 12), "stderr mixed or missing");
        expect(reply.exitCode == 7, "nonzero command exit status lost");
        expect(reply.bytesTransferred == bytes.size(), "exec transferred count");
        auto large = make(Session::Mode::Exec, "nervlet-test:large"); auto firstLarge = wait(large, "ready");
        std::this_thread::sleep_for(std::chrono::milliseconds(750));
        auto buffered = collect(large); buffered.output = firstLarge.output + buffered.output;
        buffered.stderrOutput = firstLarge.stderrOutput + buffered.stderrOutput;
        expect(buffered.output == std::string(96 * 32768, 'O'), "large stdout lost under backpressure");
        expect(buffered.stderrOutput == std::string(96 * 32768, 'E'), "large stderr lost under backpressure");
        expect(buffered.exitCode == 0, "large output exit");
        auto upload = make(Session::Mode::Upload, "/upload.bin"); wait(upload, "ready");
        send(upload, bytes); auto done = collect(upload);
        expect(done.exitCode == 0 && done.bytesTransferred == bytes.size(), "upload completion/count");
        expect(file(std::string(argv[4]) + "/upload.bin") == bytes, "uploaded binary differs");
        auto exists = make(Session::Mode::Upload, "/upload.bin"); auto refused = collect(exists, true);
        expect(refused.phase == "error" && refused.exitCode == -1, "existing file overwritten");
        expect(file(std::string(argv[4]) + "/upload.bin") == bytes, "EXCL changed file");
        const std::string directory = argv[4];
        const size_t offset = 131072;
        const auto prefix = bytes.substr(0, offset);
        auto interrupted = make(Session::Mode::Upload, "/resume.bin"); wait(interrupted, "ready");
        send(interrupted, prefix, false); waitTransferred(interrupted, offset);
        interrupted->cancel(); auto cancelled = collect(interrupted);
        expect(cancelled.exitCode == -1 && cancelled.bytesTransferred == offset, "partial upload reported success or wrong count");
        expect(file(directory + "/resume.bin") == prefix, "partial upload prefix differs");
        auto mismatch = make(Session::Mode::Upload, "/resume.bin", 0600, offset + 1);
        expect(collect(mismatch, true).phase == "error", "changed offset accepted");
        expect(file(directory + "/resume.bin") == prefix, "size mismatch changed partial file");
        auto wrongMode = make(Session::Mode::Upload, "/resume.bin", 0700, offset);
        expect(collect(wrongMode, true).phase == "error", "changed permissions accepted");
        std::filesystem::create_symlink("resume.bin", directory + "/linked.bin");
        auto linked = make(Session::Mode::Upload, "/linked.bin", 0600, offset);
        expect(collect(linked, true).phase == "error", "symlink resume accepted");
        expect(file(directory + "/resume.bin") == prefix, "rejected resume changed existing file");
        std::filesystem::create_directory(directory + "/directory.bin");
        auto folder = make(Session::Mode::Upload, "/directory.bin", 0600, offset);
        expect(collect(folder, true).phase == "error", "directory resume accepted");
        auto absent = make(Session::Mode::Upload, "/missing.bin", 0600, offset);
        expect(collect(absent, true).phase == "error" && !std::filesystem::exists(directory + "/missing.bin"),
            "resume created missing file");
        std::ofstream(directory + "/empty.bin", std::ios::binary).close();
        auto empty = make(Session::Mode::Upload, "/empty.bin");
        expect(collect(empty, true).phase == "error", "zero offset overwrote existing empty file");
        std::filesystem::copy_file(directory + "/resume.bin", directory + "/changed-during-open.bin");
        auto raced = make(Session::Mode::Upload, "/changed-during-open.bin", 0600, offset);
        expect(collect(raced, true).phase == "error", "file changed between LSTAT and OPEN accepted");
        expect(file(directory + "/changed-during-open.bin") == prefix + "!", "rejected changed handle wrote content");
        auto resumed = make(Session::Mode::Upload, "/resume.bin", 0600, offset);
        expect(wait(resumed, "ready").bytesTransferred == offset, "resume progress did not begin at confirmed prefix");
        send(resumed, bytes.substr(offset)); auto resumedDone = collect(resumed);
        expect(resumedDone.exitCode == 0 && resumedDone.bytesTransferred == bytes.size(), "resumed upload count/exit");
        expect(sha256(file(directory + "/resume.bin")) == sha256(bytes), "resumed full-file SHA256 differs");
        std::cout << "PASS cancelled partial upload -> verified resume -> full SHA256, exact offset/mode/type checks, handle recheck, zero-offset EXCL\n";
        auto badPath = make(Session::Mode::Upload, "relative.bin");
        expect(collect(badPath, true).phase == "error", "relative upload path accepted");
        auto a = make(Session::Mode::Exec, "nervlet-test:wait"); wait(a, "ready");
        auto b = make(Session::Mode::Exec, "nervlet-test:wait"); wait(b, "ready");
        a->cancel(); expect(collect(a).exitCode == -1, "cancel claimed successful command exit");
        expect(b->finishInput(), "second session EOF");
        expect(collect(b).output == "WAIT-EOF-TAIL", "cancellation leaked to second session");
        std::cout << "PASS no PTY, binary stdin/stdout, separated stderr, nonzero exit, EOF tail, 6MiB output backpressure, SFTP binary upload, EXCL, path validation, independent cancellation\n";
    } catch (const std::exception& error) {
        for (auto& s : sessions) s->cancel(); std::cerr << "FAIL " << error.what() << '\n';
        std::this_thread::sleep_for(std::chrono::milliseconds(750)); return 1;
    }
    for (auto& s : sessions) s->cancel();
    std::this_thread::sleep_for(std::chrono::milliseconds(750)); return 0;
}
