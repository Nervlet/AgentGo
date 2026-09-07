# Real SSH integration tests

This fixture launches a temporary authenticated SSH server backed by a real PTY and /bin/sh. It never enables or modifies system sshd. The automated runner binds only 127.0.0.1, generates one-time credentials in a private temporary directory and removes them when finished.

## macOS preparation

Build the application or run scripts/prepare-ssh-deps.mjs to fetch the pinned libssh2 source. Have a macOS OpenSSL development installation available (the default prefix is /opt/homebrew/opt/openssl@3).

From the repository root:

    python3 -m venv .ssh-test/venv
    .ssh-test/venv/bin/python -m pip install asyncssh==2.24.0 bcrypt==5.0.0
    node tests/ssh/build-probe.mjs
    node tests/ssh/run-local.mjs

NERVLET_TEST_OPENSSL overrides the OpenSSL prefix. NERVLET_TEST_PYTHON and NERVLET_SSH_PROBE override the fixture interpreter and compiled probe. Build output stays under ignored .ssh-test/.

## Coverage

The probe compiles the application's actual Session.cpp, with AddressSanitizer and UndefinedBehaviorSanitizer. libssh2 uses the same pinned source revision as the HarmonyOS build; the macOS probe links host OpenSSL, while the HAP links the cross-compiled OpenSSL 3.5.8 archive.

Each run checks the expected server fingerprint, rejects a wrong trust value and a wrong password, then authenticates using password, a plain OpenSSH private key or an encrypted OpenSSH private key. It executes shell commands, resizes PTY, sends Ctrl+C, verifies UTF-8 output, opens a second independent session, closes the first and confirms the second still works, then checks remote EOF.

This does not test ArkWeb, the HarmonyOS N-API bridge, native soft-keyboard behavior, real device networking or folded/unfolded geometry. Those require the signed HAP on a device.
