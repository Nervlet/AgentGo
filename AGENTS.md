# AgentGo

## Development

- Keep changes focused. Reuse existing modules and shared components; do not redesign unrelated screens or restore rejected designs.
- This project is pre-release. Implement current formats directly; add legacy compatibility or migration code only when explicitly requested.
- Runtime releases use numeric X.Y.Z independently of App releases and are immutable per platform. For remote source, dependencies or bundled-plugin changes, bump the remote package/lock, daemon VERSION and runtime builder VERSION together. UI-only changes reuse Runtime archives; never publish changed bytes under the same Runtime version.
- Write all application-authored model prompts, system instructions, tool descriptions, and parameter guidance in English. Keep user-facing UI localized and preserve user-provided content and the user's requested response language.
- Use [README.md](README.md) for installation and quick start, [docs/development.md](docs/development.md) for build and release commands, and [packages/remote/protocol.md](packages/remote/protocol.md) for the remote protocol.
- For local Dev device iterations, default to `node scripts/deploy-dev.mjs --target <explicit HDC target>`; it uses hot reload for compatible UI edits and falls back to a full baseline. Use `--full` for cold-start/install verification and `--stop` when ending the device work. Keep CI and stable release packaging on the full build pipeline.
- Put app-authored UI text in native locale resources (`base`/`en_US` English, `zh_CN` Chinese); use stable semantic resource names and whole-sentence positional placeholders. Resolve strings at display time, use `appLanguageRevision` for cached presentation, and keep business state/identities independent of translated text. Preserve user content and terminal output. Run `node scripts/check-localization.mjs` after copy changes.

## UI and adaptive layout

- Avoid unnecessary secondary labels and descriptions. Let the layout do the explaining.
- Follow [HarmonyOS design guidance](https://developer.huawei.com/consumer/cn/design/) and native navigation, keyboard, safe-area, and accessibility behavior.
- Reuse [ComponentMetrics](entry/src/main/ets/shared/model/ComponentMetrics.ets), semantic color resources, and existing icon/brand components. Retain third-party icon attribution and licenses.
- Keep titles, states, and actions clear without duplicate information. Use visible field labels and inline errors; preserve drafts on failure. Icon buttons need accessible names and at least 44 × 44 vp touch targets.
- Use the shared building blocks: `FormAction` for labeled buttons (primary, default, quiet, destructive), `IconButton` for icon-only actions, `PageHeader` for page headers (level 2 roots, level 3 editors/details), `StatusChip` for states, and `FormFeedback` for inline messages. Size text containers with minimum heights, not fixed heights.
- Feedback: toasts only confirm a finished action; errors tied to a field or action stay inline until resolved; persistent page state is a banner; dialogs are reserved for irreversible destructive actions; reversible actions apply immediately.
- Window-level layout decisions use the breakpoints in `shared/model/WindowLayout.ets`; components adapt to their own measured width. Run `node scripts/check-design-tokens.mjs` after UI changes; raw type sizes, radii and colors may only decrease (`--update` records a lower baseline). `node scripts/check-line-length.mjs` applies the same ratchet to ArkTS lines over 160 characters; declare one variable per statement (`code-linter.json5`).
- Adapt to available window width: navigation/list beside content on wide screens; sequential pages on narrow screens.
- Folding or resizing must preserve the current page, selection, drafts, scroll position, and SSH sessions. Never enter fullscreen implicitly.

## Verification and documentation

- Run checks relevant to the change. For UI changes, verify on a real HarmonyOS device: narrow/wide layouts and folding while a detail or edit page is open. Check themes, large text, long names, and keyboard focus as applicable. Browser previews do not replace device verification; report anything not verified.
- Keep build/test logs in temporary or ignored directories and summarize results in the response. Do not create design reports, per-iteration verification documents, or files under `docs/` unless requested.
- Keep `main` as the shared source for Dev and stable. AppGallery restrictions belong in the formal-build policy, not in a long-lived branch. Pushes to `main` do not publish to AppGallery. Use a short-lived `release/x.y.z` branch only when a review candidate needs to stay frozen or receive fixes while `main` moves; bring fixes back to `main`.
- Record user-visible changes in Chinese under「未发布」in [CHANGELOG.md](CHANGELOG.md). Prepare a release candidate by updating `AppScope/app.json5` and its `[x.y.z] - date` changelog section. Record the exact source commit and SHA-256 of the signed `.app` submitted to AppGallery. Tag the commit that was actually released with immutable `vx.y.z` (CI requires the changelog section). Never move a published tag. See [development.md](docs/development.md#发布).
- Cut stable releases in batches (every 2–4 weeks, or when 「未发布」 has enough user-visible changes). For a crash, data loss, widespread connection failure, or security fix that cannot wait, patch from the released tag, include only that fix, and bring it back to `main`. Batch remote runtime changes: each one makes every host upload the runtime again.
- Maintain AGENTS.md, README, protocol documentation, licenses, and third-party notices. Documentation cleanup must not remove application code or tests.
