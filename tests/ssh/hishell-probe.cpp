#include "ssh/Session.h"
#include <chrono>
#include <iostream>
#include <thread>
#include <csignal>

using nervlet::ssh::Session;
int main(int argc, char** argv) {
    if (argc != 5) return 2;
    signal(SIGPIPE, SIG_IGN);
    std::string op(argv[2]), key;
    std::getline(std::cin, key);
    auto mode = op == "control" ? Session::Mode::HiShellControl : op == "pair" ? Session::Mode::Pair : op == "upload" ? Session::Mode::Upload :
        op == "download" ? Session::Mode::Download : op == "edit" ? Session::Mode::TextFile :
        op == "terminal" ? Session::Mode::Terminal : Session::Mode::Exec;
    auto client = std::make_shared<Session>("127.0.0.1", std::stoi(argv[1]), argv[3], mode, 0600, std::stoull(argv[4]));
    if (!client->startHiShell(key)) return 4;
    client->resize(105, 35);
    const std::string input(std::istreambuf_iterator<char>{std::cin}, {});
    size_t written = 0;
    bool eof = false;
    if (mode == Session::Mode::Terminal) std::this_thread::sleep_for(std::chrono::milliseconds(450));
    for (int i = 0; i < 3000; i++) {
        auto s = client->drain();
        std::cout << s.output;
        std::cerr << s.stderrOutput;
        if (s.phase == "closed") return s.exitCode;
        if (s.phase == "error") { std::cerr << s.message; return 6; }
        if (s.phase == "ready" && !eof) {
            if (written < input.size()) {
                const auto part = input.substr(written, 65536);
                if (client->write(part)) written += part.size();
            } else if (mode != Session::Mode::Terminal && mode != Session::Mode::Download) eof = client->finishInput();
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(4));
    }
    client->cancel();
    return 7;
}
