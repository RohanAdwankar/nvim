# Recursive Vim

A recursive grid editor inside Neovim. Cells hold text or a named sheet. Enter on a text cell opens a real editable Neovim buffer in normal mode. Editing only its origin changes the original text; writing another position promotes it to a sheet. Sheet names use a distinct text color, and the status line shows the coordinate and name ancestry.

## Getting Started

This configuration loads the bundled plugin automatically. `:sheet` opens a new document; `:sheet filename.sheet` opens a saved document. Opening a `.sheet` file normally, including from NvimTree, at startup, or with `:edit`, opens the sheet view automatically. Use `:w filename.sheet` to save, then `:w`, `:wq`, or `Ctrl-s` as usual. `?` opens help.

## Editor Controls

| Keys | Action |
| --- | --- |
| Arrows | Move between cells, including from focused text; counts supported in normal mode |
| `hjkl` | Native text motions in focused text; cell navigation in the grid |
| `w`, `b`, `e` in the grid | Next/previous populated cell; counts supported |
| `/`, `n`, `N` in the grid | Search cell contents, then find next/previous matches, including offscreen cells |
| `i`, `a` | Edit or append text; rename a sheet from its parent |
| `I`, `A`, `R` in the grid | Insert at the start, append at the end, or use native replace mode inside the cell |
| `r{character}` in the grid | Replace cell text or a sheet name with one character; a count covers cells to the right |
| `v`, `Ctrl-v`, `V`, `gv` in the grid | Select a rectangle, select rows or reselect; motions/counts extend the range, `o` swaps corners, Escape/Ctrl-c cancels |
| `y`, `d`, `x`, `c`, `r`, `p`, `P` on a range | Yank, delete, cut, change, replace or paste cells; `P` preserves the source register |
| `cc`, `C`, `D`, `Y` in the grid | Change a cell; change, delete or yank through the row's last populated column |
| `d`, `y`, `c`, `gu`, `gU`, `g~` with motions | Operate on cells; vertical/whole-sheet motions cover rows, horizontal motions use cell boundaries |
| `~`, `guu`, `gUU`; visual `u`, `U`, `~` | Toggle, lower or upper case in cell text and sheet names |
| `.` in the grid | Repeat the last cell change, append, replacement, structural insertion/deletion or paste; counts supported |
| `=` in the grid | Start entering a formula in the current text cell |
| `Esc`, `jj` | Return to normal mode in focused text; finish an inline edit |
| `Ctrl-q` | Cancel editing, including a pending insertion |
| `Enter` in the grid | Open text in normal mode or open a nested sheet |
| `s` in normal mode | Focus selected text from a containing sheet; inside the focused cell, toggle text and sheet navigation |
| `S` in normal mode | Move up one nesting level from text or sheet navigation; no effect at the root |
| `Esc` in the grid | Cancel cell selection first; otherwise return to the containing sheet |
| Standalone `:q`, `:quit` | Leave the current recursive cell, retaining edits in the document |
| `:qa`, `:qall` | Quit Neovim, with native unsaved-change protection |
| `o`, `O` | Open a text line below or above inside a text cell, then edit |
| `]r`, `]c` | Insert a sheet row below or column right, then edit |
| `[r`, `[c` | Insert a row or column before the selection |
| `dd` | Delete sheet rows, or text lines in focused text; counts supported |
| `dr`, `dc` | Delete a sheet row or column |
| `x` in the grid | Cut a cell, including nested data, for pasting with `p` |
| `Delete` in the grid | Clear a cell without replacing the cell clipboard |
| `yy`, `p`, `P` in the grid | Copy cells, including nested sheets; paste a cell block at the selected position. Row/column registers insert after/before the selected row/column |
| `u`, `Ctrl-r` | Native history in focused text; document history in the grid |
| `gg`, `G`, `0`, `$` in the grid | First/last populated row or column |
| `Ctrl-d`, `Ctrl-u` | Native text scrolling when focused; sheet paging in the grid |

