# Real SSH integration tests

This fixture launches a temporary authenticated SSH server backed by a real PTY and /bin/sh. It never enables or modifies system sshd. The automated runner binds only 127.0.0.1, generates one-time credentials in a private temporary directory and removes them when finished.

## macOS preparation

Build the application or run scripts/prepare-ssh-deps.mjs to fetch the pinned libssh2 source. Have a macOS OpenSSL development installation available (the default prefix is /opt/homebrew/opt/openssl@3).

From the repository root:

    python3 -m venv .ssh-test/venv
    .ssh-test/venv/bin/python -m pip install -r tests/ssh/requirements.txt
    node tests/ssh/build-probe.mjs
    node tests/ssh/run-local.mjs

Use Python 3.10+; CI and local fixtures share the direct dependency pins in `requirements.txt`. Python is needed only on the test host, not on the SSH target for SFTP editing.

NERVLET_TEST_OPENSSL overrides the OpenSSL prefix. NERVLET_TEST_PYTHON and NERVLET_SSH_PROBE override the fixture interpreter and compiled probe. Build output stays under ignored .ssh-test/.

## Coverage

The probe compiles the application's actual Session.cpp, with AddressSanitizer and UndefinedBehaviorSanitizer. libssh2 uses the same pinned source revision as the HarmonyOS build; the macOS probe links host OpenSSL, while the HAP links the cross-compiled OpenSSL 3.5.8 archive.

Each run checks the expected server fingerprint, rejects a wrong trust value and a wrong password, then authenticates using password, a plain OpenSSH private key or an encrypted OpenSSH private key. It executes shell commands, resizes PTY, sends Ctrl+C, verifies UTF-8 output, opens a second independent session, closes the first and confirms the second still works, then checks remote EOF.

This does not test ArkWeb, the HarmonyOS N-API bridge, native soft-keyboard behavior, real device networking or folded/unfolded geometry. Those require the signed HAP on a device.

## Non-PTY data channels

Build with the same build-probe.mjs command, then run:

    node tests/ssh/run-data-local.mjs

This separate loopback-only fixture exercises the production Session.cpp exec and
SFTP paths, with ASAN/UBSAN enabled. It checks absence of PTY allocation, every
byte value through stdin/stdout, separately retained stderr, nonzero exit status,
output after stdin EOF, more than 6 MiB of output under consumer backpressure,
chunked binary uploads, 0600 permissions, exclusive creation without overwriting
an existing file, absolute-path validation, and independent cancellation.

Both runners require permission to listen on 127.0.0.1. A sandbox EPERM at bind
means the integration scenarios have not run; successful probe compilation is not
an SSH connectivity pass. Neither runner changes system sshd or uses a real host.

The ArkTS SshDataTransport contract exposes stdout/stderr as separate base64 byte
chunks. Decode incrementally across polls, retain output in the closing snapshot,
and consider upload successful only after phase=closed and exitCode=0. A false
writeBytes result can be backpressure; retry without dropping or resending already
accepted chunks. finishInput drains input and sends EOF, while close cancels the
whole connection. Failed/cancelled uploads leave a partial exclusive temporary
file for the bootstrap owner to clean up safely.

## SFTP downloads

After preparing the native libssh2 probe build and Python environment above:

    NERVLET_TEST_PYTHON=.ssh-test/venv/bin/python node --test tests/ssh/download-native.test.mjs

This compiles the production download worker with ASAN/UBSAN and uses a loopback
SFTP server to verify exact binary contents beyond the preview/output limits,
empty files, Unicode/newline/shell-metacharacter paths, symlinks, bounded buffering
under a slow consumer, cancellation, changed files, permission failures and disconnection.
Without the host probe dependencies, this suite explicitly skips rather than
claiming native coverage. ArkTS tests separately exercise asynchronous disk
backpressure, private staging cleanup, system-picker cancellation, and routing
through Cloudflare. The real picker and device storage still need phone verification.

## SFTP text editing

With the same native probe build and Python environment:

    NERVLET_TEST_PYTHON=.ssh-test/venv/bin/python node --test tests/ssh/text-file-native.test.mjs

The production text-file worker runs under ASAN/UBSAN against an SFTP-only server
(no shell or exec). Coverage includes literal paths, BOM/CRLF, empty files, UTF-8
and size limits, ordinary permissions, symlink/traversal rejection, revision
conflicts (including same-size, same-mtime edits), staging cleanup and read-back
after cancellation, disconnection or a lost acknowledgement. Unsupported
`fsync@openssh.com` or `posix-rename@openssh.com` fails closed; the fixture rejects
ordinary rename to catch unsafe fallback. A hard-link case explicitly verifies
SFTP v3's ordinary-replacement limitation, not cross-device locking or ACL/xattr
preservation. Missing host dependencies produce explicit skips, not native passes.
Client controller tests separately cover consent, draft retention and late results.

## TCP port forwarding

After building the probes, run `node tests/ssh/run-forward-local.mjs`.
It compiles the production forwarding worker with ASAN/UBSAN and tests both SSH
local and remote forwarding against a temporary loopback SSH server: concurrent
binary streams larger than the buffers, half-close with a response after EOF,
localhost address fallback, occupied listeners, stop/restart, and server rejection.
No SSH host configuration is modified. Device networking and HarmonyOS background
limits still require separate phone checks.
