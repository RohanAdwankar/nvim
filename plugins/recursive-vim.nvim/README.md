# Recursive Vim

A recursive grid editor inside Neovim. Cells hold text or a named sheet. Enter on a text cell opens a real editable Neovim buffer in normal mode. Editing only its origin changes the original text; writing another position promotes it to a sheet. Sheet names use a distinct text color, and the status line shows the coordinate and name ancestry.

## Getting Started

This configuration loads the bundled plugin automatically. `:sheet` opens a new document; `:sheet filename.sheet` opens a saved document. Opening a `.sheet` file normally, including from NvimTree, at startup, or with `:edit`, opens the sheet view automatically. Use `:w filename.sheet` to save, then `:w`, `:wq`, or `Ctrl-s` as usual. `?` opens help.

## Editor Controls

| Keys | Action |
| --- | --- |
| Arrows | Move between cells, including from focused text; counts supported in normal mode |
| `hjkl` | Native text motions in focused text; cell navigation in the grid |
| `i`, `a` | Edit or append text; rename a sheet from its parent |
| `Esc`, `jj` | Return to normal mode in focused text; finish an inline edit |
| `Ctrl-q` | Cancel editing, including a pending insertion |
| `Enter` in the grid | Open text in normal mode or open a nested sheet |
| `s` in normal mode | Focus selected text from a containing sheet; inside the focused cell, toggle text and sheet navigation |
| `S` in normal mode | Move up one nesting level from text or sheet navigation; no effect at the root |
| `Esc` in the grid | Return to the containing sheet |
| `o`, `O` | Open a text line below or above inside a text cell, then edit |
| `]r`, `]c` | Insert a sheet row below or column right, then edit |
| `[r`, `[c` | Insert a row or column before the selection |
| `dd` | Delete sheet rows, or text lines in focused text; counts supported |
| `dr`, `dc` | Delete a sheet row or column |
| `x` in the grid | Cut a cell, including nested data, for pasting with `p` |
| `Delete` in the grid | Clear a cell without replacing the cell clipboard |
| `yy`, `p` in the grid | Copy and paste a cell, including its nested sheet |
| `u`, `Ctrl-r` | Native history in focused text; document history in the grid |
| `gg`, `G`, `0`, `$` in the grid | First/last populated row or column |
| `Ctrl-d`, `Ctrl-u` | Native text scrolling when focused; sheet paging in the grid |

To extend the sheet, move to an empty cell with the arrows and press `i`. In focused text, `hjkl`, word motions, operators, visual selection and undo remain native; arrow movement navigates the virtual child positions and only writing another position creates a nested sheet. `s` and `S` are ordinary text while inserting. Opening selected text with `s` or Enter establishes the same cell focus level. The main sheet is depth 0; its focused cell and that cell’s grid are depth 1. Repeated `s` toggles retain that level and the same native buffer, cursor and undo history. Enter still opens a selected cell or nested sheet; normal-mode `S` moves up one level from either view, and grid Escape also moves up a level. Saving focused text keeps the same editable buffer and native undo history. Use structural insertion only when existing cells need to shift. On a sheet cell, `o`/`O` show an opening hint; `Enter` opens its children and `i` renames it. Custom row/column mappings remain authoritative, including an explicit `o`/`O` configuration for the previous structural behavior.

Blank navigation exposes rows and columns only as far as the cursor reaches and does not allocate saved cells. Empty edges disappear when the cursor leaves them. Inserting a row or column and entering its text is one undo operation. Names are metadata: renaming a sheet preserves its children. Clearing a sheet cell removes its children and is undoable. Empty sheets retain their sheet identity until replaced or undone.

## Saved Documents

Use `.sheet` for readable Markdown documents. An unnamed root with no cells saves as an empty file; named roots and empty nested sheets retain their metadata and table sections. Existing `.rsheet` JSON documents remain supported. Both formats share atomic saves and conflict protection. `:w filename.sheet` also works while a cell is being edited. An unnamed save without a destination retains the draft and gives a filename hint. Saving writes and syncs a temporary file before replacing the destination. External changes block ordinary saves; `:w!` explicitly overwrites them. Failed saves retain the document. New files are private to the current account. Neither format contains executable content.

## Readable Sheet Files

The Markdown file is the saved data. Each sheet has a table with explicit row and column coordinates; only populated coordinates are written. Nested cells link to another table section in the same file. Each section owns its name in one `Name:` field, so changing a table value or section name in another editor changes the next loaded sheet. There is no sidecar or embedded JSON copy.

```markdown
# Sheet Document

<!-- recursive-vim:sheet v1 -->

## Sheet Root

Name:

| Row | A | B |
| --- | --- | --- |
| 1 | A readable note | [Sheet B1](#sheet-b1) |

## Sheet B1

Name: Project notes

| Row | A |
| --- | --- |
| 1 | First line<br>Second line |
```

An ordinary Markdown viewer displays both tables and the link between them. Literal pipes and HTML characters use character entities; Markdown punctuation is escaped, and line breaks use `<br>`. Leading/trailing spaces and control characters use numeric entities for lossless round trips. Preserve coordinate headers, section headings, the format marker and linked section identities when editing the source. Invalid or disconnected structures are rejected rather than silently dropping data.

The [example document](examples/notes.sheet) contains nested tables and multiline text. Malformed files remain visible as editable source. Automatic opening preserves unsaved source changes; saving repaired source or reloading a repaired file retries the sheet view. Native reload reads the file again, including changes made by another editor.

## Plugin Settings

Requires Neovim 0.11 or later. The plugin has no runtime dependencies. Its insert buffers use actual Neovim text editing. Settings can override the default column width and insertion bindings:

```lua
require('recursive_vim').setup({
  column_width = 22,
  mappings = { row = ']r', column = ']c' },
})
```

`RecursiveVimSheet`, `RecursiveVimSelected`, and `RecursiveVimHeader` follow the colorscheme. Status bar integrations can use the current buffer's `recursive_vim_status.text` and `recursive_vim_status.position` values; this configuration includes a lualine extension for the two editor filetypes.

## Development Checks

Run the behavior checks from the configuration root with `nvim --headless -u NONE -l plugins/recursive-vim.nvim/tests/run.lua`. They drive actual Neovim keys through text editing, nesting, insertion, undo, saving, reopening, Unicode, narrow layouts and window restoration.

The optional terminal capture harness uses `uv run plugins/recursive-vim.nvim/tests/capture.py /path/to/nvim /path/to/private-output`. It captures real terminal output for visual inspection. These tools are separate from the editor's commands.

`tests/model.lua`, `tests/storage.lua` and `tests/markdown.lua` check model, atomic storage and readable-format invariants. `tests/files.lua` checks native opening, startup, reload, malformed-source preservation and no-plugin readability. `tests/integration.lua` runs with this full configuration loaded and verifies lualine breadcrumbs, sheet colors and existing commands. `uv run plugins/recursive-vim.nvim/tests/demo.py /path/to/nvim /path/to/demo.mp4 /path/to/private-evidence` records an actual terminal session with visible keystrokes, captures read-only state checkpoints and verifies the saved document before completing. Inspect its screenshots, `keys.json` and `acceptance.json` against the accepted interactions before reporting acceptance.
