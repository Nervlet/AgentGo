# SSH terminal typography — real device verification

Date: 2026-09-07. Huawei foldable, unfolded; HarmonyOS ArkWeb, devicePixelRatio 2.75.

## Reproduced

- Opened the real mac-mini SSH terminal on the phone. English characters appeared separated by large gaps.
- At 14 CSS px, HarmonyOS Sans SC measured W=13.52394, i=3.37399, m=11.95595 and 0=7.97997 px. xterm stretched narrower glyphs to its roughly 13.51 px cell.
- The phone provides Noto Sans Mono; W/i/m/0 all measured 8.39996 px. No downloadable font is needed.

## Change

- Prefer Noto Sans Mono with a generic monospace fallback, preserving font size and line height.
- Enable the pinned official Unicode 11 addon before opening the terminal. The shell prompt globe now occupies two cells instead of overlapping the following hostname.
- Include the addon MIT license in the HAP.

## Verified after installation

- Web bundle and signed HarmonyOS HAP builds passed; installed on the connected phone.
- Real SSH key authentication succeeded.
- Actual row font: "Noto Sans Mono", monospace; ASCII cell width approximately 8.392 CSS px.
- Globe width approximately 16.795 CSS px (two cells).
- Remote printf output rendered ASCII, Chinese and emoji. |12345678| and |中文对齐| aligned to within 0.06 CSS px.
- Sending echo cursorX followed by Backspace and Enter produced cursor.
- A 149-character remote output line wrapped into 108 and 41 characters, with no loss or duplication.
- git diff --check passed.

Device screenshots are local QA artifacts under the thread visualization directory: terminal-spacing-before.jpeg and terminal-spacing-final.jpeg.

The change does not provide arbitrary Nerd Font glyphs or complete support for newer multi-code-point emoji sequences.
