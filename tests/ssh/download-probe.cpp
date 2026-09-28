#include "ssh/Session.h"
#include <algorithm>
#include <chrono>
#include <fstream>
#include <iostream>
#include <iterator>
#include <thread>
using namespace nervlet::ssh;
int main(int argc, char** argv) {
    if (argc != 8) return 2;
    std::ifstream secret(argv[3]); std::string password((std::istreambuf_iterator<char>(secret)), {});
    std::ofstream output(argv[5], std::ios::binary);
    auto session = std::make_shared<Session>("127.0.0.1", std::stoi(argv[1]), argv[4], Session::Mode::Download);
    const std::string expected = argv[2], mode = argv[6];
    if (!session->start()) return 3;
    bool authenticated = false, cancelled = false, slowed = false;
    uint64_t received = 0; size_t largest = 0;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(25);
    while (std::chrono::steady_clock::now() < deadline) {
        const auto state = session->drain();
        if (state.phase == "verify") {
            if (state.fingerprint != expected || !session->trust(expected)) return 4;
        }
        if (state.phase == "auth" && !authenticated) {
            authenticated = session->authenticate("download-test", "password", password, "");
        }
        output.write(state.output.data(), state.output.size()); received += state.output.size();
        largest = std::max(largest, state.output.size());
        if (state.phase == "ready" && mode == "cancel" && !cancelled) { cancelled = true; session->cancel(); }
        if (state.phase == "ready" && std::string(argv[7]) == "slow" && !slowed) {
            slowed = true; std::this_thread::sleep_for(std::chrono::milliseconds(500));
        }
        if (state.phase == "closed" || state.phase == "error") {
            output.close(); session->cancel();
            if (state.phase == "error") std::cerr << state.message << '\n';
            std::cout << state.phase << ' ' << state.exitCode << ' ' << received << ' ' << state.totalBytes << ' ' << largest << '\n';
            if (mode == "error") return state.phase == "error" ? 0 : 5;
            if (mode == "cancel") return cancelled && state.exitCode != 0 ? 0 : 6;
            return state.phase == "closed" && state.exitCode == 0 && state.totalBytes >= 0 &&
                received == static_cast<uint64_t>(state.totalBytes) && largest <= 288 * 1024 ? 0 : 7;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    session->cancel(); return 8;
}
