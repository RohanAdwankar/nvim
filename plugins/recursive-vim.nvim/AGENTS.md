# Editor Invariants

- A cell contains text or a sheet. A sheet name is metadata, never child content.
- Entering text exposes a virtual one-cell sheet; opening, navigating and closing alone must not change the document.
- Editing the origin of a virtual sheet edits the original text. Writing another position promotes it to a sheet while retaining the origin text.
- Navigation beyond populated bounds is temporary. Persist populated positions only, including meaningful gaps between them.
- In the parent view, editing a sheet cell renames it. Opening it preserves its children.
- Escape leaves insert mode first, then the focused view. Returning restores the parent selection and viewport.
- Show sheet names in a distinct color and nesting names with cell coordinates in the status line.
- Test observable editing, nesting, navigation, undo and persistence behavior through the actual editor runtime.
- Preserve Vim editing semantics in tests and implementation: i inserts into existing content, a appends, and s replaces. Renaming uses those same operations.
- Window styling must be scoped to visible sheet buffers and restored when leaving. Rendered byte offsets and terminal display columns must be tracked separately for Unicode cells.
- Persistence tests must track the on-disk baseline deliberately; fixture cleanup belongs after all scenarios that reuse a file.
- Rendered validation must use a terminal harness that supports or explicitly disables terminal capability queries, so harness limitations are not mistaken for editor errors.
- Validate buffer lifetime and modified guards at both document and transient-view levels. Closing a transient view may commit its draft; closing the final window must protect unsaved work.
- Keep validation harnesses outside product commands. Never save executable document content or evaluate files as code.
- Save dependency installation and build logs privately; expose bounded failure details and concise check results.
- Check third-party configuration ownership before reusing tables: loaders may mutate section definitions. Derive independently loaded sections from one definition using a deep copy, and validate with the real dependency.
- Headless and terminal harnesses must explicitly initialize plugins when using a clean startup, verify readiness before sending input, and exit disposable modified buffers explicitly after assertions.
- Atomic replacement must restore existing permissions explicitly after creation; creation modes alone are filtered by the process umask. Exercise permission preservation under a restrictive umask.
