# Recursive Vim

A recursive grid editor inside Neovim. Cells hold text or a named sheet. Opening a text cell gives it a full-screen view. Editing only its origin changes the original text; writing another position promotes it to a sheet. Sheet names use a distinct text color, and the status line shows the coordinate and name ancestry.

## Getting Started

This configuration loads the bundled plugin automatically. `:sheet` opens a new document; `:sheet filename.rsheet` opens a saved document. Use `:w filename.rsheet` to save, then `:w`, `:wq`, or `Ctrl-s` as usual. `?` opens help.

## Editor Controls

| Keys | Action |
| --- | --- |
| `hjkl`, arrows | Move between cells, with counts |
| `i`, `a`, `s` | Insert, append, or replace text or a sheet name |
| `Esc`, `jj` | Finish editing |
| `Ctrl-q` | Cancel editing, including a pending insertion |
| `Enter` | Focus a cell or open its sheet |
| `Esc` in normal mode | Return to the parent |
| `o`, `O` | Insert a row below or column right, then edit |
| `[r`, `[c` | Insert a row or column before the selection |
| `dd` | Delete sheet rows, or text lines in focused text; counts supported |
| `dr`, `dc` | Delete a sheet row or column |
| `x`, `Delete` | Clear a cell |
| `yy`, `p` | Copy and paste a cell, including its nested sheet |
| `u`, `Ctrl-r` | Undo and redo |
| `gg`, `G`, `0`, `$` | First/last populated row or column |
| `Ctrl-d`, `Ctrl-u` | Move half a page |

Blank navigation exposes rows and columns only as far as the cursor reaches and does not allocate saved cells. Empty edges disappear when the cursor leaves them. Inserting a row or column and entering its text is one undo operation. Names are metadata: renaming a sheet preserves its children. Clearing a sheet cell removes its children and is undoable. Empty sheets retain their sheet identity until replaced or undone.

## Saved Documents

Documents use versioned JSON in `.rsheet` files. `:w filename.rsheet` also works while a cell is being edited. An unnamed save without a destination retains the draft and gives a filename hint. Saving writes and syncs a temporary file before replacing the destination. External changes block ordinary saves; `:w!` explicitly overwrites them. Failed saves retain the document. New files are private to the current account. The format stores populated positions, text and nested sheet names; it contains no executable content.

## Plugin Settings

Requires Neovim 0.11 or later. The plugin has no runtime dependencies. Its insert buffers use actual Neovim text editing. Settings can override the default column width and insertion bindings:

```lua
require('recursive_vim').setup({
  column_width = 22,
  mappings = { row = 'o', column = 'O' },
})
```

`RecursiveVimSheet`, `RecursiveVimSelected`, and `RecursiveVimHeader` follow the colorscheme. Status bar integrations can use the current buffer's `recursive_vim_status.text` and `recursive_vim_status.position` values; this configuration includes a lualine extension for the two editor filetypes.

## Development Checks

Run the behavior checks from the configuration root with `nvim --headless -u NONE -l plugins/recursive-vim.nvim/tests/run.lua`. They drive actual Neovim keys through text editing, nesting, insertion, undo, saving, reopening, Unicode, narrow layouts and window restoration.

The optional terminal capture harness uses `uv run plugins/recursive-vim.nvim/tests/capture.py /path/to/nvim /path/to/private-output`. It captures real terminal output for visual inspection. These tools are separate from the editor's commands.

`tests/model.lua` and `tests/storage.lua` check the model and file invariants independently. `tests/integration.lua` runs with this full configuration loaded and verifies lualine breadcrumbs, sheet colors and existing commands. `uv run plugins/recursive-vim.nvim/tests/demo.py /path/to/nvim /path/to/demo.mp4 /path/to/private-evidence` records an actual terminal session with visible keystrokes, captures read-only state checkpoints and verifies the saved document before completing. Inspect its screenshots, `keys.json` and `acceptance.json` against the accepted interactions before reporting acceptance.
