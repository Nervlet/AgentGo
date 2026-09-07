# System back closes the workspace — 2026-09-07

- Signed HAP build succeeded and was installed by replacement on the connected HarmonyOS foldable (2584 × 1828).
- In wide side-by-side layout, a right-edge inward swipe closed the tools while preserving the chat.
- Reopening the workspace restored the same terminal session ID.
- With both task drawer and tools visible, the first left-edge inward swipe closed only the task drawer; the second closed the tools.
- With the task header hidden, system Back still closed the tools and kept the header hidden.
- Restored the header after verification. Final state is the same selected task with tools closed; no task text, connection configuration or terminal content was edited.
- The change uses onBackPress and adds no content swipe handler. Splitter dragging and horizontal code/terminal scrolling are unchanged.
- Existing two Preferences exception warnings remain. No new tests were added for the small UI handler change; validation was by native build and device interaction.
