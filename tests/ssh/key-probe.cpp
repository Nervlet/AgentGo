#include "credentials/KeyCodec.h"
#include <fstream>
#include <iostream>
#include <iterator>
int main(int argc, char** argv) {
    try {
        if (argc != 3) return 2;
        nervlet::credentials::KeyMaterial key;
        if (std::string(argv[1]) == "generate") {
            key = nervlet::credentials::generateEd25519();
            std::ofstream file(argv[2]); file << key.privateKey;
        } else {
            std::ifstream file(argv[2]); std::string text((std::istreambuf_iterator<char>(file)), {}), passphrase;
            std::getline(std::cin, passphrase); key = nervlet::credentials::inspectKey(text, passphrase);
        }
        std::cout << key.publicKey << '\n' << key.fingerprint << '\n' << key.algorithm << '\n';
        return 0;
    } catch (const std::exception& error) { std::cerr << error.what() << '\n'; return 1; }
}
