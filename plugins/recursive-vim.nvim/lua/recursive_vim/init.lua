local M = {}
local model, storage = require('recursive_vim.model'), require('recursive_vim.storage')
local formula = require('recursive_vim.formula')
local api = vim.api
local sessions = {}
local registers = require('recursive_vim.registers')
local window_states = {}
local namespace = api.nvim_create_namespace('recursive-vim')
local config = { column_width = 22, statusline = true, mappings = { row = ']r', column = ']c' } }
local finish_edit, edit, focus_text, sync_edit, reload, toggle_view, clear_paused
local grid_operator, replay_change, operator_motion
local selection_operations = { d = 'd', y = 'y', c = 'c', x = 'x', s = 'c', D = 'd_rows', Y = 'y_rows', C = 'c_rows', R = 'c', S = 'c_rows',
  u = 'lower', U = 'upper', gu = 'lower', gU = 'upper', ['g~'] = 'toggle', ['~'] = 'toggle', ['<C-c>'] = 'cancel' }
local function expand_sheet_command(complete)
  local line = vim.fn.getcmdline()
  if vim.fn.getcmdtype() == ':' and (vim.startswith(line, 'sheet ') or (complete and line == 'sheet')) then
    vim.fn.setcmdline('Sheet' .. line:sub(6), vim.fn.getcmdpos())
  end
end