At the main sheet, `:q` keeps Neovim's usual window-exit and unsaved-change checks. Inside a cell, `:q!` also returns to its parent without discarding the document's edits. Inline edits return to their containing grid. `:qa!`, compound Ex command lines and explicitly addressed window quits keep their native behavior.

Sheet selection is a range of cells, not characters in the rendered table. Copy/cut snapshots preserve nested sheet data and blank positions. Named registers (`"a`), append registers (`"A`), yank register `"0`, deletion register `"1` and the black-hole register work with cell operations. Native text-register contents can paste as tab-separated rows; rich cell metadata stays attached until that register's native contents change. Very sparse ranges export as the existing boxed document format instead of expanding billions of empty fields. Row/column deletes retain structural clipboard data, so `ddP` or `dcP` restores the removed structure. Character blocks retain the established paste-at-selection behavior. Formula source is copied as text without rewriting its references.

Word operators cross rows in reading order, affecting only their linear path; linear yanks paste as a cell strip. Visual selections stay rectangular. Repeat retains the original edit intent, selected footprint and paste placement. Native yanks replace rich register metadata even when the new text happens to match the previous text. Plain single-field native text retains literal quotes; malformed quoted tabular data is rejected before changing destination cells.

Inside focused text, visual modes, operators, registers, motions, search and dot repetition remain Neovim's native operations. Sheet mode intentionally uses cell/row units; text objects, substitutions and other character-oriented Ex commands belong in focused text. Existing `s`/`S`, `o`/`O`, structural insertion bindings and `?` help keep their documented behavior.

To extend the sheet, move to an empty cell with the arrows and press `i`. In focused text, `hjkl`, word motions, operators, visual selection and undo remain native; arrow movement navigates the virtual child positions and only writing another position creates a nested sheet. `s` and `S` are ordinary text while inserting. Opening selected text with `s` or Enter establishes the same cell focus level. The main sheet is depth 0; its focused cell and that cell’s grid are depth 1. Repeated `s` toggles retain that level and the same native buffer, cursor and undo history. Enter still opens a selected cell or nested sheet; normal-mode `S` moves up one level from either view, and grid Escape also moves up a level. Saving focused text keeps the same editable buffer and native undo history. Use structural insertion only when existing cells need to shift. On a sheet cell, `o`/`O` show an opening hint; `Enter` opens its children and `i` renames it. Custom row/column mappings remain authoritative, including an explicit `o`/`O` configuration for the previous structural behavior.

Blank navigation exposes rows and columns only as far as the cursor reaches and does not allocate saved cells. Empty edges disappear when the cursor leaves them. Inserting a row or column and entering its text is one undo operation. Names are metadata: renaming a sheet preserves its children. Clearing a sheet cell removes its children and is undoable. Empty sheets retain their sheet identity until replaced or undone.

Grid previews show only the first line of a multiline cell, clipped to the column width. Open the cell to edit its complete text; saving and copying retain every line.

## Cell Formulas

Text starting with `=` calculates in the grid: `=A2+A3`, `=(B1-2)*4` or `=SUM(A1:A5)`. References use the containing sheet, including when a formula cell is shown as a virtual grid. Focused editing and saved files retain the expression; the status line also shows the selected formula. Dependency edits and undo/redo recalculate the display.

Supported expressions include decimal/scientific numbers, `+ - * / ^`, unary signs, parentheses, percentages and `SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT` with local cell references and rectangular ranges. Blank references are zero; nonnumeric arithmetic, division by zero, invalid references and cycles display errors. A leading apostrophe, as in `'=A2+A3`, displays literal formula text. Formula text is never executed as Lua or editor commands. This is an arithmetic formula language, not full Excel compatibility; expressions and dependency nesting have bounded sizes.

## Saved Documents

