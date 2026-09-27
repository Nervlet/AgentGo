#include "ssh/Session.h"
#include <arpa/inet.h>
#include <fstream>
#include <iostream>
#include <thread>
#include <future>
#include <vector>
#include <sys/socket.h>
#include <unistd.h>
using namespace nervlet::ssh;
using namespace std::chrono_literals;
void require(bool ok, const char* why) { if (!ok) throw std::runtime_error(why); }
int listener(int& port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0); require(fd >= 0, "socket");
    int yes = 1; setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    sockaddr_in addr{}; addr.sin_family = AF_INET; addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK); addr.sin_port = htons(port);
    require(bind(fd, (sockaddr*)&addr, sizeof(addr)) == 0, "bind"); require(listen(fd, 16) == 0, "listen");
    socklen_t len = sizeof(addr); getsockname(fd, (sockaddr*)&addr, &len); port = ntohs(addr.sin_port); return fd;
}
int availablePort() { int port = 0; int fd = listener(port); close(fd); return port; }
int connectTo(int port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    timeval timeout{15, 0}; setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)); setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    int yes = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
    sockaddr_in addr{}; addr.sin_family = AF_INET; addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK); addr.sin_port = htons(port);
    if (connect(fd, (sockaddr*)&addr, sizeof(addr))) { close(fd); return -1; } return fd;
}
void writeAll(int fd, const std::string& value) {
    size_t offset = 0;
    while (offset < value.size()) { auto n = send(fd, value.data() + offset, value.size() - offset, 0); require(n > 0, "write lost"); offset += n; }
}
Snapshot awaitPhase(const std::shared_ptr<Session>& session, const std::string& phase) {
    for (int i = 0; i < 1500; ++i) {
        auto s = session->drain(); if (s.phase == phase) return s;
        if (s.phase == "error" || s.phase == "closed") throw std::runtime_error(s.message);
        std::this_thread::sleep_for(10ms);
    }
    throw std::runtime_error("phase timed out: " + phase);
}
std::shared_ptr<Session> start(int sshPort, ForwardRule rule, const std::string& password, const std::string& fingerprint, bool denied = false) {
    auto session = std::make_shared<Session>("127.0.0.1", sshPort, "", Session::Mode::Forward);
    session->setForwardRule(rule); require(session->start(), "start");
    auto verify = awaitPhase(session, "verify"); require(verify.fingerprint == fingerprint, "fingerprint mismatch");
    require(!session->trust("wrong"), "incorrect trust accepted");
    require(session->trust(fingerprint), "trust"); awaitPhase(session, "auth");
    require(session->authenticate(denied ? "denied" : "test", "password", password, ""), "auth"); return session;
}
void transfer(int port, size_t size) {
    int fd = connectTo(port); require(fd >= 0, "forward connect");
    std::string payload(size, '\0'); for (size_t i = 0; i < size; ++i) payload[i] = i % 256;
    auto sender = std::async(std::launch::async, [&] { writeAll(fd, payload); shutdown(fd, SHUT_WR); });
    std::string output; char buf[8192];
    for (;;) { auto n = recv(fd, buf, sizeof(buf), 0); require(n >= 0, "forward receive timeout"); if (!n) break; output.append(buf, n); }
    sender.get(); close(fd); require(output == payload + "EOF-TAIL", "binary/half-close bytes changed");
}
int main(int argc, char** argv) {
    try {
        require(argc == 4, "args"); int sshPort = std::stoi(argv[1]); std::ifstream file(argv[3]); std::string password; std::getline(file, password);
        for (bool remote : {false, true}) {
            int target = 0; int echo = listener(target);
            auto server = std::async(std::launch::async, [&] {
                std::vector<std::future<void>> clients;
                for (int i = 0; i < 3; ++i) {
                    int fd = accept(echo, nullptr, nullptr); require(fd >= 0, "echo accept");
                    clients.push_back(std::async(std::launch::async, [fd] {
                        char buf[4096]; for (;;) { auto n = recv(fd, buf, sizeof(buf), 0); require(n >= 0, "echo read"); if (!n) break; writeAll(fd, std::string(buf,n)); }
                        writeAll(fd, "EOF-TAIL"); shutdown(fd, SHUT_WR); close(fd);
                    }));
                }
                for (auto& client : clients) client.get();
            });
            ForwardRule rule{remote, "127.0.0.1", availablePort(), remote ? "localhost" : "127.0.0.1", target};
            auto session = start(sshPort, rule, password, argv[2]); awaitPhase(session, "ready");
            auto one = std::async(std::launch::async, [&] { transfer(rule.listenPort, 3 * 1024 * 1024); });
            auto two = std::async(std::launch::async, [&] { transfer(rule.listenPort, 45000); });
            one.get(); two.get(); transfer(rule.listenPort, 0); server.get(); close(echo);
            auto conflict = start(sshPort, rule, password, argv[2]);
            for (int i = 0; i < 1500; ++i) { if (conflict->drain().phase == "error") break; require(i < 1499, "occupied port not rejected"); std::this_thread::sleep_for(10ms); }
            conflict->cancel(); session->cancel();
            bool released = false;
            for (int i = 0; i < 200; ++i) { int fd = connectTo(rule.listenPort); if (fd < 0) { released = true; break; } close(fd); std::this_thread::sleep_for(10ms); }
            require(released, "listener leaked after stop");
            auto restarted = start(sshPort, rule, password, argv[2]); awaitPhase(restarted, "ready"); restarted->cancel();
            std::cout << "PASS " << (remote ? "remote" : "local") << " forwarding: concurrent binary streams, half-close, occupied port, stop/restart\n";
        }
        ForwardRule denied{true, "127.0.0.1", availablePort(), "127.0.0.1", 9999};
        auto rejected = start(sshPort, denied, password, argv[2], true);
        for (int i = 0; i < 1500; ++i) { if (rejected->drain().phase == "error") break; require(i < 1499, "server rejection missing"); std::this_thread::sleep_for(10ms); }
        rejected->cancel(); std::this_thread::sleep_for(500ms);
        std::cout << "PASS server forwarding rejection\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
