# SSH implementation verification — 2026-09-07

## Completed

- ARM64 HarmonyOS signed HAP built successfully with DevEco Studio / API 23.
- Native dependencies cross-compiled: OpenSSL 3.5.8 and pinned libssh2 8e181e7a8e2ded832be63d2e0749d8ff8dc26cd6.
- Actual Session.cpp connected to a temporary AsyncSSH server with a real PTY and shell on macOS.
- Password, unencrypted OpenSSH private key, encrypted OpenSSH private key: all passed.
- Host fingerprint comparison, rejected credentials and retry, PTY resize, Ctrl+C, UTF-8 output, two independent sessions, closing one while the other continues, remote shell EOF: passed.
- Native probe used AddressSanitizer and UndefinedBehaviorSanitizer; no sanitizer errors were reported. The probe uses the same pinned libssh2 source but host OpenSSL; it is not proof that the HarmonyOS bridge has run.
- 74 unit tests passed. Tests cover session ownership, fingerprint changes and endpoint isolation, cancellation and stale asynchronous work, failed trust persistence, SDK Preferences limits and existing workspace/voice/highlighting behavior. Exact final output is in ssh-state-tests.txt.

## Device status

Subsequent device verification completed a real RSA private-key login, PTY rendering, Ctrl+C and command round trip. See [ssh-device.md](ssh-device.md). The lock-screen notes below describe the earlier build attempt.


The final signed SSH build was installed through HDC (install bundle successfully). Temporary device probe files and one-time credentials were removed after testing. Application launch was blocked with Error Code 10106102 because the phone was locked. The signed application's actual terminal rendering, N-API calls and remote login have not yet been verified on the phone.

An attempted stand-alone ARM64 shell probe was rejected by device execution policy (Permission denied). No execution-policy bypass was attempted; use the signed app's connection-test page for device validation.

## Device checklist

1. Unlock phone and launch Nervlet.
2. Settings → SSH connections → add/edit → Connection test.
3. Compare displayed SHA-256 fingerprint with a separately verified server fingerprint before trusting.
4. Authenticate and run pwd, uname -s, stty size and a UTF-8 printf.
5. Test password retry, private-key login, two terminals, terminal switching, Ctrl+C and manual reconnect.
6. Hide header / tool rail and restore; switch projects and verify session isolation.
7. Fold/unfold and show/hide the keyboard; check PTY dimensions and output.
8. Leave the connection-test page; confirm only its temporary connection closes and saved user profiles remain unchanged.

Previous onboarding and workspace-back reports in this directory describe earlier UI builds, not acceptance of the real SSH implementation.
