#include "ssh/Session.h"
#include <chrono>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <thread>
using nervlet::ssh::Session;
using Clock = std::chrono::steady_clock;
std::string file(const char* path) { std::ifstream in(path); return {std::istreambuf_iterator<char>(in), {}}; }
void expect(bool ok, const char* reason) { if (!ok) throw std::runtime_error(reason); }
nervlet::ssh::Snapshot wait(std::shared_ptr<Session> session, const std::string& phase) {
    auto deadline = Clock::now() + std::chrono::seconds(30);
    while (Clock::now() < deadline) {
        auto state = session->drain();
        if (state.phase == phase) return state;
        if (state.phase == "error" || state.phase == "closed") throw std::runtime_error(state.message);
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
    }
    throw std::runtime_error("phase timeout: " + phase);
}
std::string output(std::shared_ptr<Session> session, const std::string& marker) {
    std::string text; auto deadline = Clock::now() + std::chrono::seconds(8);
    while (Clock::now() < deadline) {
        auto state = session->drain(); text += state.output;
        if (text.find(marker) != std::string::npos) return text;
        if (state.phase == "error" || state.phase == "closed") throw std::runtime_error(state.message);
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
    }
    throw std::runtime_error("output marker missing: " + marker);
}
int main(int argc, char** argv) {
    if (argc != 7) return 2;
    auto session = std::make_shared<Session>(argv[1], std::stoi(argv[2]), "/tmp");
    auto second = std::make_shared<Session>(argv[1], std::stoi(argv[2]), "~/");
    try {
        expect(session->start(), "worker start failed"); auto key = wait(session, "verify");
        expect(key.fingerprint == argv[4], "host fingerprint mismatch");
        expect(!session->trust("SHA256:wrong"), "wrong trust accepted");
        expect(session->trust(key.fingerprint), "trust failed"); wait(session, "auth");
        for (const char* wrong : {"intentionally-wrong", "also-wrong"}) {
            expect(session->authenticate("nervlet-test", "password", wrong, ""), "retry enqueue failed");
            auto deadline = Clock::now() + std::chrono::seconds(20);
            bool rejected = false;
            while (Clock::now() < deadline) {
                auto state = session->drain();
                if (state.phase == "auth" && state.message == "[AGENTGO_NATIVE:workspace_native_authentication_failed_check_the_username_credentials_and_authentication]") { rejected = true; break; }
                expect(state.phase == "authenticating", "submitted attempt published a stale auth prompt");
                std::this_thread::sleep_for(std::chrono::milliseconds(20));
            }
            expect(rejected, "wrong password was not rejected");
        }
        expect(session->authenticate("nervlet-test", argv[3], file(argv[5]), file(argv[6])), "auth enqueue failed");
        wait(session, "ready");
        session->write("uname -s\r"); output(session, "Darwin");
        session->resize(111, 37); std::this_thread::sleep_for(std::chrono::milliseconds(250));
        session->write("stty size\r"); output(session, "37 111");
        session->write("sleep 30\r"); std::this_thread::sleep_for(std::chrono::milliseconds(200));
        session->write("\x03"); session->write("printf '\\116\\105\\122\\126\\114\\105\\124\\137\\120\\124\\131\\137\\117\\113\\n'\r");
        output(session, "NERVLET_PTY_OK");
        session->write("printf '\\344\\275\\240\\345\\245\\275\\n'\r"); output(session, "你好");
        expect(second->start(), "second worker failed"); auto secondKey = wait(second, "verify");
        expect(secondKey.fingerprint == argv[4] && second->trust(secondKey.fingerprint), "second key failed");
        wait(second, "auth"); second->authenticate("nervlet-test", argv[3], file(argv[5]), file(argv[6])); wait(second, "ready");
        session->write("cd /tmp\r"); session->cancel(); wait(session, "closed");
        second->write("uname -s\r"); output(second, "Darwin");
        second->write("exit\r"); wait(second, "closed");
        std::cout << "PASS fingerprint, " << argv[3] << " auth retry, real shell, resize, Ctrl+C, UTF-8, two sessions, EOF, disconnect\n";
        return 0;
    } catch (const std::exception& error) { session->cancel(); second->cancel(); std::cerr << "FAIL " << error.what() << '\n'; return 1; }
}
