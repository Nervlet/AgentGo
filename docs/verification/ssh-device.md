# Native SSH device verification — 2026-09-07

The signed HarmonyOS application connected to an existing macOS SSH server using an RSA-4096 private key. The displayed server SHA-256 fingerprint was checked against the workstation's existing known_hosts entry before accepting it in the app.

Verified on the phone:
- native TCP / SSH handshake and persisted host fingerprint;
- in-memory private-key authentication and the connected state;
- ArkWeb / xterm rendering the actual remote fish shell;
- native command input, Ctrl+C and a successful pwd response;
- remote home-directory response matched the independent OpenSSH check.

The initial UI-automation attempt wrapped long multiline text in quotation marks. Input was corrected and compared in memory with the original key, without logging its contents. A fresh connection subsequently authenticated successfully. Temporary UI-dump files containing the transient input were removed. No key was added to source code, workbench configuration or a persistent identity store.

This verifies a real HarmonyOS private-key session. Device password login, encrypted-key input, multi-terminal runtime behavior and long-duration background recovery remain separate checks.
