#include "ssh/Session.h"
#include <chrono>
#include <fstream>
#include <iostream>
#include <iterator>
#include <thread>
using namespace nervlet::ssh;
std::string read(const char* file) { std::ifstream in(file, std::ios::binary); return std::string(std::istreambuf_iterator<char>(in), {}); }
int main(int argc, char** argv) {
    if (argc != 8) return 2;
    auto session = std::make_shared<Session>("127.0.0.1", std::stoi(argv[1]), argv[4], Session::Mode::TextFile);
    if (!session->start()) return 3;
    const auto password = read(argv[3]), request = read(argv[5]); const std::string mode = argv[7];
    std::ofstream output(argv[6], std::ios::binary);
    bool authenticated = false, sent = false, cancelled = false;
    auto sentAt = std::chrono::steady_clock::now();
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(25);
    while (std::chrono::steady_clock::now() < deadline) {
        const auto state = session->drain();
        if (state.phase == "verify" && (state.fingerprint != argv[2] || !session->trust(argv[2]))) return 4;
        if (state.phase == "auth" && !authenticated) authenticated = session->authenticate("edit-test", "password", password, "");
        if (state.phase == "ready" && !sent) {
            if (!session->write(request) || !session->finishInput()) return 5;
            sent = true; sentAt = std::chrono::steady_clock::now();
        }
        if (mode == "cancel" && sent && !cancelled && std::chrono::steady_clock::now() - sentAt > std::chrono::milliseconds(300)) { cancelled = true; session->cancel(); }
        output.write(state.output.data(), state.output.size());
        if (state.phase == "error" || state.phase == "closed") {
            output.close(); session->cancel();
            if (state.phase == "error") std::cerr << state.message << '\n';
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
            if (mode == "error") return state.phase == "error" ? 0 : 6;
            if (mode == "cancel") return cancelled && state.exitCode != 0 ? 0 : 7;
            return state.phase == "closed" && state.exitCode == 0 ? 0 : 8;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    session->cancel(); return 9;
}