Use `.sheet` for plain-text Unicode tables that line up when printed with `cat`. An unnamed root with no cells saves as an empty file; names and empty nested sheets retain their identity. Existing Markdown `.sheet` documents still open; their next save uses boxed tables. Existing `.rsheet` JSON documents remain supported. All formats share atomic saves, conflict checks, permission preservation and explicit overwrite with `:w!`. Saving from an active cell also supports `:w filename.sheet`; an unnamed save without a destination retains the draft and gives a filename hint.

## Table Layout

A simple unnamed sheet contains only its table:

```text
┌─────┬──────┬─────────┬────────┐
│ Row │ A    │ B       │ C      │
├─────┼──────┼─────────┼────────┤
│ 1   │ Cost │ Revenue │ Profit │
└─────┴──────┴─────────┴────────┘
```

The visible table is authoritative data, with explicit row and column coordinates and meaningful gaps preserved. A nested cell contains `[Sheet B1]`, referring to a following section headed `Sheet B1: Section name`. A meaningful root name uses `Sheet Root: Root name`; an unnamed root needs no heading. Each name is stored once. Nested section identities follow coordinate paths such as `B1-A2`. The [example document](examples/notes.sheet) contains nested tables and multiline text.

Text uses `\n`, `\r` and `\t` for line breaks and tabs, `\\` for a literal backslash, and `\s` for boundary spaces. Other control bytes use `\xNN`; a literal vertical table border uses `\u2502`. Text beginning with `[` is escaped as `\[` to distinguish literal text from a nested-sheet reference. Unicode text and ordinary punctuation remain readable. No sidecar, embedded duplicate payload or executable content is saved.

Values can be edited in an ordinary editor without manually realigning the borders; the next save aligns the table again. Preserve coordinate headers, matching borders and nested section identities. Invalid or disconnected structures are rejected without dropping data, and malformed source remains visible and editable. Opening `.sheet` files through startup, native edit, splits and NvimTree still adopts the actual source buffer; modified source is preserved, and saving or reloading repaired source retries activation. Existing Markdown headers select their reader explicitly; a malformed file never falls back to a different parser.

## Plugin Settings

Requires Neovim 0.11 or later. The plugin has no runtime dependencies. Its insert buffers use actual Neovim text editing. Settings can override the default column width and insertion bindings:

```lua
require('recursive_vim').setup({
  column_width = 22,
  mappings = { row = ']r', column = ']c' },
})
```

`RecursiveVimSheet`, `RecursiveVimSelected`, and `RecursiveVimHeader` follow the colorscheme. Set `statusline = false` to let a status bar integration display the current buffer's `recursive_vim_status.text` and `recursive_vim_status.position` values. This configuration uses lualine for both editor filetypes.

## Development Checks

Run the behavior checks from the configuration root with `nvim --headless -u NONE -l plugins/recursive-vim.nvim/tests/run.lua`. They drive actual Neovim keys through text editing, nesting, insertion, undo, saving, reopening, Unicode, narrow layouts and window restoration.

The optional terminal capture harness uses `uv run plugins/recursive-vim.nvim/tests/capture.py /path/to/nvim /path/to/private-output`. It captures real terminal output for visual inspection. These tools are separate from the editor's commands.

`tests/model.lua`, `tests/storage.lua` and `tests/markdown.lua` check model, atomic storage and readable-format invariants. `tests/files.lua` checks native opening, startup, reload, malformed-source preservation and no-plugin readability. `tests/integration.lua` runs with this full configuration loaded and verifies lualine breadcrumbs, sheet colors and existing commands. `uv run plugins/recursive-vim.nvim/tests/demo.py /path/to/nvim /path/to/demo.mp4 /path/to/private-evidence` records an actual terminal session with visible keystrokes, captures read-only state checkpoints and verifies the saved document before completing. Inspect its screenshots, `keys.json` and `acceptance.json` against the accepted interactions before reporting acceptance.
