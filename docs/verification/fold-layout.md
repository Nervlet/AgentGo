# Foldable workspace layout — 2026-09-07

## Cause and change

The SSH-first change unconditionally set toolsMaximized at restore, setup completion, session creation and session selection. Compact layout already displayed tools as a single pane, but the forced maximum persisted at wide widths. The captured expanded device showed the tool pane spanning the full 2584px content width.

The wide-screen maximum is now an explicit user preference. Opening or restoring a session only opens tools; it does not change that preference. WorkbenchLayout derives chat / split / tools from viewport width and the preference. A compact width temporarily renders one pane without mutating the wide-screen preference or divider ratio. Zero/invalid transitional sizes are ignored.

At expanded widths, the tool menu offers Maximize / Restore split. The full-width header action restores both panes; the same restore action remains in the tool menu when the header is hidden. Closing tools remains a separate operation.

## Verified

- Five focused layout tests cover split → compact → split, opening tools while folded, explicit maximization, closed tools staying closed, and the 600vp breakpoint.
- ARM64 signed HAP build and replacement install passed.
- Expanded device after startup: chat [0,228][1327,1751], divider [1327,228][1360,1751], tools [1360,228][2584,1751].
- Tapping Maximize tools: only tools [0,228][2584,1751].
- Tapping Restore split: both original pane bounds restored.

The user physically folded and unfolded the phone, then the foreground app was inspected again. Both panes and the original divider bounds were restored exactly: chat [0,228][1327,1751], divider [1327,228][1360,1751], tools [1360,228][2584,1751]. The original terminal tab remained selected. The compact intermediate screen was not captured. All 79 logic tests passed.
