# AgentGo

## Development

- Keep changes focused. Reuse existing modules and shared components; do not redesign unrelated screens or restore rejected designs.
- This project is pre-release. Implement current formats directly; add legacy compatibility or migration code only when explicitly requested.
- Write all application-authored model prompts, system instructions, tool descriptions, and parameter guidance in English. Keep user-facing UI localized and preserve user-provided content and the user's requested response language.
- Use [README.md](README.md) for setup and build commands, and [packages/remote/protocol.md](packages/remote/protocol.md) for the remote protocol.
- Put app-authored UI text in native locale resources (`base`/`en_US` English, `zh_CN` Chinese); use stable semantic resource names and whole-sentence positional placeholders. Resolve strings at display time, use `appLanguageRevision` for cached presentation, and keep business state/identities independent of translated text. Preserve user content and terminal output. Run `node scripts/check-localization.mjs` after copy changes.

## UI and adaptive layout

- Avoid unnecessary secondary labels and descriptions. Let the layout do the explaining.
- Follow [HarmonyOS design guidance](https://developer.huawei.com/consumer/cn/design/) and native navigation, keyboard, safe-area, and accessibility behavior.
- Reuse [ComponentMetrics](entry/src/main/ets/shared/model/ComponentMetrics.ets), semantic color resources, and existing icon/brand components. Retain third-party icon attribution and licenses.
- Keep titles, states, and actions clear without duplicate information. Use visible field labels and inline errors; preserve drafts on failure. Icon buttons need accessible names and at least 44 × 44 vp touch targets.
- Adapt to available window width: navigation/list beside content on wide screens; sequential pages on narrow screens.
- Folding or resizing must preserve the current page, selection, drafts, scroll position, and SSH sessions. Never enter fullscreen implicitly.

## Verification and documentation

- Run checks relevant to the change. For UI changes, verify on a real HarmonyOS device: narrow/wide layouts and folding while a detail or edit page is open. Check themes, large text, long names, and keyboard focus as applicable. Browser previews do not replace device verification; report anything not verified.
- Keep build/test logs in temporary or ignored directories and summarize results in the response. Do not create design reports, per-iteration verification documents, or files under `docs/` unless requested.
- Maintain AGENTS.md, README, protocol documentation, licenses, and third-party notices. Documentation cleanup must not remove application code or tests.
