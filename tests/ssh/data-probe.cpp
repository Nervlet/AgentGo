#include "ssh/Session.h"
#include <chrono>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <thread>
#include <vector>
using nervlet::ssh::Session;
using nervlet::ssh::Snapshot;
using Clock = std::chrono::steady_clock;
std::string file(const std::string& path) { std::ifstream in(path, std::ios::binary); return {std::istreambuf_iterator<char>(in), {}}; }
void expect(bool ok, const char* reason) { if (!ok) throw std::runtime_error(reason); }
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
    auto make = [&](Session::Mode mode, const std::string& target, int permissions = 0600) {
        auto s = std::make_shared<Session>("127.0.0.1", std::stoi(argv[1]), target, mode, permissions); sessions.push_back(s);
        expect(s->start(), "worker start"); auto host = wait(s, "verify");
        expect(host.fingerprint == argv[2], "fingerprint");
        expect(!s->trust("SHA256:wrong"), "wrong fingerprint accepted");
        expect(s->trust(host.fingerprint), "host trust"); wait(s, "auth");
        expect(s->authenticate("nervlet-test", "password", file(argv[3]), ""), "authentication");
        return s;
    };
    auto send = [&](std::shared_ptr<Session> s, const std::string& data) {
        size_t offset = 0; auto deadline = Clock::now() + std::chrono::seconds(20);
        while (offset < data.size()) {
            auto chunk = data.substr(offset, 65536);
            if (s->write(chunk)) offset += chunk.size();
            else {
                expect(Clock::now() < deadline, "input queue deadline");
                std::this_thread::sleep_for(std::chrono::milliseconds(3));
            }
        }
        expect(s->finishInput(), "finish input");
        expect(!s->write("late-input"), "input accepted after EOF request");
    };
    try {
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
