#include "ssh/WebSocketTunnel.h"
#include <chrono>
#include <iostream>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>
using namespace nervlet::ssh;
int main(int argc, char** argv) {
    if (argc != 5) return 2;
    signal(SIGPIPE, SIG_IGN);
    CloudflareOptions options{argv[1], "fixture.access", "synthetic-secret-never-log", argv[3], std::stoi(argv[2])};
    WebSocketTunnel tunnel(options);
    int fd = -1;
    try {
        fd = tunnel.connect();
        const std::string mode = argv[4];
        if (mode == "connect") { std::cout << "connected\n"; close(fd); tunnel.finish(); return 0; }
        std::string payload(200000, '\0');
        for (size_t i=0;i<payload.size();++i) payload[i] = static_cast<char>(i%256);
        size_t sent=0; std::string received;
        const auto deadline = std::chrono::steady_clock::now()+std::chrono::seconds(8);
        while (std::chrono::steady_clock::now()<deadline && received.size()<payload.size()) {
            pollfd p{fd, static_cast<short>(POLLIN | (sent<payload.size()?POLLOUT:0)),0}; poll(&p,1,25);
            if ((p.revents&POLLOUT) && sent<payload.size()) {
                auto n=send(fd,payload.data()+sent,payload.size()-sent,0);if(n>0)sent+=n;
            }
            if (p.revents & (POLLIN|POLLHUP)) {
                char bytes[65536];auto n=recv(fd,bytes,sizeof(bytes),0);
                if(n>0)received.append(bytes,n);else if(n==0)break;
            }
        }
        close(fd);fd=-1;
        if(received!=payload) { std::cerr << "transport ended: " << tunnel.error() << '\n';tunnel.finish();return 3; }
        std::cout << "binary-roundtrip-ok\n";tunnel.finish();return 0;
    } catch(const std::exception& e) { if(fd>=0)close(fd);std::cerr << e.what()<<'\n';tunnel.finish();return 1; }
}
