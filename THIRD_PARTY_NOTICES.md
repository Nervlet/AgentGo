# Third-party components

The application packages the following components. Their license texts are included in entry/src/main/resources/rawfile/licenses/ and therefore in the HAP.

- OpenSSL 3.5.8 — Apache-2.0; [upstream release](https://github.com/openssl/openssl/releases/tag/openssl-3.5.8), license OpenSSL.txt. Copyright The OpenSSL Project Authors.
- libssh2 — BSD-3-Clause, pinned upstream commit 8e181e7a8e2ded832be63d2e0749d8ff8dc26cd6; [source](https://github.com/libssh2/libssh2/tree/8e181e7a8e2ded832be63d2e0749d8ff8dc26cd6), license libssh2.txt. This is a pinned source snapshot, not a claim of a newer numbered release.
- xterm.js, @xterm/addon-fit, @xterm/addon-web-links and @xterm/addon-unicode11 — MIT; exact versions are pinned in web-terminal/package-lock.json; licenses xterm.txt, addon-fit.txt, addon-web-links.txt and addon-unicode11.txt. Copyright The xterm.js authors.

Native archive SHA-256 checksums and cross-compilation options are fixed in scripts/prepare-ssh-deps.mjs. Upstream source is unmodified; build settings disable shared libraries, optional examples/tests and zlib compression.

The optional local integration test uses AsyncSSH (EPL-2.0) with cryptography and bcrypt in an ignored Python virtual environment. These testing dependencies are not distributed in the app.
