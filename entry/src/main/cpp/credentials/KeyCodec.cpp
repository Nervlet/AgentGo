#include "KeyCodec.h"
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/sha.h>
#include <openssl/core_names.h>
#include <openssl/param_build.h>
#include <openssl/rand.h>
#include <algorithm>
#include <cstring>
#include <memory>
#include <stdexcept>
#include <vector>
namespace nervlet::credentials {
namespace {
using Key = std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)>;
using Bio = std::unique_ptr<BIO, decltype(&BIO_free)>;
using Num = std::unique_ptr<BIGNUM, decltype(&BN_clear_free)>;
void check(bool value, const char* message = "[AGENTGO_NATIVE:workspace_native_invalid_private_key_format_or_incorrect_passphrase]") { if (!value) throw std::runtime_error(message); }
std::string b64(const std::string& input) {
    std::string out(4 * ((input.size() + 2) / 3), '\0');
    EVP_EncodeBlock(reinterpret_cast<unsigned char*>(out.data()), reinterpret_cast<const unsigned char*>(input.data()), input.size()); return out;
}
void field(std::string& out, const std::string& text) {
    uint32_t n = text.size(); for (int i = 3; i >= 0; --i) out.push_back(static_cast<char>(n >> (8 * i))); out += text;
}
std::string mpint(const BIGNUM* bn) {
    std::string out(BN_num_bytes(bn), '\0'); BN_bn2bin(bn, reinterpret_cast<unsigned char*>(out.data()));
    if (!out.empty() && (static_cast<unsigned char>(out[0]) & 0x80)) out.insert(out.begin(), '\0'); return out;
}
struct Reader {
    const std::string& data; size_t pos = 0;
    uint32_t number() { check(pos + 4 <= data.size()); uint32_t n = 0; for (int i = 0; i < 4; ++i) n = (n << 8) | static_cast<unsigned char>(data[pos++]); return n; }
    std::string next() { auto n = number(); check(n <= data.size() - pos); auto value = data.substr(pos, n); pos += n; return value; }
};
std::string publicBlob(EVP_PKEY* key, std::string& type) {
    std::string blob;
    if (EVP_PKEY_is_a(key, "ED25519")) {
        type = "ssh-ed25519"; unsigned char bytes[32]; size_t size = sizeof(bytes);
        check(EVP_PKEY_get_raw_public_key(key, bytes, &size) == 1 && size == 32);
        field(blob, type); field(blob, std::string(reinterpret_cast<char*>(bytes), size));
    } else if (EVP_PKEY_is_a(key, "RSA")) {
        type = "ssh-rsa"; BIGNUM *n = nullptr, *e = nullptr;
        check(EVP_PKEY_get_bn_param(key, OSSL_PKEY_PARAM_RSA_N, &n) == 1);
        Num nn(n, BN_clear_free); check(EVP_PKEY_get_bn_param(key, OSSL_PKEY_PARAM_RSA_E, &e) == 1); Num ee(e, BN_clear_free);
        field(blob, type); field(blob, mpint(e)); field(blob, mpint(n));
    } else throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_ed25519_and_rsa_private_keys_are_supported]");
    return blob;
}
void describe(KeyMaterial& result, const std::string& blob) {
    Reader reader{blob}; const auto type = reader.next();
    check(type == "ssh-ed25519" || type == "ssh-rsa", "[AGENTGO_NATIVE:workspace_native_ed25519_and_rsa_private_keys_are_supported]");
    result.algorithm = type == "ssh-ed25519" ? "Ed25519" : "RSA";
    result.publicKey = type + " " + b64(blob);
    unsigned char digest[SHA256_DIGEST_LENGTH]; SHA256(reinterpret_cast<const unsigned char*>(blob.data()), blob.size(), digest);
    auto hash = b64(std::string(reinterpret_cast<char*>(digest), sizeof(digest)));
    while (!hash.empty() && hash.back() == '=') hash.pop_back(); result.fingerprint = "SHA256:" + hash;
}
int password(char* buffer, int size, int, void* data) {
    const auto& value = *static_cast<const std::string*>(data);
    if (value.size() > static_cast<size_t>(size)) return 0;
    std::memcpy(buffer, value.data(), value.size()); return value.size();
}
std::string decodeOpenSsh(const std::string& text) {
    const std::string header = "-----BEGIN OPENSSH PRIVATE KEY-----", footer = "-----END OPENSSH PRIVATE KEY-----";
    auto start = text.find(header), end = text.find(footer);
    check(start != std::string::npos && end != std::string::npos && end > start);
    std::string encoded = text.substr(start + header.size(), end - start - header.size());
    encoded.erase(std::remove_if(encoded.begin(), encoded.end(), [](unsigned char c) { return c == ' ' || c == '\t' || c == '\r' || c == '\n'; }), encoded.end());
    check(!encoded.empty() && encoded.size() % 4 == 0);
    std::string out(encoded.size() / 4 * 3, '\0'); int n = EVP_DecodeBlock(reinterpret_cast<unsigned char*>(out.data()), reinterpret_cast<const unsigned char*>(encoded.data()), encoded.size());
    check(n > 0); if (encoded.back() == '=') --n; if (encoded[encoded.size()-2] == '=') --n; out.resize(n); return out;
}
void validatePlainOpenSsh(const std::string& section, const std::string& blob) {
    Reader r{section}; auto checkInt = r.number(); check(checkInt == r.number()); const auto type = r.next();
    std::string actual; field(actual, type);
    if (type == "ssh-ed25519") {
        const auto pub = r.next(); auto priv = r.next(); check(pub.size() == 32 && priv.size() == 64);
        Key key(EVP_PKEY_new_raw_private_key(EVP_PKEY_ED25519, nullptr, reinterpret_cast<const unsigned char*>(priv.data()), 32), EVP_PKEY_free);
        check(key != nullptr); std::string keyType; actual = publicBlob(key.get(), keyType);
        const bool matches = priv.substr(32) == pub; OPENSSL_cleanse(priv.data(), priv.size()); check(matches);
    } else if (type == "ssh-rsa") {
        auto n = r.next(), e = r.next(), d = r.next(), iqmp = r.next(), p = r.next(), q = r.next();
        field(actual, e); field(actual, n);
        Num bnN(BN_bin2bn(reinterpret_cast<const unsigned char*>(n.data()), n.size(), nullptr), BN_clear_free);
        Num bnE(BN_bin2bn(reinterpret_cast<const unsigned char*>(e.data()), e.size(), nullptr), BN_clear_free);
        Num bnD(BN_bin2bn(reinterpret_cast<const unsigned char*>(d.data()), d.size(), nullptr), BN_clear_free);
        Num bnP(BN_bin2bn(reinterpret_cast<const unsigned char*>(p.data()), p.size(), nullptr), BN_clear_free);
        Num bnQ(BN_bin2bn(reinterpret_cast<const unsigned char*>(q.data()), q.size(), nullptr), BN_clear_free);
        OPENSSL_cleanse(d.data(), d.size()); OPENSSL_cleanse(iqmp.data(), iqmp.size()); OPENSSL_cleanse(p.data(), p.size()); OPENSSL_cleanse(q.data(), q.size());
        std::unique_ptr<OSSL_PARAM_BLD, decltype(&OSSL_PARAM_BLD_free)> builder(OSSL_PARAM_BLD_new(), OSSL_PARAM_BLD_free);
        check(builder && bnN && bnE && bnD && bnP && bnQ);
        check(OSSL_PARAM_BLD_push_BN(builder.get(), OSSL_PKEY_PARAM_RSA_N, bnN.get()) && OSSL_PARAM_BLD_push_BN(builder.get(), OSSL_PKEY_PARAM_RSA_E, bnE.get()) &&
          OSSL_PARAM_BLD_push_BN(builder.get(), OSSL_PKEY_PARAM_RSA_D, bnD.get()) && OSSL_PARAM_BLD_push_BN(builder.get(), OSSL_PKEY_PARAM_RSA_FACTOR1, bnP.get()) && OSSL_PARAM_BLD_push_BN(builder.get(), OSSL_PKEY_PARAM_RSA_FACTOR2, bnQ.get()));
        std::unique_ptr<OSSL_PARAM, decltype(&OSSL_PARAM_free)> params(OSSL_PARAM_BLD_to_param(builder.get()), OSSL_PARAM_free);
        std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> ctx(EVP_PKEY_CTX_new_from_name(nullptr, "RSA", nullptr), EVP_PKEY_CTX_free);
        EVP_PKEY* raw = nullptr; check(ctx && params && EVP_PKEY_fromdata_init(ctx.get()) == 1);
        check(EVP_PKEY_fromdata(ctx.get(), &raw, EVP_PKEY_KEYPAIR, params.get()) == 1); Key key(raw, EVP_PKEY_free);
        std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> verify(EVP_PKEY_CTX_new(key.get(), nullptr), EVP_PKEY_CTX_free);
        check(verify && EVP_PKEY_pairwise_check(verify.get()) == 1);
    } else throw std::runtime_error("[AGENTGO_NATIVE:workspace_native_ed25519_and_rsa_private_keys_are_supported]");
    check(actual == blob); r.next(); // comment
    // OpenSSH may need zero padding bytes when the payload already fits the block.
    check(section.size() % 8 == 0 && section.size() - r.pos <= 8); unsigned char padding = 1;
    while (r.pos < section.size()) check(static_cast<unsigned char>(section[r.pos++]) == padding++);
}
}
KeyMaterial::~KeyMaterial() { if (!privateKey.empty()) OPENSSL_cleanse(privateKey.data(), privateKey.size()); }
KeyMaterial generateEd25519() {
    Key key(EVP_PKEY_Q_keygen(nullptr, nullptr, "ED25519"), EVP_PKEY_free); check(key != nullptr, "[AGENTGO_NATIVE:workspace_native_key_generation_failed]");
    std::string type; const auto blob = publicBlob(key.get(), type); Reader reader{blob}; reader.next(); const auto pub = reader.next();
    unsigned char seed[32], checkInt[4]; size_t size = sizeof(seed);
    check(EVP_PKEY_get_raw_private_key(key.get(), seed, &size) == 1 && size == 32 && RAND_bytes(checkInt, sizeof(checkInt)) == 1);
    std::string section(reinterpret_cast<char*>(checkInt), 4); section += section;
    field(section, type); field(section, pub);
    std::string privateBytes(reinterpret_cast<char*>(seed), size); privateBytes += pub; field(section, privateBytes);
    OPENSSL_cleanse(seed, sizeof(seed)); OPENSSL_cleanse(privateBytes.data(), privateBytes.size());
    field(section, ""); unsigned char pad = 1; do { section.push_back(pad++); } while (section.size() % 8 != 0);
    std::string envelope("openssh-key-v1\0", 15); field(envelope, "none"); field(envelope, "none"); field(envelope, "");
    envelope.append("\0\0\0\1", 4); field(envelope, blob); field(envelope, section);
    auto encoded = b64(envelope); KeyMaterial result; result.privateKey = "-----BEGIN OPENSSH PRIVATE KEY-----\n";
    for (size_t i = 0; i < encoded.size(); i += 70) result.privateKey += encoded.substr(i, 70) + "\n";
    result.privateKey += "-----END OPENSSH PRIVATE KEY-----\n";
    OPENSSL_cleanse(envelope.data(), envelope.size()); OPENSSL_cleanse(section.data(), section.size()); OPENSSL_cleanse(encoded.data(), encoded.size());
    describe(result, blob); return result;
}
KeyMaterial inspectKey(const std::string& text, const std::string& passphrase) {
    check(!text.empty() && text.size() <= 65536 && passphrase.size() <= 4096);
    KeyMaterial result;
    if (text.find("-----BEGIN OPENSSH PRIVATE KEY-----") != std::string::npos) {
        auto decoded = decodeOpenSsh(text);
        struct Wipe { std::string& s; ~Wipe() { OPENSSL_cleanse(s.data(), s.size()); } } wipe{decoded};
        check(decoded.size() >= 15 && decoded.compare(0, 15, std::string("openssh-key-v1\0", 15)) == 0);
        Reader reader{decoded, 15}; auto cipher = reader.next(), kdf = reader.next(), options = reader.next();
        check(reader.number() == 1); auto blob = reader.next(); auto section = reader.next(); Wipe sectionWipe{section}; check(reader.pos == decoded.size());
        describe(result, blob); result.encrypted = cipher != "none";
        if (!result.encrypted) { check(kdf == "none" && options.empty()); validatePlainOpenSsh(section, blob); }
        else {
            check(kdf == "bcrypt" && !section.empty() && (cipher == "aes256-ctr" || cipher == "aes256-cbc" || cipher == "aes128-ctr" || cipher == "aes192-ctr"), "[AGENTGO_NATIVE:workspace_native_this_openssh_private_key_encryption_method_is_not]");
            Reader params{options}; check(!params.next().empty()); check(params.number() > 0 && params.pos == options.size());
        }
    } else {
        Bio input(BIO_new_mem_buf(text.data(), text.size()), BIO_free);
        Key key(PEM_read_bio_PrivateKey(input.get(), nullptr, password, const_cast<std::string*>(&passphrase)), EVP_PKEY_free);
        check(key != nullptr); std::string type; describe(result, publicBlob(key.get(), type));
        result.encrypted = text.find("ENCRYPTED") != std::string::npos;
    }
    return result;
}
}
