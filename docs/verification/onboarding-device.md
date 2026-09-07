# Onboarding C — 2026-09-07

Baseline commit: ae6b2a0. Changes are on codex/onboarding-start.

## Build and tests

- Signed HarmonyOS HAP builds successfully using scripts/build-hap.mjs.
- 62 model, persistence, voice lifecycle and syntax tests pass. See onboarding-tests.txt.
- Two existing Preferences API exception warnings remain in WorkbenchStore.ets.

## Native device verification

Device: wireless HarmonyOS foldable, 2584 x 1828, dark system theme.

- Installed by replacement; existing selected demo task and history survived the update.
- Settings → 开始页 displays the new introduction and clickable local task preview without deleting records.
- Tapping the preview opens src/auth/callback.ts in the example change viewer.
- Exit example returns to the start page when no real task exists.
- Blank machine details produce an inline validation message; no modal opens.
- Entering a temporary hostname, choosing 稍后继续 and reopening restores the text. Test text was cleared afterward.
- Initial setup from the empty project drawer returns to that same drawer using Back.
- Empty untouched setup is discarded when leaving, so the fresh start screen stays clean.
- Final device state: new start page, no test connections or tasks added.

The final screenshot is at:
/Users/hanbing/.codex/visualizations/2026/09/05/01a071ff-8d50-7ca0-a978-7e8a09d677a9/native-device-check/onboarding-final.jpeg

## Verification limits

The directory and task completion behavior was verified through the actual model/persistence tests and ArkTS build. Native QA did not create a real host or task, and did not verify the folded narrow-screen layout or light theme on this run. There is no real SSH, PTY, remote file browsing or pi execution in this version.
