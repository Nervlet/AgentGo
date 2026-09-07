#pragma once
#include <string>
namespace nervlet::credentials {
struct KeyMaterial {
    std::string privateKey, publicKey, fingerprint, algorithm;
    bool encrypted = false;
    ~KeyMaterial();
};
KeyMaterial generateEd25519();
KeyMaterial inspectKey(const std::string& text, const std::string& passphrase);
}