local function frame(s) return s.frames[#s.frames] end
local function node(s) return model.get(s.root, frame(s).path) end
local function selected_path(s)
  local f = frame(s)
  local path = vim.deepcopy(f.path)
  path[#path + 1] = { f.row, f.col }
  return path
end
local function selected(s) return model.get(s.root, selected_path(s)) end
local function area(s, count)
  local f, anchor = frame(s), s.selection
  local r1, c1 = anchor and anchor.row or f.row, anchor and anchor.col or f.col
  local r2, c2 = f.row, f.col + (anchor and 0 or (count or 1) - 1)
  if anchor and anchor.kind == 'rows' then c1, c2 = 1, select(2, model.extent(node(s))) end
  return { math.min(r1, r2), math.min(c1, c2), math.max(r1, r2), math.max(c1, c2) }
end
local function area_origin(bounds) return bounds[1], bounds.linear and bounds.first_col or bounds[2] end
local function shape(bounds) return { rows = bounds[3] - bounds[1] + 1, cols = bounds[4] - bounds[2] + 1 } end
local function at_selection(s, dimensions, count)
  local f = frame(s)
  return { f.row, f.col, f.row + dimensions.rows - 1, f.col + (count and count > 0 and count or dimensions.cols) - 1 }
end
local function clear_selection(s)
  if not s.selection then return end
  local mappings = s.selection.mappings
  frame(s).last_selection = { row = s.selection.row, col = s.selection.col, kind = s.selection.kind, last_row = frame(s).row, last_col = frame(s).col }
  s.selection = nil
  for key in pairs(selection_operations) do
    vim.keymap.del('n', key, { buffer = s.buf })
    local previous = mappings[key]
    if previous and next(previous) then
      vim.keymap.set('n', key, previous.callback or previous.rhs, { buffer = s.buf, expr = previous.expr == 1,
        silent = previous.silent == 1, nowait = previous.nowait == 1, remap = previous.noremap == 0, desc = previous.desc })
    end
  end
end
local function text_value(cell)
  return cell and (cell.kind == 'sheet' and cell.name or cell.text) or ''
end
local function formula_values(s, current)
  local context, origin = current, nil
  if current and current.kind == 'text' and #frame(s).path > 0 then
    local parent = vim.deepcopy(frame(s).path)
    origin = table.remove(parent)
    context = model.get(s.root, parent)
  end
  local resolve = formula.resolver(context)
  return function(row, col) return origin and resolve(origin[1], origin[2]) or resolve(row, col) end
end
local function with_text(cell, text)
  if cell and cell.kind == 'sheet' then local result = vim.deepcopy(cell); result.name = text; return result end
  return model.text(text)
end
local function edited_cell(s, current)
  local value = table.concat(api.nvim_buf_get_lines(current.buf, 0, -1, false), '\n')
  local old = model.get(s.root, current.path)
  if old and old.kind == 'sheet' then
    local renamed = vim.deepcopy(old)
    renamed.name = value
    return renamed
  end
  return model.text(value)
end

local function set_draft(node, baseline, path, value, index)
  index = index or 1
  if index > #path then return value end
  local pos = path[index]
  local child = set_draft(model.cell(node, pos[1], pos[2]), model.cell(baseline, pos[1], pos[2]), path, value, index + 1)
  local restored = model.set(node, { pos }, child)
  if (not baseline or baseline.kind == 'text') and restored and restored.kind == 'sheet' and restored.name == '' then
    local origin = restored.cells['1:1']
    if vim.tbl_count(restored.cells) == (origin and 1 or 0) and (not origin or origin.kind == 'text') then return origin end
  end
  return restored
end

local function projected_root(s, current)
  return current and set_draft(s.root, current.origin_root or s.root, current.path, edited_cell(s, current)) or s.root
end

local function capture_text_view(s)
  if s.scalar and not s.edit and api.nvim_win_is_valid(s.win) and api.nvim_win_get_buf(s.win) == s.buf then
    frame(s).text_view = api.nvim_win_call(s.win, vim.fn.winsaveview)
  end
end
local function snapshot(s)
  capture_text_view(s)
  return { root = vim.deepcopy(s.root), frames = vim.deepcopy(s.frames) }
end
local function report(err) vim.notify(tostring(err), vim.log.levels.ERROR, { title = 'Recursive Vim' }) end
local function guarded(fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok then report(err) end
  end
end
local function write_handler(s)
  return guarded(function(event) M.save(s, event.match, vim.v.cmdbang == 1) end)
end
local function open_window(s, buf, options)
  s.opening_window = true
  local ok, win = pcall(api.nvim_open_win, buf, true, options)
  s.opening_window = nil
  if not ok then error(win) end
  return win
end
local function display(value)
  return value:gsub('[%c]', ' ')
end
local function fit(value, width)
  if width <= 0 then return '' end
  value = display(value:match('^[^\r\n]*'))
  if vim.fn.strdisplaywidth(value) > width then
    while vim.fn.strdisplaywidth(value) > width - 1 do value = vim.fn.strcharpart(value, 0, vim.fn.strchars(value) - 1) end
    value = value .. '…'
  end
  return value .. string.rep(' ', math.max(0, width - vim.fn.strdisplaywidth(value)))
end
local function cell_label(cell)
  if not cell then return '' end
  return cell.kind == 'sheet' and (cell.name ~= '' and cell.name or '[sheet]') or cell.text
end
local function update_status(s, win, mode)
  local parts, path = { 'root' }, {}
  for _, pos in ipairs(frame(s).path) do
    path[#path + 1] = pos
    local cell = model.get(s.root, path)
    local name = cell and cell.kind == 'sheet' and cell.name or ''
    parts[#parts + 1] = model.label(pos[1], pos[2]) .. (name ~= '' and (' ' .. display(name)) or '')
  end
  local f = frame(s)
  local text = ' ' .. (mode or (s.selection and 'visual' or (f.view == 'sheet' and 'sheet' or 'normal'))) .. '  ' .. table.concat(parts, ' > ')
  local cell = selected(s)
  if cell and cell.kind == 'text' and cell.text:sub(1, 1) == '=' then text = text .. '  ' .. display(cell.text) end
  local suffix = '  ' .. model.label(f.row, f.col) .. '  depth ' .. (#s.frames - 1) .. ' '
  if s.selection then
    local bounds = area(s)
    suffix = '  ' .. model.label(bounds[1], bounds[2]) .. ':' .. model.label(bounds[3], bounds[4]) .. '  depth ' .. (#s.frames - 1) .. ' '
  end
  local dirty = vim.deep_equal(projected_root(s, s.edit), s.saved) and '' or ' [+]'
  local data = { text = text .. dirty, position = suffix }
  vim.b[s.buf].recursive_vim_status = data
  if s.edit then vim.b[s.edit.buf].recursive_vim_status = data end
  if config.statusline then
    vim.wo[win].statusline = text:gsub('%%', '%%%%') .. dirty .. '%=' .. suffix
  end
end

local managed_options = { number = false, relativenumber = false, wrap = false, signcolumn = 'no',
  foldcolumn = '0', cursorline = false, list = false, spell = false, scrolloff = 0, sidescrolloff = 0 }
local function capture_window(win)
  local saved = {}
  if config.statusline then saved.statusline = vim.wo[win].statusline end
  for key in pairs(managed_options) do saved[key] = vim.wo[win][key] end
  return saved
end
local function restore_window(win)
  if not api.nvim_win_is_valid(win) then return end
  for key, value in pairs(window_states[win] or {}) do vim.wo[win][key] = value end
  window_states[win] = nil
end
local function window_options(s)
  if not window_states[s.win] then
    window_states[s.win] = capture_window(s.win)
  end
  for key, value in pairs(managed_options) do vim.wo[s.win][key] = value end
end

local function render(s)
  if not api.nvim_buf_is_valid(s.buf) or not api.nvim_win_is_valid(s.win) or s.edit
    or api.nvim_win_get_buf(s.win) ~= s.buf then return end
  local f, current = frame(s), node(s)
  local width, height = api.nvim_win_get_width(s.win), api.nvim_win_get_height(s.win)
  local cell = selected(s)
  local scalar = f.view == 'text' and (not cell or cell.kind == 'text')
    or (not f.view and #s.frames > 1 and (not current or current.kind == 'text') and f.row == 1 and f.col == 1)
  local lines, highlights = {}, {}
  s.scalar = scalar
  if scalar then
    local text_cell = current
    if f.view == 'text' then text_cell = cell end
    lines = vim.split(text_cell and text_cell.text or '', '\n', { plain = true })
    s.layout = { row = 0, col = 0, width = width }
  else
    local value = formula_values(s, current)
    local rows, cols = model.extent(current)
    rows, cols = math.max(rows, f.row), math.max(cols, f.col)
    local gutter = math.min(8, #tostring(rows) + 2, math.max(0, width - 3))
    local cellwidth = math.max(1, math.min(config.column_width, width - gutter))
    local visible_cols = math.max(1, math.ceil((width - gutter) / cellwidth))
    local function column_width(col) return math.min(cellwidth, width - gutter - (col - f.left) * cellwidth) end
    local visible_rows = math.max(1, height - 1)
    f.top = math.min(f.top, f.row)
    f.left = math.min(f.left, f.col)
    if f.row >= f.top + visible_rows then f.top = f.row - visible_rows + 1 end
    if f.col >= f.left + visible_cols then f.left = f.col - visible_cols + 1 end
    local last_row = math.min(rows, f.top + visible_rows - 1)
    local last_col = math.min(cols, f.left + visible_cols - 1)
    local header = string.rep(' ', gutter)
    for col = f.left, last_col do header = header .. fit(model.column(col), column_width(col)) end
    lines[1] = header
    highlights[#highlights + 1] = { 'RecursiveVimHeader', 0, 0, #header }
    for row = f.top, last_row do
      local line = fit(tostring(row), gutter)
      highlights[#highlights + 1] = { 'RecursiveVimHeader', #lines, 0, #line }
      for col = f.left, last_col do
        local cell = model.cell(current, row, col)
        local start = #line
        local available = column_width(col)
        local label = cell and cell.kind == 'text' and value(row, col)
        line = line .. fit(label or cell_label(cell), available - 1) .. ' '
        if cell and cell.kind == 'sheet' then highlights[#highlights + 1] = { 'RecursiveVimSheet', #lines, start, #line - 1 } end
        if s.selection then
          local bounds = area(s)
          if row >= bounds[1] and row <= bounds[3] and col >= bounds[2] and col <= bounds[4] then
            highlights[#highlights + 1] = { 'RecursiveVimVisual', #lines, start, #line - 1 }
          end
        end
        if row == f.row and col == f.col then
          if not s.selection then highlights[#highlights + 1] = { 'RecursiveVimSelected', #lines, start, #line - 1 } end
          s.layout = { row = row - f.top + 1, col = start, screen_col = gutter + (col - f.left) * cellwidth, width = available - 1 }
        end
      end
      lines[#lines + 1] = line
    end
  end
  vim.bo[s.buf].modifiable = true
  api.nvim_buf_set_lines(s.buf, 0, -1, false, lines)
  api.nvim_buf_clear_namespace(s.buf, namespace, 0, -1)
  for _, h in ipairs(highlights) do
    api.nvim_buf_set_extmark(s.buf, namespace, h[2], h[3], { end_col = h[4], hl_group = h[1], hl_mode = 'combine', priority = h[1] == 'RecursiveVimSelected' and 90 or 100 })
  end
  vim.bo[s.buf].modifiable = false
  vim.bo[s.buf].modified = not vim.deep_equal(s.root, s.saved)
  window_options(s)
  update_status(s, s.win)
  if scalar then
    api.nvim_win_call(s.win, function() vim.fn.winrestview(f.text_view or { lnum = 1, col = 0, topline = 1, leftcol = 0 }) end)
  else
    local line = math.min(s.layout.row + 1, #lines)
    api.nvim_win_set_cursor(s.win, { line, math.min(s.layout.col, #lines[line]) })
    api.nvim_win_call(s.win, function() vim.fn.winrestview({ topline = 1, leftcol = 0 }) end)
  end
end

local function change(s, operation)
  if s.edit then finish_edit(s) end
  local before = snapshot(s)
  operation()
  if not vim.deep_equal(before.root, s.root) then
    s.undo[#s.undo + 1], s.redo = before, {}
  end
  vim.bo[s.buf].modified = not vim.deep_equal(s.root, s.saved)
  render(s)
end

local function select_cells(s, kind)
  if s.selection and s.selection.kind == kind then clear_selection(s); render(s); return end
  if s.selection then s.selection.kind = kind; render(s); return end
  clear_selection(s)
  local f, mappings = frame(s), {}
  for key, operation in pairs(selection_operations) do
    mappings[key] = vim.fn.maparg(key, 'n', false, true)
    vim.keymap.set('n', key, function() grid_operator(s, operation, vim.v.register) end,
      { buffer = s.buf, silent = true, nowait = true, desc = 'Operate on selected cells' })
  end
  s.selection = { row = f.row, col = f.col, kind = kind, mappings = mappings }
  render(s)
end

local function mutate_area(s, bounds, transform, populated_only)
  assert(populated_only or (bounds[3] - bounds[1] + 1) * (bounds[4] - bounds[2] + 1) <= 100000, 'Selection is too large to fill')
  assert(bounds[3] <= 1000000000 and bounds[4] <= 1000000000, 'Cell position exceeds sheet bounds')
  change(s, function()
    s.root = model.set(s.root, frame(s).path, model.fill(node(s), bounds, transform, populated_only))
  end)
end

local function replacement(s, bounds, value)
  clear_selection(s)
  frame(s).row, frame(s).col = area_origin(bounds)
  mutate_area(s, bounds, function(cell) return with_text(cell, value) end)
  s.repeat_change = { kind = 'replace', dimensions = shape(bounds), value = value }
end

local function replace_cells(s)
  local bounds = area(s, vim.v.count1)
  update_status(s, s.win, 'replace')
  -- Refresh external statuslines before getcharstr waits for input.
  api.nvim_exec_autocmds('User', { pattern = 'RecursiveVimReplacePrompt', modeline = false })
  vim.cmd.redrawstatus()
  local ok, char = pcall(vim.fn.getcharstr)
  if not ok or char == '\027' or char == '\003' then render(s); return end
  replacement(s, bounds, char == '\r' and '\n' or char)
end

local function clear_cells(s, bounds)
  clear_selection(s)
  frame(s).row, frame(s).col = area_origin(bounds)
  change(s, function() s.root = model.set(s.root, frame(s).path, model.clear(node(s), bounds)) end)
  s.repeat_change = { kind = 'clear', dimensions = shape(bounds) }
end

local function copy_cell(s, cut, register, bounds, linewise)
  if s.edit then finish_edit(s) end
  bounds = bounds or area(s, vim.v.count1)
  local block = model.block(node(s), bounds)
  block.linewise = linewise or (s.selection and s.selection.kind == 'rows') or false
  if cut and not next(block.cells) then clear_selection(s); render(s); return end
  registers.write(block, register or vim.v.register, cut)
  if cut then
    local target = register or vim.v.register
    clear_cells(s, bounds)
    s.repeat_change = { kind = 'cut', dimensions = shape(bounds), register = target }
  else clear_selection(s); frame(s).row, frame(s).col = area_origin(bounds); render(s) end
end

local function paste_cells(s, register, preserve, block, count, destination, destination_kind)
  block = block or registers.read(register or vim.v.register)
  if not block then return end
  count = count or vim.v.count1
  local bounds, replacing = destination or area(s), s.selection ~= nil or destination ~= nil
  local row_selection = destination_kind == 'rows' or (s.selection and s.selection.kind == 'rows')
  local f = frame(s)
  local old = replacing and model.block(node(s), bounds)
  clear_selection(s)
  f.row, f.col = bounds[1], bounds[2]
  local structural = block.linewise or block.columnwise
  local axis = block.columnwise and 2 or 1
  if structural then
    if not replacing and not preserve then
      if axis == 1 then f.row = f.row + 1 else f.col = f.col + 1 end
    end
    if axis == 1 then f.col = 1 else f.row = 1 end
  end
  assert(f.col + block.cols * (block.linewise and 1 or count) - 1 <= 1000000000
    and f.row + block.rows * (block.linewise and count or 1) - 1 <= 1000000000, 'Paste exceeds sheet bounds')
  assert(count <= 100000, 'Paste count is too large')
  change(s, function()
    local current = node(s)
    if replacing then
      if row_selection and block.linewise then current = model.shift(current, 1, bounds[1], -1, bounds[3] - bounds[1] + 1)
      else current = model.clear(current, bounds) end
    end
    if structural then current = model.shift(current, axis, axis == 1 and f.row or f.col, 1, count * (axis == 1 and block.rows or block.cols)) end
    for index = 0, count - 1 do
      current = model.paste(current, f.row + (block.linewise and index * block.rows or 0),
        f.col + (not block.linewise and index * block.cols or 0), block)
    end
    s.root = model.set(s.root, f.path, current)
  end)
  if old and not preserve then old.linewise = row_selection or false; registers.write(old, '"', true) end
  s.repeat_change = { kind = 'paste', block = vim.deepcopy(block), count = count, preserve = preserve, register = register,
    destination = replacing and shape(bounds) or nil, destination_kind = row_selection and 'rows' or 'block' }
end

local function move(s, dr, dc, count)
  local f = frame(s)
  local row = math.max(1, math.min(1000000000, f.row + dr * count))
  local col = math.max(1, math.min(1000000000, f.col + dc * count))
  if row == f.row and col == f.col then render(s); return end
  if s.edit and api.nvim_get_current_win() == s.edit.win then finish_edit(s) end
  capture_text_view(s)
  f.row, f.col = row, col
  render(s)
  focus_text(s)
end

local function enter(s)
  clear_selection(s)
  clear_paused(s)
  capture_text_view(s)
  local cell = selected(s)
  s.frames[#s.frames + 1] = { path = selected_path(s), row = 1, col = 1, top = 1, left = 1,
    cell_focus = not cell or cell.kind == 'text' }
  render(s)
  focus_text(s)
end

local function leave(s)
  if s.selection then clear_selection(s); render(s); return end
  if s.edit then finish_edit(s) end
  clear_paused(s)
  if #s.frames > 1 then table.remove(s.frames); render(s); focus_text(s) end
end

local function parent_sheet(s)
  if #s.frames > 1 then leave(s) end
end

local function shift(s, axis, delta, after, count)
  change(s, function()
    local f = frame(s)
    local at = (axis == 1 and f.row or f.col) + (after and 1 or 0)
    s.root = model.set(s.root, f.path, model.shift(node(s), axis, at, delta, count))
    if after then
      if axis == 1 then f.row = at else f.col = at end
    end
  end)
end

local function repeat_insert(s, axis, after, count, value)
  change(s, function()
    local f = frame(s)
    local at = (axis == 1 and f.row or f.col) + (after and 1 or 0)
    local current = model.shift(node(s), axis, at, 1, count)
    if axis == 1 then f.row = at else f.col = at end
    current = model.set(current, { { f.row, f.col } }, model.text(value))
    s.root = model.set(s.root, f.path, current)
  end)
end

local function history(s, source, destination)
  clear_selection(s)
  local view = frame(s).view
  if s.edit then finish_edit(s) end
  local previous = table.remove(s[source])
  if previous then
    s[destination][#s[destination] + 1] = snapshot(s)
    s.root, s.frames = previous.root, previous.frames
    frame(s).view = view
    render(s)
    focus_text(s)
  end
end

local function paused_matches(s, paused)
  local cell = selected(s)
  return paused and api.nvim_buf_is_valid(paused.buf) and paused.frame == frame(s)
    and vim.deep_equal(paused.path, selected_path(s)) and (not cell or cell.kind == 'text')
    and vim.deep_equal(model.text(table.concat(api.nvim_buf_get_lines(paused.buf, 0, -1, false), '\n')), cell)
end

local function savepoint(s, current)
  current.cancel_root = vim.deepcopy(s.root)
  current.undo_start, current.redo_before, current.commits = #s.undo, vim.deepcopy(s.redo), {}
end

local function cancel_native(s, current)
  local cell = model.get(current.cancel_root, current.path)
  local function restore(root) return set_draft(root, current.cancel_root, current.path, vim.deepcopy(cell)) end
  local unrelated = false
  for index = #s.undo, current.undo_start + 1, -1 do
    local entry = s.undo[index]
    if current.commits[entry] then table.remove(s.undo, index)
    else
      unrelated = true
      entry.root = restore(entry.root)
    end
  end
  s.root = restore(s.root)
  if not unrelated then s.redo = current.redo_before end
end

finish_edit = function(s, cancel)
  local edit = s.edit
  if not edit then return end
  local updated = text_value(edited_cell(s, edit))
  local changed = api.nvim_buf_get_changedtick(edit.buf) ~= edit.initial_tick
  s.finishing = true
  local text_view = not edit.floating and api.nvim_win_is_valid(edit.win) and api.nvim_win_call(edit.win, vim.fn.winsaveview)
  local return_to_parent = api.nvim_get_current_win() == edit.win
  s.edit = nil
  vim.cmd.stopinsert()
  if edit.floating and api.nvim_win_is_valid(edit.win) then api.nvim_win_close(edit.win, true) end
  if api.nvim_win_is_valid(edit.parent_win) then
    api.nvim_win_set_buf(edit.parent_win, s.buf)
    window_states[edit.parent_win] = edit.window_options
    if return_to_parent then api.nvim_set_current_win(edit.parent_win) end
    s.win = edit.parent_win
  end
  local active = api.nvim_get_current_win()
  if api.nvim_win_get_buf(active) == s.buf then s.win = active end
  if cancel and edit.persistent then cancel_native(s, edit)
  elseif not cancel then
    change(s, function() s.root = projected_root(s, edit) end)
  end
  if edit.transaction then
    local transaction = edit.transaction
    while #s.undo > transaction.undo_count do table.remove(s.undo) end
    if cancel then
      s.root, s.frames, s.redo = transaction.before.root, transaction.before.frames, transaction.redo
      s.repeat_change = transaction.repeat_before
    elseif not vim.deep_equal(transaction.before.root, s.root) then
      s.undo[#s.undo + 1] = transaction.before
    end
  end
  if text_view and not cancel then edit.frame.text_view = text_view end
  if not cancel and edit.transaction and edit.transaction.insertion then
    local insertion = edit.transaction.insertion
    s.repeat_change = { kind = 'insert', axis = insertion.axis, after = insertion.after, count = insertion.count, value = updated }
  elseif not cancel and edit.change_area then
    s.repeat_change = edit.change_tail and vim.tbl_extend('force', edit.change_tail, { value = updated })
      or { kind = 'change', dimensions = edit.change_area, register = edit.change_register, value = updated,
        motion = edit.change_motion, linewise = edit.change_rows }
  elseif not cancel and changed then
    s.repeat_change = { kind = 'native', append = edit.entry_append }
  end
  render(s)
  if api.nvim_buf_is_valid(edit.buf) then api.nvim_buf_delete(edit.buf, { force = true }) end
  s.finishing = nil
end

edit = function(s, append, normal, persistent)
  clear_selection(s)
  if s.edit then finish_edit(s) end
  capture_text_view(s)
  local view = normal and frame(s).text_view
  local cell = selected(s)
  local value = cell and (cell.kind == 'sheet' and cell.name or cell.text) or ''
  local buf = api.nvim_create_buf(false, true)
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(value, '\n', { plain = true }))
  vim.bo[buf].undolevels = undolevels
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = 'recursive-vim-text'
  vim.bo[buf].buftype = 'acwrite'
  vim.bo[buf].bufhidden = 'hide'
  api.nvim_buf_set_name(buf, 'recursive-vim-edit://' .. buf)
  local floating = not persistent and not s.scalar
  local parent_win, path = s.win, selected_path(s)
  local win = parent_win
  local previous_options = vim.deepcopy(window_states[s.win])
  if floating then
    local layout = s.layout
    win = open_window(s, buf, { relative = 'win', win = parent_win,
      row = layout.row, col = layout.screen_col or layout.col, width = math.max(1, layout.width),
      height = math.min(math.max(1, #api.nvim_buf_get_lines(buf, 0, -1, false)), math.max(1, api.nvim_win_get_height(s.win) - layout.row)),
      style = 'minimal', border = 'none', zindex = 60 })
  else
    api.nvim_win_set_buf(win, buf)
    window_states[win] = vim.deepcopy(previous_options)
  end
  s.edit = { buf = buf, win = win, parent_win = parent_win, path = path, floating = floating, window_options = previous_options,
    frame = frame(s), persistent = persistent, initial_tick = api.nvim_buf_get_changedtick(buf) }
  if persistent then savepoint(s, s.edit); s.edit.origin_root = s.edit.cancel_root end
  api.nvim_create_autocmd('BufWriteCmd', { buffer = buf, callback = write_handler(s) })
  vim.wo[win].wrap = true
  if floating then
    vim.wo[win].statusline = ''
    vim.wo[win].winbar = ''
  end
  update_status(s, parent_win, normal and 'normal' or (cell and cell.kind == 'sheet' and 'rename' or 'insert'))
  local opts = { buffer = buf, silent = true }
  if persistent then
    vim.keymap.set('i', 'jj', '<Esc>', opts)
  else
    for _, key in ipairs({ '<Esc>', 'jj', '<C-c>' }) do
      vim.keymap.set('i', key, '<Esc><Plug>(recursive-vim-finish-edit)', opts)
    end
    vim.keymap.set('n', '<Plug>(recursive-vim-finish-edit)', function() finish_edit(s) end, opts)
    vim.keymap.set('n', '<Esc>', function() finish_edit(s) end, opts)
  end
  vim.keymap.set('n', 's', function() toggle_view(s) end, opts)
  vim.keymap.set('n', 'S', function() parent_sheet(s) end, opts)
  for index, motion in ipairs({ { '<Left>', 0, -1 }, { '<Down>', 1, 0 }, { '<Up>', -1, 0 }, { '<Right>', 0, 1 } }) do
    local action = function() move(s, motion[2], motion[3], vim.v.count1) end
    local plug = '<Plug>(recursive-vim-move-' .. index .. ')'
    vim.keymap.set('n', motion[1], action, opts)
    vim.keymap.set('n', plug, action, opts)
    vim.keymap.set('i', motion[1], '<Esc>' .. plug, opts)
  end
  vim.keymap.set({ 'i', 'n' }, '<C-s>', function() M.save(s) end, opts)
  vim.keymap.set({ 'i', 'n' }, '<C-q>', function() finish_edit(s, true); if persistent then frame(s).view = 'sheet'; leave(s); render(s) end end, opts)
  if persistent then
    api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'InsertEnter', 'InsertLeave', 'BufLeave', 'QuitPre' }, { buffer = buf, callback = function(event)
      local active = s.edit and s.edit.win
      if not active or s.edit.buf ~= buf or not api.nvim_win_is_valid(active) or api.nvim_win_get_buf(active) ~= buf then return end
      local mode = event.event == 'InsertEnter' and 'insert' or (event.event == 'InsertLeave' and 'normal' or (api.nvim_get_mode().mode:sub(1, 1) == 'i' and 'insert' or 'normal'))
      update_status(s, active, mode)
      vim.bo[buf].modified = not vim.deep_equal(edited_cell(s, s.edit), model.get(s.saved, s.edit.path))
      vim.bo[s.buf].modified = not vim.deep_equal(projected_root(s, s.edit), s.saved)
    end })
    api.nvim_create_autocmd('BufWinLeave', { buffer = buf, callback = function() restore_window(api.nvim_get_current_win()) end })
    api.nvim_create_autocmd({ 'BufWinEnter', 'WinEnter' }, { buffer = buf, callback = function()
      if s.paused and s.paused.buf == buf then
        if not paused_matches(s, s.paused) then
          local active = api.nvim_get_current_win()
          local baseline = vim.deepcopy(s.paused.window_options)
          s.paused, s.finishing, s.win = nil, true, active
          local cell = selected(s)
          frame(s).view = cell and cell.kind == 'sheet' and 'sheet' or 'text'
          api.nvim_win_set_buf(active, s.buf)
          window_states[active] = baseline
          render(s)
          s.finishing = nil
          focus_text(s)
          if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end
          return
        end
        s.edit, s.paused = s.paused, nil
        frame(s).view, s.scalar = 'text', true
      end
      if not s.edit or s.edit.buf ~= buf then return end
      local entered = api.nvim_get_current_win()
      local baseline = window_states[entered] or capture_window(entered)
      s.edit.win, s.edit.parent_win, s.win = entered, entered, entered
      s.edit.window_options = vim.deepcopy(baseline)
      window_states[entered] = vim.deepcopy(baseline)
      vim.wo[entered].wrap = true
      update_status(s, entered)
      vim.bo[buf].modified = not vim.deep_equal(edited_cell(s, s.edit), model.get(s.saved, s.edit.path))
      vim.bo[s.buf].modified = not vim.deep_equal(projected_root(s, s.edit), s.saved)
    end })
    api.nvim_create_autocmd('BufWipeout', { buffer = buf, callback = function()
      if s.edit and s.edit.buf == buf then sync_edit(s); s.edit = nil end
      if s.paused and s.paused.buf == buf then s.paused = nil end
    end })
    api.nvim_create_autocmd('BufReadCmd', { buffer = buf, callback = guarded(function() reload(s, s.path) end) })
  else
    api.nvim_create_autocmd({ 'InsertEnter', 'InsertLeave' }, { buffer = buf, callback = function(event)
      if s.edit and s.edit.buf == buf and api.nvim_win_is_valid(s.edit.parent_win) then
        local mode = event.event == 'InsertEnter' and (vim.v.insertmode == 'i' and 'insert' or 'replace') or 'normal'
        update_status(s, s.edit.parent_win, mode)
      end
    end })
  end
  if not persistent then
    api.nvim_create_autocmd('WinClosed', { pattern = tostring(win), once = true, callback = function()
      if s.edit and s.edit.buf == buf then vim.schedule(function()
        if s.edit and s.edit.buf == buf then finish_edit(s) end
      end) end
    end })
  end
  api.nvim_create_autocmd('TextChangedI', { buffer = buf, callback = function()
    if not s.edit or not floating or not api.nvim_win_is_valid(win) then return end
    local lines = api.nvim_buf_line_count(buf)
    local height = math.min(lines, math.max(1, api.nvim_win_get_height(s.win) - s.layout.row))
    api.nvim_win_set_height(win, height)
    api.nvim_win_call(win, function()
      local view = vim.fn.winsaveview()
      view.topline = math.min(view.topline, math.max(1, lines - height + 1))
      vim.fn.winrestview(view)
    end)
  end })
  local last = api.nvim_buf_line_count(buf)
  if normal then
    if view then api.nvim_win_call(win, function() vim.fn.winrestview(view) end)
    else api.nvim_win_set_cursor(win, { 1, 0 }) end
  else
    api.nvim_win_set_cursor(win, append and { last, #api.nvim_buf_get_lines(buf, last - 1, last, false)[1] } or { 1, 0 })
    vim.cmd(append and 'startinsert!' or 'startinsert')
  end
end

focus_text = function(s)
  if s.finishing then return end
  if s.edit and not api.nvim_buf_is_valid(s.edit.buf) then s.edit = nil end
  if s.edit and s.edit.persistent and api.nvim_win_get_buf(s.win) == s.buf then
    api.nvim_win_set_buf(s.win, s.edit.buf)
  elseif s.scalar and not s.edit then clear_paused(s); edit(s, false, true, true) end
end

sync_edit = function(s)
  local current = s.edit
  if not current then return end
  if not api.nvim_buf_is_valid(current.buf) then s.edit = nil; return end
  local root = projected_root(s, current)
  local before = #s.undo
  s.edit = nil
  change(s, function() s.root = root end)
  s.edit = current
  if current.persistent and #s.undo > before then current.commits[s.undo[#s.undo]] = true end
end

clear_paused = function(s)
  local paused = s.paused
  s.paused = nil
  if paused and api.nvim_buf_is_valid(paused.buf) then api.nvim_buf_delete(paused.buf, { force = true }) end
end

toggle_view = function(s)
  local f = frame(s)
  if s.edit and s.edit.persistent then
    local current = s.edit
    clear_paused(s)
    sync_edit(s)
    f.text_view = api.nvim_win_call(current.win, vim.fn.winsaveview)
    s.edit, s.paused, f.view = nil, current, 'sheet'
    api.nvim_win_set_buf(current.win, s.buf)
    window_states[current.win] = vim.deepcopy(current.window_options)
    render(s)
    return
  end
  if s.edit then finish_edit(s) end
  local cell = selected(s)
  if cell and cell.kind == 'sheet' then
    vim.notify('Press Enter to open this sheet, or i to rename it.', vim.log.levels.INFO, { title = 'Open Sheet' })
    return
  end
  if not f.view and not f.cell_focus then enter(s); return end
  f.view = 'text'
  render(s)
  local paused = s.paused
  if paused_matches(s, paused) then
    s.edit, s.paused = paused, nil
    api.nvim_win_set_buf(s.win, paused.buf)
    api.nvim_win_call(s.win, function() vim.fn.winrestview(f.text_view) end)
  else
    clear_paused(s)
    focus_text(s)
  end
end

reload = function(s, path)
  assert(path and not vim.startswith(path, 'recursive-vim://'), 'Save this sheet with a filename before reloading')
  local loaded, raw = storage.read(path)
  clear_selection(s)
  clear_paused(s)
  if s.edit then finish_edit(s, true) end
  s.root, s.saved, s.baseline, s.path = loaded, vim.deepcopy(loaded), raw, path
  s.undo, s.redo = {}, {}
  while #s.frames > 1 and not model.get(loaded, frame(s).path) do table.remove(s.frames) end
  render(s)
  focus_text(s)
  api.nvim_exec_autocmds('BufReadPost', { buffer = s.buf })
end

local function delete_rows(s, count, register)
  if s.scalar then
    edit(s, false, true)
    vim.cmd.normal({ bang = true, args = { '"' .. register .. count .. 'dd' } })
    finish_edit(s)
  else
    local f, cols = frame(s), select(2, model.extent(node(s)))
    grid_operator(s, 'd', register, { f.row, 1, math.min(1000000000, f.row + count - 1), cols }, true)
  end
end

local function open_line(s, key)
  local cell = selected(s)
  if cell and cell.kind == 'sheet' then
    vim.notify('Press Enter to open this sheet, or i to rename it.', vim.log.levels.INFO, { title = 'Open Sheet' })
    return
  end
  local count = vim.v.count1
  edit(s, false, true)
  api.nvim_feedkeys(count .. key, 'ni', false)
end

local function insert(s, axis, after)
  local transaction = { before = snapshot(s), undo_count = #s.undo, redo = vim.deepcopy(s.redo), repeat_before = s.repeat_change }
  local count = vim.v.count1
  transaction.insertion = { axis = axis, after = after, count = count }
  shift(s, axis, 1, after, count)
  edit(s)
  s.edit.transaction = transaction
end

local function case_cells(s, operation, bounds)
  clear_selection(s)
  frame(s).row, frame(s).col = area_origin(bounds)
  mutate_area(s, bounds, function(cell)
    local text = text_value(cell)
    if operation == 'lower' then text = vim.fn.tolower(text)
    elseif operation == 'upper' then text = vim.fn.toupper(text)
    else
      local chars = vim.fn.split(text, '\\zs')
      for index, char in ipairs(chars) do chars[index] = char == vim.fn.tolower(char) and vim.fn.toupper(char) or vim.fn.tolower(char) end
      text = table.concat(chars)
    end
    return with_text(cell, text)
  end, true)
  s.repeat_change = { kind = 'case', operation = operation, dimensions = shape(bounds) }
end

grid_operator = function(s, operation, register, bounds, linewise, replacement_text, motion)
  if operation == 'cancel' then clear_selection(s); render(s); return end
  if s.edit then finish_edit(s) end
  bounds = bounds or area(s, vim.v.count1)
  linewise = linewise or (s.selection and s.selection.kind == 'rows')
  if operation:sub(-5) == '_rows' then
    operation, linewise = operation:sub(1, 1), true
    bounds[2], bounds[4] = 1, select(2, model.extent(node(s)))
  end
  register = register or vim.v.register
  if operation == 'upper' or operation == 'lower' or operation == 'toggle' then case_cells(s, operation, bounds); return end
  if operation == 'y' then copy_cell(s, false, register, bounds, linewise); return end
  local block = model.block(node(s), bounds)
  block.linewise = linewise or false
  if next(block.cells) then registers.write(block, register, true) end
  clear_selection(s)
  local f = frame(s)
  f.row, f.col = area_origin(bounds)
  if linewise and operation == 'd' then
    local count = bounds[3] - bounds[1] + 1
    shift(s, 1, -1, false, count)
    local rows = model.extent(node(s))
    f.row = math.min(f.row, rows)
    render(s)
    s.repeat_change = { kind = 'rows', count = count, register = register }
  elseif operation == 'c' then
    local transaction = { before = snapshot(s), undo_count = #s.undo, redo = vim.deepcopy(s.redo), repeat_before = s.repeat_change }
    change(s, function()
      local current = model.fill(node(s), bounds, function(cell) return with_text(cell, '') end, true)
      if replacement_text ~= nil then current = model.set(current, { { f.row, f.col } }, with_text(model.cell(current, f.row, f.col), replacement_text)) end
      s.root = model.set(s.root, f.path, current)
    end)
    s.repeat_change = { kind = 'change', dimensions = shape(bounds), register = register, value = replacement_text or '', motion = motion, linewise = linewise }
    if replacement_text == nil then
      edit(s)
      s.edit.transaction, s.edit.change_register, s.edit.change_area, s.edit.change_motion = transaction, register, shape(bounds), motion
      s.edit.change_rows = linewise
    end
  else
    clear_cells(s, bounds)
    s.repeat_change = { kind = 'operator', operation = operation, register = register, dimensions = shape(bounds) }
  end
end

local function occupied(s, direction, count)
  local f, positions, current = frame(s), {}, node(s)
  local cells = current and (current.kind == 'sheet' and current.cells or { ['1:1'] = current }) or {}
  for key in pairs(cells) do
    local row, col = model.position(key)
    if (direction > 0 and (row > f.row or (row == f.row and col > f.col)))
      or (direction < 0 and (row < f.row or (row == f.row and col < f.col))) then positions[#positions + 1] = { row, col } end
  end
  table.sort(positions, function(a, b)
    if a[1] == b[1] then return direction * a[2] < direction * b[2] end
    return direction * a[1] < direction * b[1]
  end)
  local pos = positions[math.min(count, #positions)]
  if pos then move(s, pos[1] - f.row, pos[2] - f.col, 1) end
end

local function grid_motion(s, key, count, counted)
  local f = frame(s)
  local deltas = { h = { 0, -1 }, j = { 1, 0 }, k = { -1, 0 }, l = { 0, 1 },
    ['<Left>'] = { 0, -1 }, ['<Down>'] = { 1, 0 }, ['<Up>'] = { -1, 0 }, ['<Right>'] = { 0, 1 } }
  if deltas[key] then move(s, deltas[key][1], deltas[key][2], count)
  elseif key == 'w' or key == 'e' or key == 'b' then occupied(s, key == 'b' and -1 or 1, count)
  elseif key == 'gg' then move(s, (counted and count or 1) - f.row, 0, 1)
  elseif key == 'G' then move(s, (counted and count or model.extent(node(s))) - f.row, 0, 1)
  elseif key == '0' or key == '^' then move(s, 0, 1 - f.col, 1)
  elseif key == '$' then move(s, 0, select(2, model.extent(node(s))) - f.col, 1) end
end

operator_motion = function(s, action, replacement_text, count)
  action = vim.deepcopy(action)
  if count and count > 0 then action.count, action.counted = count, true end
  local f, bounds, linewise = frame(s), nil, false
  local row, col = f.row, f.col
  if action.motion == action.operator then bounds = area(s, action.count)
  else
    grid_motion(s, action.motion, action.count, action.counted)
    bounds = { math.min(row, f.row), math.min(col, f.col), math.max(row, f.row), math.max(col, f.col) }
    linewise = action.motion == 'j' or action.motion == 'k' or action.motion == '<Down>' or action.motion == '<Up>' or action.motion == 'gg' or action.motion == 'G'
    if linewise then bounds[2], bounds[4] = 1, select(2, model.extent(node(s)))
    elseif action.motion == 'w' or action.motion == 'b' or action.motion == 'e' then
      local first, last = { row, col }, { f.row, f.col }
      if first[1] > last[1] or (first[1] == last[1] and first[2] > last[2]) then first, last = last, first end
      local cols = math.max(col, f.col, select(2, model.extent(node(s))))
      if action.motion ~= 'e' and (row ~= f.row or col ~= f.col) then
        if last[2] > 1 then last[2] = last[2] - 1 else last[1], last[2] = last[1] - 1, cols end
      end
      if first[1] == last[1] then bounds = { first[1], first[2], last[1], last[2] }
      else bounds = { first[1], 1, last[1], cols, linear = true, first_col = first[2], last_col = last[2] } end
    elseif row == f.row then
      if (action.motion == 'l' or action.motion == '<Right>') and f.col > col then bounds[4] = bounds[4] - 1
      elseif action.motion == 'h' or action.motion == '<Left>' or action.motion == '0' or action.motion == '^' then
        if f.col == col then return end
        bounds[4] = bounds[4] - 1
      end
    end
  end
  grid_operator(s, action.operation, action.register, bounds, linewise, replacement_text, action.operation == 'c' and action or nil)
  if action.operation ~= 'y' and action.operation ~= 'c' then s.repeat_change = { kind = 'motion', action = action } end
end

local function delete_columns(s, count, register)
  clear_selection(s)
  local f, rows = frame(s), model.extent(node(s))
  local block = model.block(node(s), { 1, f.col, rows, math.min(1000000000, f.col + count - 1) })
  block.columnwise = true
  if next(block.cells) then registers.write(block, register, true) end
  shift(s, 2, -1, false, count)
  s.repeat_change = { kind = 'columns', count = count, register = register }
end

local function native_cell_edit(s, key, append)
  local count = vim.v.count1
  edit(s, append, true)
  s.edit.entry_append = append
  local lines = api.nvim_buf_get_lines(s.edit.buf, 0, -1, false)
  api.nvim_win_set_cursor(s.edit.win, append and { #lines, 0 } or { 1, 0 })
  api.nvim_feedkeys(count .. key, 'ni', false)
end

local function search_cells(s, direction, count, prompt)
  local pattern = vim.fn.getreg('/')
  if prompt then
    local ok, entered = pcall(vim.fn.input, { prompt = '/', cancelreturn = '\027' })
    if not ok or entered == '\027' then return end
    if entered ~= '' then pattern = entered; vim.fn.setreg('/', pattern) end
  end
  if pattern == '' then return end
  local insensitive = vim.o.ignorecase and not (vim.o.smartcase and pattern:find('%u'))
  local ok, matcher = pcall(vim.regex, (insensitive and '\\c' or '') .. pattern)
  if not ok then report(matcher); return end
  local f, current, matches = frame(s), node(s), {}
  local cells = current and (current.kind == 'sheet' and current.cells or { ['1:1'] = current }) or {}
  local value = formula_values(s, current)
  for key, cell in pairs(cells) do
    local row, col = model.position(key)
    if matcher:match_str(text_value(cell)) or matcher:match_str(value(row, col) or '') then matches[#matches + 1] = { row, col } end
  end
  table.sort(matches, function(a, b) return a[1] == b[1] and a[2] < b[2] or a[1] < b[1] end)
  if #matches == 0 then vim.notify('No matching cells', vim.log.levels.INFO, { title = 'Sheet Search' }); return end
  local target
  if direction > 0 then
    for index, pos in ipairs(matches) do if pos[1] > f.row or (pos[1] == f.row and pos[2] > f.col) then target = index; break end end
    if not vim.o.wrapscan and (not target or target + count - 1 > #matches) then return end
    target = ((target or 1) + count - 2) % #matches + 1
  else
    for index = #matches, 1, -1 do local pos = matches[index]; if pos[1] < f.row or (pos[1] == f.row and pos[2] < f.col) then target = index; break end end
    if not vim.o.wrapscan and (not target or target - count + 1 < 1) then return end
    target = ((target or #matches) - count) % #matches + 1
  end
  move(s, matches[target][1] - f.row, matches[target][2] - f.col, 1)
end

replay_change = function(s, action, count)
  local amount = count > 0 and count or action.count
  if action.kind == 'replace' then replacement(s, at_selection(s, action.dimensions, count), action.value)
  elseif action.kind == 'clear' then clear_cells(s, at_selection(s, action.dimensions, count))
  elseif action.kind == 'cut' then copy_cell(s, true, action.register, at_selection(s, action.dimensions, count))
  elseif action.kind == 'operator' then grid_operator(s, action.operation, action.register, at_selection(s, action.dimensions, count))
  elseif action.kind == 'paste' then
    local destination = action.destination and at_selection(s, action.destination)
    paste_cells(s, action.register, action.preserve, action.block, amount, destination, action.destination_kind)
  elseif action.kind == 'case' then case_cells(s, action.operation, at_selection(s, action.dimensions, count))
  elseif action.kind == 'rows' then delete_rows(s, amount, action.register)
  elseif action.kind == 'columns' then delete_columns(s, amount, action.register)
  elseif action.kind == 'backspace' then
    local f = frame(s)
    if f.col > 1 then copy_cell(s, true, action.register, { f.row, math.max(1, f.col - amount), f.row, f.col - 1 }) end
  elseif action.kind == 'tail' then
    local f, cols = frame(s), select(2, model.extent(node(s)))
    grid_operator(s, action.operation, action.register, { f.row, f.col, math.min(1000000000, f.row + amount - 1), math.max(f.col, cols) }, false, action.value)
  elseif action.kind == 'insert' then repeat_insert(s, action.axis, action.after, amount, action.value)
  elseif action.kind == 'motion' then operator_motion(s, action.action, nil, count)
  elseif action.kind == 'change' then
    if action.motion then operator_motion(s, action.motion, action.value, count)
    else
      local bounds = at_selection(s, action.dimensions, count)
      if action.linewise then bounds[2], bounds[4] = 1, select(2, model.extent(node(s))) end
      grid_operator(s, 'c', action.register, bounds, action.linewise, action.value)
    end
  elseif action.kind == 'native' then
    edit(s, false, true)
    s.edit.entry_append = action.append
    local lines = api.nvim_buf_get_lines(s.edit.buf, 0, -1, false)
    api.nvim_win_set_cursor(s.edit.win, action.append and { #lines, 0 } or { 1, 0 })
    vim.cmd.normal({ bang = true, args = { (count > 0 and tostring(count) or '') .. '.' } })
    finish_edit(s)
  end
end

function M.save(s, path, force)
  s = s or sessions[api.nvim_get_current_buf()]
  assert(s, 'No active sheet')
  local persistent = s.edit and s.edit.persistent
  if s.edit and not persistent then finish_edit(s) end
  local root = projected_root(s, persistent and s.edit)
  if path and (vim.startswith(path, 'recursive-vim://') or vim.startswith(path, 'recursive-vim-edit://')) then path = nil end
  path = path or s.path
  if not path then
    vim.notify('Use :w filename.sheet to save this sheet.', vim.log.levels.WARN, { title = 'Save Sheet' })
    return false
  end
  path = vim.fn.fnamemodify(path, ':p')
  local baseline = path == s.path and s.baseline or nil
  local written = storage.write(path, root, baseline, force)
  if persistent then sync_edit(s) end
  s.baseline = written
  s.path, s.saved = path, vim.deepcopy(s.root)
  for _, current in pairs({ s.edit, s.paused }) do
    if current.persistent then savepoint(s, current) end
  end
  vim.bo[s.buf].modified = false
  if s.paused and api.nvim_buf_is_valid(s.paused.buf) then vim.bo[s.paused.buf].modified = false end
  if s.edit then
    vim.bo[s.edit.buf].modified = false
    if api.nvim_win_is_valid(s.edit.win) and api.nvim_win_get_buf(s.edit.win) == s.edit.buf then
      update_status(s, s.edit.win, api.nvim_get_mode().mode:sub(1, 1) == 'i' and 'insert' or 'normal')
    end
  end
  api.nvim_buf_set_name(s.buf, path)
  render(s)
  return true
end

local function help(s)
  local lines = {
    'Recursive Vim', '',
    'Arrows          Move between cells; counts supported',
    'hjkl            Move through text in a focused cell',
    'w / b / e       Move between populated cells in the grid',
    '/ / n / N       Search cell contents / next / previous',
    'i / a           Edit / append text, or rename a sheet',
    'I / A / R       Insert first / append last / replace cell text',
    'r + character   Replace cell values or selected sheet names',
    'v / Ctrl-v / V  Select a cell rectangle / full rows',
    'y / d / c       Yank / delete / change the selected range',
    'cc / C / D / Y  Change cell / change, delete or yank row tail',
    '~ / gu / gU     Change case in cell text or sheet names',
    '.               Repeat the last cell change; counts supported',
    '=               Enter a formula; grid shows its result',
    'o / O           Add a text line below / above, then edit',
    'Esc / jj        Normal mode in focused text; finish inline edit',
    'Ctrl-q          Cancel the active edit',
    'Enter           Focus a cell or open a nested sheet',
    's               Focus text; toggle text / grid inside the cell',
    'S / Esc in grid Return to the parent sheet (S also in text)',
    ':q / :qa        Leave the current cell / quit Neovim',
    config.mappings.row .. ' / ' .. config.mappings.column .. '           Insert row below / column right',
    '[r / [c         Insert row / column before selection',
    'dd              Delete text line or sheet row; counts supported',
    'dr / dc         Delete sheet row / column',
    'x               Cut selected cell; p pastes it',
    'Delete          Clear selected cell',
    'yy / p          Copy / paste a cell, including its sheet',
    'u / Ctrl-r      Undo / redo document changes',
    'gg / G / 0 / $  First/last populated row or column',
    'Ctrl-d / Ctrl-u Half-page down / up',
    ':w / Ctrl-s     Save; :w filename.sheet chooses a file',
    ':q / :wq        Close / save and close', '',
    'Empty navigation is temporary. Writing a second position',
    'inside a focused text cell makes it a nested sheet.',
    'Sheet names use a distinct text color.', '', 'Esc or q closes help.',
  }
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local win = open_window(s, buf, { relative = 'editor', style = 'minimal', border = 'single',
    row = 1, col = 1, width = math.max(1, math.min(62, vim.o.columns - 4)), height = math.max(1, math.min(#lines, vim.o.lines - 5)), title = ' Editor Help ' })
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = 'wipe'
  vim.wo[win].wrap = true
  for _, key in ipairs({ '<Esc>', 'q' }) do vim.keymap.set('n', key, function() api.nvim_win_close(win, true); render(s) end, { buffer = buf }) end
end

local function bindings(s)
  local function map(keys, fn, desc)
    vim.keymap.set('n', keys, guarded(function() s.win = api.nvim_get_current_win(); fn() end), { buffer = s.buf, silent = true, desc = desc })
  end
  for _, motion in ipairs({ { 'h', '<Left>', 0, -1 }, { 'j', '<Down>', 1, 0 }, { 'k', '<Up>', -1, 0 }, { 'l', '<Right>', 0, 1 } }) do
    for index = 1, 2 do map(motion[index], function() move(s, motion[3], motion[4], vim.v.count1) end, 'Move between cells') end
  end
  map('i', function() native_cell_edit(s, 'i') end, 'Edit cell or sheet name')
  map('a', function() native_cell_edit(s, 'A', true) end, 'Append to cell or sheet name')
  map('I', function() native_cell_edit(s, 'i') end, 'Insert at the start of the cell')
  map('A', function() native_cell_edit(s, 'A', true) end, 'Append at the end of the cell')
  map('R', function() native_cell_edit(s, 'R') end, 'Replace text in the cell')
  map('r', function() replace_cells(s) end, 'Replace selected cell values with a character')
  map('v', function() select_cells(s, 'block') end, 'Select a rectangle of cells')
  map('<C-v>', function() select_cells(s, 'block') end, 'Select a rectangle of cells')
  map('V', function() select_cells(s, 'rows') end, 'Select entire sheet rows')
  map('gv', function()
    local previous = frame(s).last_selection
    if previous then
      clear_selection(s)
      select_cells(s, previous.kind)
      s.selection.row, s.selection.col = previous.row, previous.col
      frame(s).row, frame(s).col = previous.last_row, previous.last_col
      render(s)
    end
  end, 'Reselect the previous cell range')
  map('s', function() toggle_view(s) end, 'Toggle text and sheet navigation')
  map('S', function() parent_sheet(s) end, 'Move up one nesting level')
  map('<CR>', function() enter(s) end, 'Focus selected cell')
  map('<Esc>', function() leave(s) end, 'Return to parent sheet')
  map('o', function()
    if s.selection then
      local f, anchor = frame(s), s.selection
      f.row, anchor.row, f.col, anchor.col = anchor.row, f.row, anchor.col, f.col
      render(s)
    else open_line(s, 'o') end
  end, 'Open text line below or swap selection corners')
  map('O', function()
    if s.selection then
      local f, anchor = frame(s), s.selection
      f.col, anchor.col = anchor.col, f.col
      render(s)
    else open_line(s, 'O') end
  end, 'Open text line above or swap selected columns')
  map(config.mappings.row, function() insert(s, 1, true) end, 'Insert row below')
  map(config.mappings.column, function() insert(s, 2, true) end, 'Insert column right')
  map('[r', function() insert(s, 1, false) end, 'Insert row before')
  map('[c', function() insert(s, 2, false) end, 'Insert column before')
  map('dr', function() delete_rows(s, vim.v.count1, vim.v.register) end, 'Delete row')
  map('dd', function() delete_rows(s, vim.v.count1, vim.v.register) end, 'Delete text line or sheet row')
  local deletion
  map('<Plug>(recursive-vim-delete-rows)', function()
    local operation = deletion
    deletion = nil
    delete_rows(s, operation.count, operation.register)
  end, 'Complete counted row deletion')
  vim.keymap.set('o', 'd', function()
    if vim.v.operator ~= 'd' then return 'd' end
    deletion = { count = vim.v.count1, register = vim.v.register }
    return '<Esc><Plug>(recursive-vim-delete-rows)'
  end, { buffer = s.buf, expr = true, desc = 'Repeat row deletion with native counts' })
  map('dc', function() delete_columns(s, vim.v.count1, vim.v.register) end, 'Delete column')
  map('x', function() copy_cell(s, true) end, 'Cut selected cell')
  map('X', function()
    local f = frame(s)
    local count, register = vim.v.count1, vim.v.register
    if f.col > 1 then
      copy_cell(s, true, register, { f.row, math.max(1, f.col - count), f.row, f.col - 1 })
      s.repeat_change = { kind = 'backspace', count = count, register = register }
    end
  end, 'Cut cells before the selection')
  map('<Del>', function() clear_cells(s, area(s, vim.v.count1)) end, 'Clear selected cells')
  map('yy', function() copy_cell(s) end, 'Copy selected cell')
  map('p', function() paste_cells(s) end, 'Paste copied cells')
  map('P', function() paste_cells(s, vim.v.register, true) end, 'Paste cells and preserve the register')
  map('cc', function() grid_operator(s, 'c') end, 'Change cell contents or sheet name')
  map('=', function()
    if selected(s) and selected(s).kind == 'sheet' then
      vim.notify('Open this sheet to enter a formula in one of its cells.', vim.log.levels.INFO, { title = 'Cell Formula' })
      return
    end
    grid_operator(s, 'c')
    api.nvim_feedkeys('=', 'ni', false)
  end, 'Enter a formula')
  map('/', function() search_cells(s, 1, vim.v.count1, true) end, 'Search cell contents')
  map('n', function() search_cells(s, 1, vim.v.count1) end, 'Find the next matching cell')
  map('N', function() search_cells(s, -1, vim.v.count1) end, 'Find the previous matching cell')
  for key, operation in pairs({ D = 'd', C = 'c', Y = 'y' }) do
    map(key, function()
      local f, cols = frame(s), select(2, model.extent(node(s)))
      local count, register = vim.v.count1, vim.v.register
      grid_operator(s, operation, register, { f.row, f.col, math.min(1000000000, f.row + count - 1), math.max(f.col, cols) })
      local action = { kind = 'tail', operation = operation, count = count, register = register }
      if operation == 'c' and s.edit then s.edit.change_tail = action
      elseif operation ~= 'y' then s.repeat_change = action end
    end, 'Operate through the last populated column')
  end
  map('.', function()
    local action = s.repeat_change
    if action then replay_change(s, action, vim.v.count); s.repeat_change = action end
  end, 'Repeat the last cell change')
  for key, operation in pairs({ ['~'] = 'toggle', guu = 'lower', gUU = 'upper', ['g~~'] = 'toggle' }) do
    map(key, function() case_cells(s, operation, area(s, vim.v.count1)) end, 'Change case in cell values')
  end
  local pending
  map('<Plug>(recursive-vim-range-operator)', function()
    local action = pending
    pending = nil
    operator_motion(s, action)
  end, 'Complete a cell operator motion')
  for _, motion in ipairs({ 'h', 'j', 'k', 'l', '<Left>', '<Down>', '<Up>', '<Right>', 'w', 'b', 'e', 'gg', 'G', '0', '^', '$', 'y', 'c' }) do
    vim.keymap.set('o', motion, function()
      local operator = vim.v.operator
      local operation = ({ d = 'd', y = 'y', c = 'c', gU = 'upper', gu = 'lower', ['g~'] = 'toggle' })[operator]
      if not operation then return motion end
      pending = { operator = operator, operation = operation, motion = motion, count = vim.v.count1, counted = vim.v.count > 0, register = vim.v.register }
      return '<Esc><Plug>(recursive-vim-range-operator)'
    end, { buffer = s.buf, expr = true, desc = 'Operate on a range of cells' })
  end
  for _, motion in ipairs({ 'w', 'b', 'e', '^' }) do
    map(motion, function() grid_motion(s, motion, vim.v.count1, vim.v.count > 0) end, 'Move between populated cells')
  end
  map('u', function() history(s, 'undo', 'redo') end, 'Undo document change')
  map('<C-r>', function() history(s, 'redo', 'undo') end, 'Redo document change')
  map('gg', function() frame(s).row = math.max(1, vim.v.count); render(s) end, 'Go to first or counted row')
  map('G', function() frame(s).row = vim.v.count > 0 and vim.v.count or model.extent(node(s)); render(s) end, 'Go to last or counted row')
  map('0', function() frame(s).col = 1; render(s) end, 'Go to first column')
  map('$', function() local _, cols = model.extent(node(s)); frame(s).col = cols; render(s) end, 'Go to last populated column')
  map('<C-d>', function() move(s, math.max(1, math.floor(api.nvim_win_get_height(s.win) / 2)), 0, vim.v.count1) end, 'Move half page down')
  map('<C-u>', function() move(s, -math.max(1, math.floor(api.nvim_win_get_height(s.win) / 2)), 0, vim.v.count1) end, 'Move half page up')
  map('<C-s>', function() M.save(s) end, 'Save sheet')
  map('?', function() help(s) end, 'Show editor help')
end

function M.open(path, buf)
  local win = api.nvim_get_current_win()
  local original_options = vim.deepcopy(window_states[win] or capture_window(win))
  path = path and path ~= '' and vim.fn.fnamemodify(path, ':p') or nil
  for _, s in pairs(sessions) do
    if path and s.path == path and api.nvim_buf_is_valid(s.buf) then
      if s.edit and s.edit.persistent then
        api.nvim_set_current_buf(s.edit.buf)
        return s
      end
      if s.edit then finish_edit(s) end
      api.nvim_set_current_buf(s.buf)
      window_states[win], s.win = original_options, win
      render(s)
      focus_text(s)
      return s
    end
  end
  local root, baseline = model.sheet(), nil
  if path then root, baseline = storage.read(path) end
  if not buf and path then
    for _, candidate in ipairs(api.nvim_list_bufs()) do
      if api.nvim_buf_get_name(candidate) == path then buf = candidate; break end
    end
  end
  assert(not buf or not vim.bo[buf].modified, 'Save source edits before opening this file as a sheet')
  buf = buf or api.nvim_create_buf(true, false)
  local s = { buf = buf, win = api.nvim_get_current_win(), root = root, saved = vim.deepcopy(root),
    path = path, baseline = baseline, frames = { { path = {}, row = 1, col = 1, top = 1, left = 1 } }, undo = {}, redo = {} }
  sessions[buf] = s
  if not path or api.nvim_buf_get_name(buf) ~= path then api.nvim_buf_set_name(buf, path or ('recursive-vim://new/' .. buf)) end
  vim.bo[buf].buftype = 'acwrite'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = 'recursive-vim'
  api.nvim_set_current_buf(buf)
  window_states[win] = original_options
  bindings(s)
  api.nvim_create_autocmd('BufWriteCmd', { buffer = buf, callback = write_handler(s) })
  api.nvim_create_autocmd('BufReadCmd', { buffer = buf, callback = guarded(function(event) reload(s, event.match) end) })
  api.nvim_create_autocmd({ 'CursorMoved', 'ModeChanged' }, { buffer = buf, callback = function()
    if not s.edit and not s.scalar and api.nvim_get_mode().mode == 'n' then render(s) end
  end })
  api.nvim_create_autocmd({ 'BufWinEnter', 'WinEnter' }, { buffer = buf, callback = function()
    if s.opening_window then return end
    local entered = api.nvim_get_current_win()
    if not window_states[entered] and entered ~= s.win and api.nvim_win_is_valid(s.win) then
      window_states[entered] = vim.deepcopy(window_states[s.win])
    end
    s.win = entered
    render(s)
    focus_text(s)
  end })
  api.nvim_create_autocmd('BufWinLeave', { buffer = buf, callback = function() restore_window(api.nvim_get_current_win()) end })
  api.nvim_create_autocmd('BufWipeout', { buffer = buf, callback = function() clear_paused(s); sessions[buf] = nil end })
  render(s)
  return s
end

function M.setup(options)
  config = vim.tbl_deep_extend('force', config, options or {})
  assert(type(config.column_width) == 'number' and config.column_width >= 3, 'Column width must be at least three')
  for name, group in pairs({ RecursiveVimHeader = 'Comment', RecursiveVimSheet = 'Directory', RecursiveVimSelected = 'CursorLine', RecursiveVimVisual = 'Visual' }) do
    api.nvim_set_hl(0, name, { link = group, default = true })
  end
  api.nvim_create_user_command('Sheet', guarded(function(args) M.open(args.fargs[1]) end), { nargs = '?', complete = 'file', desc = 'Open recursive sheet' })
  vim.keymap.set('c', '<CR>', function()
    expand_sheet_command(true)
    return '<CR>'
  end, { expr = true, desc = 'Expand sheet command' })
end

api.nvim_create_autocmd('CmdlineChanged', { callback = function() expand_sheet_command(false) end })
api.nvim_create_autocmd('CmdlineLeave', { pattern = ':', callback = function()
  if vim.v.event.abort then return end
  local ok, command = pcall(api.nvim_parse_cmd, vim.fn.getcmdline(), {})
  if not ok or command.cmd ~= 'quit' or (command.count or 0) > 0 or (command.range and #command.range > 0)
    or (command.nextcmd and command.nextcmd ~= '') then return end
  local buf = api.nvim_get_current_buf()
  for _, s in pairs(sessions) do
    local inline = s.edit and s.edit.buf == buf and not s.edit.persistent
    if inline or (#s.frames > 1 and (s.buf == buf or (s.edit and s.edit.buf == buf))) then
      vim.cmd('let v:event.abort = v:true')
      clear_selection(s)
      if inline then finish_edit(s) else leave(s) end
      return
    end
  end
end })
api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile', 'BufWinEnter', 'BufWritePost' }, { pattern = '*.sheet', callback = function(event)
  if sessions[event.buf] or vim.bo[event.buf].modified or api.nvim_win_get_buf(0) ~= event.buf or vim.fn.win_gettype() == 'autocmd' then return end
  if event.event == 'BufReadPost' or event.event == 'BufWritePost' then vim.b[event.buf].recursive_vim_load_error = nil end
  if vim.b[event.buf].recursive_vim_load_error then return end
  local ok, err = pcall(M.open, api.nvim_buf_get_name(event.buf), event.buf)
  if not ok then
    vim.b[event.buf].recursive_vim_load_error = true
    report(err)
  end
end })
api.nvim_create_autocmd({ 'VimResized', 'WinResized' }, { callback = function()
  for _, s in pairs(sessions) do render(s) end
end })

return M
