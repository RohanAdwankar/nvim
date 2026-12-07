local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.runtimepath:prepend(project)
local editor = require('recursive_vim')
local model, storage = require('recursive_vim.model'), require('recursive_vim.storage')
editor.setup()
local checks = 0
local function equal(actual, expected, message)
  checks = checks + 1
  assert(vim.deep_equal(actual, expected), message .. '\nactual: ' .. vim.inspect(actual) .. '\nexpected: ' .. vim.inspect(expected))
end
local function keys(value)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(value, true, false, true), 'xt', false)
end
local function parent_sheet()
  if vim.bo.filetype == 'recursive-vim-text' then keys('s') end
  keys('<Esc>')
end
local function cell(s, row, col) return model.cell(s.root, row or 1, col or 1) end
local function text(value) return model.text(value) end
local function draft() return text(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')) end
local function new() return editor.open() end

local function run()
  keys(':sheet<CR>')
  equal(vim.bo.filetype, 'recursive-vim', 'The lowercase sheet command opens the editor')
  equal(vim.api.nvim_get_commands({}).RecursiveVim, nil, 'The replaced command is no longer registered')
  local command_file = vim.fn.tempname() .. ' notes.rsheet'
  keys(':sheet ' .. vim.fn.fnameescape(command_file) .. '<CR>')
  equal(vim.api.nvim_buf_get_name(0), command_file, 'The lowercase command accepts a filename with spaces')
  keys(':let g:sheet_command_probe = "sheet"<CR>')
  equal(vim.g.sheet_command_probe, 'sheet', 'The command expansion leaves ordinary command arguments unchanged')
  for _, dimensions in ipairs({ { 120, 40 }, { 60, 18 }, { 25, 10 } }) do
    vim.o.columns, vim.o.lines = dimensions[1], dimensions[2]
    for _, steps in ipairs({ 1, 2, 3 }) do
      local view = new()
      local function headers()
        return vim.split(vim.trim(vim.api.nvim_buf_get_lines(view.buf, 0, 1, false)[1]), '%s+')
      end
      equal(headers(), { 'A' }, 'An empty sheet exposes only its current column')
      equal(vim.api.nvim_buf_line_count(view.buf), 2, 'An empty sheet exposes only its current row')
      keys(steps .. 'l')
      local columns = headers()
      equal(columns[#columns], model.column(steps + 1), 'Horizontal navigation exposes no columns beyond the cursor')
      keys('0' .. steps .. 'j')
      equal(headers(), { 'A' }, 'Leaving empty columns removes their temporary headers')
      equal(vim.api.nvim_buf_line_count(view.buf), steps + 2, 'Vertical navigation exposes no rows beyond the cursor')
      keys('gg')
      equal(vim.api.nvim_buf_line_count(view.buf), 2, 'Leaving empty rows removes their temporary labels')
      equal(view.root, model.sheet(), 'Visible expansion never allocates document cells')
    end
  end
  for _, columns in ipairs({ 79, 84, 100 }) do
    vim.o.columns, vim.o.lines = columns, 20
    local edge = new()
    local width = vim.api.nvim_win_get_width(edge.win)
    local target = math.floor((width - 3) / 22) + 1
    keys((target - 1) .. 'linote<Esc>0')
    local lines = vim.api.nvim_buf_get_lines(edge.buf, 0, -1, false)
    assert(lines[1]:find(model.column(target), 1, true), 'A partial edge column must be visible before navigation')
    assert(lines[2]:find('note', 1, true), 'Populated content must use remaining right-edge space')
    equal(edge.frames[1].left, 1, 'Available right-edge space avoids unnecessary horizontal scrolling')
    for _, line in ipairs(lines) do assert(vim.fn.strdisplaywidth(line) <= width, 'Rendered rows must fit the actual window') end
    keys((target - 1) .. 'li<C-q>')
    equal(cell(edge, 1, target), text('note'), 'Editing a partial column preserves its content')
  end
  vim.o.columns, vim.o.lines = 120, 40
  for _, count in ipairs({ 1, 2, 9 }) do
    local deletion = new()
    keys('iupper<Esc>lione<Esc>jisecond<Esc>hithird<Esc>jifourth<Esc>')
    local original = vim.deepcopy(deletion.root)
    vim.v.errmsg = ''
    keys(count .. 'dd')
    equal(vim.v.errmsg, '', 'Sheet row deletion never edits the nonmodifiable display buffer')
    equal(cell(deletion, 3, 1), nil, 'Deleting the trailing sheet row removes its cell')
    equal(cell(deletion, 1, 2), text('one'), 'Row deletion preserves other populated rows and columns')
    equal(deletion.frames[1].row, 2, 'Deleting the last row selects the previous populated row')
    keys('u')
    equal(deletion.root, original, 'A counted sheet deletion undoes in one step')
    keys('<C-r>')
    equal(cell(deletion, 3, 1), nil, 'Redo reapplies the sheet deletion')
  end
  local range = new()
  keys('ihead<Esc>jikeep<Esc>jidelete<Esc>')
  keys('dd')
  equal(range.frames[1].row, 2, 'The number of columns never changes row selection after deletion')
  range = new()
  for row = 1, 5 do
    for col = 1, 2 do
      range.root = model.set(range.root, { { row, col } }, text(row .. ':' .. col))
    end
  end
  range.root = model.set(range.root, { { 3, 2 }, { 1, 1 } }, text('nested'))
  keys('j')
  local original_range = vim.deepcopy(range.root)
  keys('2dd')
  equal(cell(range, 2, 1), text('4:1'), 'Counted deletion shifts the remaining rows together')
  equal(cell(range, 2, 2), text('4:2'), 'Counted deletion spans every column')
  equal(cell(range, 4, 1), nil, 'Counted deletion removes the requested range')
  keys('u')
  equal(range.root, original_range, 'Range deletion restores nested contents in one undo')
  keys('999999999dd')
  equal(model.extent(range.root), 1, 'A large count deletes sparse rows without iterating over the count')
  keys('u')
  equal(range.root, original_range, 'A large counted deletion remains one undo transaction')
  for _, count in ipairs({ 1, 2, 9 }) do
    local deletion = new()
    keys('ifirst<CR>middle<CR>last<Esc><CR>')
    local original = vim.deepcopy(deletion.root)
    vim.api.nvim_win_set_cursor(deletion.win, { 2, 0 })
    vim.v.errmsg = ''
    keys('"a' .. count .. 'dd')
    equal(vim.v.errmsg, '', 'Focused line deletion uses an editable native buffer')
    equal(draft(), text(count == 1 and 'first\nlast' or 'first'), 'Focused deletion removes native lines without creating a sheet')
    equal(vim.fn.getreg('a'), count == 1 and 'middle\n' or 'middle\nlast\n', 'Native line deletion preserves the requested register')
    equal(vim.fn.getregtype('a'), 'V', 'Native deletion preserves linewise register type')
    keys('u')
    equal(draft(), original.cells['1:1'], 'Focused line deletion participates in native undo')
    keys('<C-r>')
    equal(draft(), text(count == 1 and 'first\nlast' or 'first'), 'Redo preserves text-cell identity')
  end
  for _, word in ipairs({ 'orchard', '海辺', 'two words', 'percent % label', 'first line\nsecond line' }) do
    local direct = new()
    keys('i' .. word .. '<Esc>')
    equal(cell(direct), text(word), 'Inline editing stores text')
    local focused = new()
    keys('<CR>i' .. word .. '<Esc>')
    equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.split(word, '\n', { plain = true }), 'Focused text renders as a plain text pane')
    keys('ljhk')
    equal(draft(), text(word), 'Native motions preserve text without promoting it')
    parent_sheet(); keys('<CR><Right>i<C-q><Left>'); parent_sheet()
    equal(focused.root, direct.root, 'Focused origin editing equals inline editing')
    equal(#focused.frames, 1, 'Grid Escape returns to parent')
  end
  local native_lines = {}
  for row = 1, 60 do native_lines[row] = '    text line ' .. row end
  for _, deletion_keys in ipairs({ '2dd', 'd2d', '2d2d', '"ad2d' }) do
    local control = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(control)
    vim.bo.undolevels = -1
    vim.api.nvim_buf_set_lines(control, 0, -1, false, native_lines)
    vim.bo.undolevels = 1000
    local function view()
      local value = vim.fn.winsaveview()
      return { cursor = vim.api.nvim_win_get_cursor(0), top = value.topline, left = value.leftcol }
    end
    vim.fn.winrestview({ lnum = 23, col = 2, curswant = 2, topline = 15 })
    local native_history = {}
    for _, command in ipairs({ deletion_keys, 'u', '<C-r>' }) do
      keys(command)
      native_history[#native_history + 1] = view()
    end
    local focused_history = new()
    focused_history.root = model.set(focused_history.root, { { 1, 1 } }, text(table.concat(native_lines, '\n')))
    keys('<CR>')
    vim.fn.winrestview({ lnum = 23, col = 2, curswant = 2, topline = 15 })
    for index, command in ipairs({ deletion_keys, 'u', '<C-r>' }) do
      keys(command)
      equal(view(), native_history[index], 'Focused deletion history preserves the native cursor and viewport: ' .. command .. ' at ' .. index)
    end
    equal(cell(focused_history).kind, 'text', 'Cursor history never changes text-cell identity')
  end
  for _, counts in ipairs({ { 1, 2 }, { 2, 3 }, { 3, 2 } }) do
    local grid = new()
    for row = 1, 10 do grid.root = model.set(grid.root, { { row, 1 } }, text('row ' .. row)) end
    keys('j' .. counts[1] .. 'd' .. counts[2] .. 'd')
    equal(cell(grid, 2, 1), text('row ' .. (2 + counts[1] * counts[2])), 'Native operator counts determine the deleted sheet range')
    keys('u')
    equal(cell(grid, 2, 1), text('row 2'), 'Operator-count deletion undoes in one step')
  end

  for _, focused in ipairs({ false, true }) do
    for _, command in ipairs({ 'o', 'O' }) do
      local lines = new()
      keys('ifirst<CR>last<Esc>')
      if focused then keys('<CR>') end
      keys(command .. 'middle<Esc>')
      equal(focused and draft() or cell(lines), text(command == 'o' and 'first\nmiddle\nlast' or 'middle\nfirst\nlast'),
        'Opening a text line preserves the original cell in either view')
      keys('u')
      equal(focused and draft() or cell(lines), text('first\nlast'), 'Opening and typing a line undo together')
      keys('<C-r>')
      equal((focused and draft() or cell(lines)).kind, 'text', 'Line redo retains text identity')
      if focused then parent_sheet(); keys('<CR>') end
      keys(command .. 'discard<C-q>')
      equal(cell(lines), text(command == 'o' and 'first\nmiddle\nlast' or 'middle\nfirst\nlast'),
        'Canceling a new text line preserves the previous text')
    end
  end
  for _, command in ipairs({ 'o', 'O', '2o', '3O' }) do
    local native = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(native)
    vim.api.nvim_buf_set_lines(native, 0, -1, false, { 'alpha', 'beta', 'gamma' })
    vim.api.nvim_win_set_cursor(0, { 2, 2 })
    keys(command .. 'value<Esc>')
    local expected = vim.api.nvim_buf_get_lines(native, 0, -1, false)
    local lines = new()
    keys('ialpha<CR>beta<CR>gamma<Esc><CR>')
    vim.api.nvim_win_set_cursor(0, { 2, 2 })
    keys(command .. 'value<Esc>')
    equal(draft(), text(table.concat(expected, '\n')), 'Counted line opening matches native text editing')
    local path = vim.fn.tempname() .. '.sheet'
    editor.save(lines, path)
    equal(storage.read(path), lines.root, 'Multiline edits persist in readable sheet storage')
    vim.fn.delete(path)
  end
  local preserved = new()
  keys('ikept<Esc><CR><Right>ichild<Esc>'); parent_sheet()
  local tree = vim.deepcopy(preserved.root)
  keys('oO')
  equal(preserved.root, tree, 'Text-line keys never replace a selected nested sheet')
  equal(preserved.edit, nil, 'Sheet labels are not silently edited as multiline text')

  local restoration = new()
  keys('30j12l')
  local parent = vim.deepcopy(restoration.frames[1])
  keys('<CR>iA sparse note<Esc>'); parent_sheet()
  equal(restoration.frames[1], parent, 'Returning from focus restores the parent cursor and viewport')
  equal(cell(restoration, 31, 13), text('A sparse note'), 'Focused edits preserve the parent coordinate')
  equal(vim.tbl_count(restoration.root.cells), 1, 'Sparse navigation and editing persist only populated cells')

  local s = new()
  local empty = vim.deepcopy(s.root)
  keys('100j50l<CR>20<Down>30<Right>'); parent_sheet(); keys('gg0')
  equal(s.root, empty, 'Navigation never allocates persisted empty cells')
  equal(vim.bo[s.buf].modified, false, 'Navigation never marks the document changed')
  keys('iwest<Esc><CR><Right>ieast<Esc>'); parent_sheet()
  equal(cell(s).kind, 'sheet', 'A second populated position promotes text to a sheet')
  equal(cell(s).cells['1:1'], text('west'), 'Promotion preserves original text')
  equal(cell(s).cells['1:2'], text('east'), 'Promotion preserves second position')
  keys('iDirections<Esc>')
  equal(cell(s).name, 'Directions', 'Editing a sheet cell renames it')
  equal(cell(s).cells['1:2'], text('east'), 'Renaming retains children')
  keys('<CR>')
  assert(vim.wo.statusline:find('A1 Directions', 1, true), 'Status shows sheet name and cell coordinate')
  keys('l<CR><Down>isouth<Esc>'); parent_sheet()
  equal(#s.frames, 2, 'Nested return preserves the containing sheet')
  equal(s.frames[2].col, 2, 'Nested return restores parent selection')
  local nested = cell(s).cells['1:2']
  equal(nested.kind, 'sheet', 'Recursive promotion works')
  equal(nested.cells['1:1'], text('east'), 'Recursive promotion preserves text')
  equal(nested.cells['2:1'], text('south'), 'Recursive promotion preserves row coordinate')
  keys('<Esc>u')
  equal(cell(s).cells['1:2'], text('east'), 'Undo restores the scalar before promotion')
  keys('<C-r>')
  equal(cell(s).cells['1:2'], nested, 'Redo restores the nested sheet')
  keys('<Esc>')
  while #s.frames > 1 do keys('<Esc>') end
  keys('yy2lp')
  equal(cell(s, 1, 3), cell(s), 'Copy and paste preserve an entire nested sheet')
  keys('a<C-u>Copy<Esc>')
  equal(cell(s).name, 'Directions', 'Copied sheets have independent names')
  equal(cell(s, 1, 3).name, 'Copy', 'Copied sheet can be renamed independently')

  local file = vim.fn.tempname() .. '.rsheet'
  editor.save(s, file)
  equal(vim.bo[s.buf].modified, false, 'Saving clears the modified indicator')
  equal(storage.read(file), s.root, 'Saved files retain nested structure')
  keys('x')
  equal(vim.bo[s.buf].modified, true, 'Document edits mark the buffer changed')
  keys('u')
  equal(vim.bo[s.buf].modified, false, 'Undo to saved state clears modified indicator')
  vim.fn.writefile({ '{}' }, file)
  local ok = pcall(editor.save, s)
  equal(ok, false, 'External file changes prevent an unforced save')
  equal(vim.fn.readfile(file), { '{}' }, 'A rejected save preserves external content')
  editor.save(s, file, true)
  equal(storage.read(file), s.root, 'Forced save explicitly replaces external content')
  equal(pcall(editor.save, s, '/nonexistent-directory/sheet.rsheet'), false, 'Save failures are reported')
  assert(cell(s), 'A failed save retains document content')
  local expected = vim.deepcopy(s.root)
  editor.save(s, file)
  vim.api.nvim_buf_delete(s.buf, { force = true })
  local reopened = editor.open(file)
  equal(reopened.root, expected, 'Opening a saved file reconstructs the document')
  keys('3G$')
  local native_file = vim.fn.tempname() .. '.rsheet'
  vim.cmd('write ' .. vim.fn.fnameescape(native_file))
  equal(storage.read(native_file), expected, 'Native write saves through the document serializer')
  equal(reopened.path, native_file, 'Native save-as adopts the new filename')
  vim.fn.delete(native_file)
  vim.fn.delete(file)

  for _, focus in ipairs({ false, true }) do
    local draft = new()
    if focus then keys('<CR>') end
    keys('ia native draft<C-\\><C-n>')
    local destination = vim.fn.tempname() .. ' saved sheet.rsheet'
    vim.cmd('write ' .. vim.fn.fnameescape(destination))
    equal(draft.path, destination, 'A native write from an active edit honors the explicit destination')
    equal(storage.read(destination), draft.root, 'The explicit destination contains the committed draft')
    equal(vim.bo[draft.buf].modified, false, 'Saving an active draft clears the document modified flag')
    local original = vim.deepcopy(draft.root)
    keys('a continued<C-\\><C-n>')
    local renamed = vim.fn.tempname() .. ' renamed sheet.rsheet'
    vim.cmd('write ' .. vim.fn.fnameescape(renamed))
    equal(draft.path, renamed, 'A native save-as while editing adopts its new destination')
    equal(storage.read(destination), original, 'Save-as leaves the previous file unchanged')
    equal(storage.read(renamed), draft.root, 'Save-as writes the updated draft to the new file')
    vim.fn.delete(destination)
    vim.fn.delete(renamed)
  end
  local unnamed = new()
  keys('iunsaved content<C-\\><C-n>')
  local notifications, notify = {}, vim.notify
  vim.notify = function(message, level, options)
    notifications[#notifications + 1] = { message = message, level = level }
    return notify(message, level, options)
  end
  local unnamed_ok, unnamed_error = pcall(vim.cmd, 'write')
  vim.notify = notify
  equal(unnamed_ok, true, 'An unnamed native write gives guidance without an autocommand exception: ' .. tostring(unnamed_error))
  equal(unnamed.path, nil, 'An unnamed write does not invent a destination')
  equal(vim.bo[unnamed.buf].modified, true, 'An unnamed write keeps unsaved content marked modified')
  equal(cell(unnamed), text('unsaved content'), 'An unnamed write preserves the draft')
  equal(notifications[1].level, vim.log.levels.WARN, 'The missing filename is a concise warning rather than a traceback')

  local inserts = new()
  keys('ione<Esc>]ctwo<Esc>]rthree<Esc>')
  equal(cell(inserts, 1, 1), text('one'), 'Column insertion preserves the original cell')
  equal(cell(inserts, 1, 2), text('two'), 'Column insertion selects and edits the new column')
  equal(cell(inserts, 2, 2), text('three'), 'Row insertion selects and edits the new row')
  keys('[cbetween<Esc>')
  equal(cell(inserts, 1, 3), text('two'), 'Column insertion shifts existing rows consistently')
  equal(cell(inserts, 2, 3), text('three'), 'Column insertion shifts all populated cells')
  keys('dc')
  equal(cell(inserts, 2, 2), text('three'), 'Deleting a column shifts later content left')
  keys('dr')
  equal(cell(inserts, 2, 2), nil, 'Deleting a row clears its content')
  local before_insert = vim.deepcopy(inserts.root)
  keys('[cnew column<Esc>u')
  equal(inserts.root, before_insert, 'One undo reverses insertion and its text together')
  keys('<C-r>u[cdiscarded<C-q>')
  equal(inserts.root, before_insert, 'Canceling an insertion restores the original structure')

  local canceled = new()
  keys('ioriginal<Esc>ichanged<C-q>')
  equal(cell(canceled), text('original'), 'Canceling an edit preserves the old value')
  keys('a suffixjj')
  equal(cell(canceled), text('original suffix'), 'jj leaves insert mode and commits once')
  keys('u')
  equal(cell(canceled), text('original'), 'One undo reverses one completed edit')

  local unicode = new()
  keys('i海辺<Esc>li右<Esc>')
  keys('i')
  equal(vim.api.nvim_win_get_config(unicode.edit.win).col, unicode.layout.screen_col, 'Unicode cell editing aligns by display column')
  keys('<Esc>')
  local ordinary = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(ordinary)
  vim.wo.number, vim.wo.wrap, vim.wo.statusline = true, true, 'Original status'
  local scoped = new()
  keys('<CR>iword<Esc>'); parent_sheet()
  vim.api.nvim_set_current_buf(ordinary)
  equal(vim.wo.number, true, 'Leaving a sheet restores line numbers')
  equal(vim.wo.wrap, true, 'Leaving a sheet restores wrapping')
  equal(vim.wo.statusline, 'Original status', 'Leaving a sheet restores the existing status line')
  vim.cmd.doautocmd('VimResized')
  equal(vim.api.nvim_get_current_buf(), ordinary, 'Resizing never switches away from an ordinary buffer')
  equal(vim.wo.statusline, 'Original status', 'Resizing never restyles an ordinary buffer')
  vim.api.nvim_set_current_buf(scoped.buf)
  keys('a suffix<Esc>')
  equal(cell(scoped), text('word suffix'), 'Returning to a hidden sheet preserves editing behavior')
  local saved_buffer = vim.api.nvim_get_current_buf()
  vim.cmd.enew()
  local original_options = { number = true, relativenumber = true, wrap = true, spell = true, statusline = 'User status' }
  for option, value in pairs(original_options) do vim.wo[option] = value end
  local control_buffer = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(control_buffer, 0, -1, false, { 'Native buffer content' })
  vim.cmd.enew()
  assert(vim.api.nvim_get_current_buf() ~= control_buffer, 'The native control must create a distinct buffer')
  local inherited_options = {}
  for option in pairs(original_options) do inherited_options[option] = vim.wo[option] end
  for option, value in pairs(original_options) do vim.wo[option] = value end
  new()
  keys('ifocused text<Esc><CR>A suffix<Esc>'); parent_sheet()
  vim.cmd.enew()
  for option, value in pairs(inherited_options) do
    equal(vim.wo[option], value, 'Creating a new buffer after focus restores ' .. option)
  end
  vim.api.nvim_set_current_buf(saved_buffer)
  local draft_file = vim.fn.tempname() .. '.rsheet'
  editor.save(scoped, draft_file)
  keys('<CR>A changed<C-\\><C-n>')
  equal(pcall(vim.cmd, 'quit'), false, 'An active unsaved draft blocks accidental window closure')
  vim.cmd.write()
  equal(storage.read(draft_file), scoped.root, 'Native write commits and saves an active cell draft')
  equal(cell(scoped), text('word suffix changed'), 'Saving a draft retains all text')
  parent_sheet(); keys('a again<C-\\><C-n>')
  vim.cmd.quit()
  vim.wait(20)
  equal(cell(scoped), text('word suffix changed again'), 'Closing a transient edit view commits its draft')
  equal(vim.bo[scoped.buf].modified, true, 'A committed draft keeps the document marked unsaved')
  vim.fn.writefile({ '{}' }, draft_file)
  keys('a final<C-\\><C-n>')
  vim.cmd('write!')
  equal(storage.read(draft_file), scoped.root, 'Forced writes from a cell draft honor overwrite intent')
  vim.fn.writefile({ '{}' }, draft_file)
  vim.cmd('write!')
  equal(storage.read(draft_file), scoped.root, 'Forced writes from the grid honor overwrite intent')
  vim.fn.delete(draft_file)
  vim.api.nvim_set_current_buf(canceled.buf)

  vim.cmd.enew()
  vim.wo.number, vim.wo.relativenumber = true, true
  local pending = new()
  keys('iorigin<Esc>jineighbor<Esc>ka<C-u>replacement<C-\\><C-n>')
  local edit_window = pending.edit.win
  equal(vim.wo[pending.edit.parent_win].number, false, 'An inline editor preserves grid styling in its still-visible parent')
  assert(vim.b[pending.buf].recursive_vim_status.text:find('normal', 1, true), 'The parent status reflects native insert-mode exit without closing the inline edit')
  equal(vim.api.nvim_get_option_value('statusline', { win = edit_window, scope = 'local' }), '', 'The inline window disables its native status row')
  vim.api.nvim_set_current_win(pending.edit.parent_win)
  keys('j')
  vim.api.nvim_set_current_win(edit_window)
  keys('<Esc>')
  equal(cell(pending), text('replacement'), 'A pending edit commits to its originating cell after native window navigation')
  equal(cell(pending, 2, 1), text('neighbor'), 'A pending edit never overwrites the newly selected neighbor')
  equal(pending.frames[1].row, 2, 'Committing a pending edit preserves the current parent selection')
  keys('ka<C-u>another draft<C-\\><C-n>')
  vim.api.nvim_set_current_win(pending.edit.parent_win)
  keys('jx')
  equal(cell(pending), text('another draft'), 'A document mutation first resolves the pending edit at its origin')
  equal(cell(pending, 2, 1), nil, 'The following mutation applies to the selected cell')
  keys('u')
  equal(cell(pending, 2, 1), text('neighbor'), 'Pending edit and following mutation retain separate undo boundaries')

  vim.o.columns, vim.o.lines = 120, 40
  local shared = new()
  keys('ishared buffer text<Esc>')
  local wide = vim.api.nvim_buf_get_lines(shared.buf, 0, -1, false)
  vim.cmd.vsplit()
  vim.cmd('vertical resize 8')
  keys('h')
  assert(not vim.deep_equal(vim.api.nvim_buf_get_lines(shared.buf, 0, -1, false), wide), 'The split must actually render at its narrower width')
  vim.cmd.close()
  equal(vim.api.nvim_buf_get_lines(shared.buf, 0, -1, false), wide, 'Returning to an existing wide window redraws without another key')
  equal(shared.win, vim.api.nvim_get_current_win(), 'The sheet tracks the actual surviving window')

  vim.api.nvim_set_current_buf(canceled.buf)
  for _, dimensions in ipairs({ { 120, 40 }, { 60, 18 }, { 25, 10 }, { 8, 5 } }) do
    vim.o.columns, vim.o.lines = dimensions[1], dimensions[2]
    vim.cmd.doautocmd('VimResized')
    keys('1000j1000l?')
    keys('<Esc>gg0')
    equal(vim.api.nvim_get_current_buf(), canceled.buf, 'Narrow layout navigation and help stay reachable')
  end

  for _, invalid in ipairs({ '{}', '{"format":"recursive-vim","version":99}',
    '{"format":"recursive-vim","version":1,"root":{"kind":"sheet","name":"","cells":{"0:1":{"kind":"text","text":"bad"}}}}' }) do
    vim.fn.writefile({ invalid }, file)
    equal(pcall(storage.read, file), false, 'Malformed documents are rejected')
  end
  for _, width in ipairs({ 1, 2, 3, 4, 5, 8 }) do
    local narrow = new()
    vim.cmd.vsplit()
    vim.cmd('vertical resize ' .. width)
    equal(vim.api.nvim_win_get_width(0), width, 'The split must reach the requested test width')
    keys('jlisplit text<Esc><CR>A suffix<Esc>'); parent_sheet()
    equal(cell(narrow, 2, 2), text('split text suffix'), 'Minimum-width splits preserve navigation, editing and focus')
    keys('u')
    equal(cell(narrow, 2, 2), text('split text'), 'Minimum-width splits preserve undo')
    vim.cmd.close()
  end
  vim.fn.delete(file)
  editor.setup({ mappings = { row = 'o', column = 'O' } })
  local customized = new()
  keys('ikeep<Esc>orow<Esc>Ocolumn<Esc>')
  equal(cell(customized, 2, 2), text('column'), 'Explicit custom structural mappings remain authoritative')
  print('Passed ' .. checks .. ' behavior checks')
end

local ok, err = xpcall(run, debug.traceback)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
vim.cmd('qa!')
