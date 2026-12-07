local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(project)
local api = vim.api
local editor, model, storage = require('recursive_vim'), require('recursive_vim.model'), require('recursive_vim.storage')
editor.setup()
local function keys(value) api.nvim_feedkeys(api.nvim_replace_termcodes(value, true, false, true), 'xt', false) end
local function equal(a, b, message) assert(vim.deep_equal(a, b), message .. '\n' .. vim.inspect(a) .. '\n' .. vim.inspect(b)) end
local files = {}
local function open(root)
  local path = vim.fn.tempname() .. '.sheet'
  files[#files + 1] = path
  storage.write(path, root)
  return editor.open(path), path
end
local function rectangle(rows, cols)
  local root = model.sheet()
  for row = 1, rows do for col = 1, cols do root.cells[model.key(row, col)] = model.text(model.label(row, col)) end end
  return root
end
local ok, err = xpcall(function()
  for _, pair in ipairs({ { 'a', 'b' }, { '', 'target' }, { 'same', 'different' }, { 'μ', '字' } }) do
    for _, operation in ipairs({ 'Aa<Esc>', 'ix<Esc>', 'Rxy<Esc>', '3I!<Esc>', 'ccnew<Esc>' }) do
      local source, target = api.nvim_create_buf(true, false), api.nvim_create_buf(true, false)
      api.nvim_buf_set_lines(source, 0, -1, false, { pair[1] })
      api.nvim_buf_set_lines(target, 0, -1, false, { pair[2] })
      api.nvim_set_current_buf(source)
      keys(operation)
      api.nvim_set_current_buf(target)
      keys('0.')
      local expected = table.concat(api.nvim_buf_get_lines(target, 0, -1, false), '\n')
      local root = model.sheet()
      root.cells['1:1'], root.cells['2:1'] = model.text(pair[1]), model.text(pair[2])
      local s = open(root)
      keys(operation .. 'j.')
      equal(model.cell(s.root, 2, 1), model.text(expected), 'Grid edit repeat retains native editing intent')
    end
  end
  for _, operation in ipairs({ 'cnew<Esc>', '"ap', '"aP' }) do
    local s = open(rectangle(7, 5))
    vim.fn.setreg('a', 'pasted', 'v')
    keys('v2lj' .. operation .. '3j.')
    for row = 4, 5 do for col = 1, 3 do
      if row == 4 and col == 1 then assert(model.cell(s.root, row, col), 'Repeat writes its origin')
      else assert(not model.cell(s.root, row, col), 'Repeat clears the full original destination footprint') end
    end end
    assert(model.cell(s.root, 4, 4).text == 'D4', 'Repeat preserves cells outside its footprint')
  end
  for _, placement in ipairs({ 'p', 'P' }) do
    local root = rectangle(8, 3)
    local s = open(root)
    keys('dd' .. placement .. '2j.')
    local actual = vim.deepcopy(s.root)
    s = open(root)
    keys('dd' .. placement .. '2j' .. placement)
    equal(actual, s.root, 'Structural paste repeat retains before/after placement')
  end
  for _, operation in ipairs({ 'X', 'D', 'Ctail<Esc>' }) do
    local root = rectangle(4, 7)
    local s = open(root)
    keys('4l' .. operation .. 'j0ll.')
    local actual = vim.deepcopy(s.root)
    s = open(root)
    keys('4l' .. operation .. 'j0ll' .. operation)
    equal(actual, s.root, 'Repeat retains backward-delete and row-tail intent at a different column')
  end
  for _, width in ipairs({ 2, 4, 7 }) do
    for _, command in ipairs({ 'dw', 'de', 'cwnew<Esc>', 'gUw' }) do
      local root = rectangle(4, width)
      if command == 'gUw' then for _, cell in pairs(root.cells) do cell.text = cell.text:lower() end end
      local s = open(root)
      keys('$' .. command)
      for key, cell in pairs(root.cells) do
        local row, col = model.position(key)
        if not (row == 1 and col == width) and not (command == 'de' and row == 2 and col == 1) then
          equal(s.root.cells[key], cell, 'Word operator never changes cells outside its linear motion path')
        end
      end
    end
    local s = open(rectangle(3, width))
    keys('jyb')
    assert(vim.fn.getreg('"'):find(model.label(1, width), 1, true), 'Backward cross-row yank starts at its motion destination')
  end
  for _, label in ipairs({ 'Same', 'μ', 'Quoted value' }) do
    local root, nested = model.sheet(), model.sheet(label)
    nested.cells['1:1'] = model.text('child')
    root.cells['1:1'], root.cells['2:1'] = nested, model.text(label)
    local s = open(root)
    keys('"ayyj<CR>0"ay$Sj"ap')
    equal(model.cell(s.root, 3, 1), model.text(label), 'A native yank replaces rich register provenance even with identical bytes')
  end
  for _, value in ipairs({ '"literal', '"literal"', 'plain' }) do
    local s = open(model.sheet())
    vim.fn.setreg('a', value, 'v')
    keys('"ap')
    equal(model.cell(s.root, 1, 1), model.text(value), 'Plain native register text preserves quotes')
  end
  local quoted = open(rectangle(2, 2))
  vim.fn.setreg('a', '"say ""yes"""\t"two\nlines"\nplain\tend', 'v')
  keys('"ap')
  equal(model.cell(quoted.root, 1, 1), model.text('say "yes"'), 'Structured clipboard escaping retains literal quotes')
  equal(model.cell(quoted.root, 1, 2), model.text('two\nlines'), 'Structured multiline fields retain their cell identity')
  local before = vim.deepcopy(quoted.root)
  vim.fn.setreg('a', '"unterminated\tfield', 'v')
  keys('"ap')
  equal(quoted.root, before, 'Malformed structured clipboard text never changes destination data')
  for _, operation in ipairs({ 'Cnew<Esc>', 'Rnew<Esc>', 'Snew<Esc>', 'D', 'Y' }) do
    local s = open(rectangle(5, 4))
    keys('vlj' .. operation)
    assert(not s.selection, 'Common visual variants consume the selected range')
    if operation == 'D' then assert(model.cell(s.root, 1, 1).text == 'A3', 'Visual D acts on selected rows')
    elseif operation ~= 'Y' then
      assert(not model.cell(s.root, 2, 1), 'Visual change variants clear the earlier selected row too')
    end
  end
  local root = model.sheet()
  root.cells['1:1'] = rectangle(3, 3)
  local s, path = open(root)
  keys('<CR>vl:q<CR>')
  assert(#s.frames == 1 and not s.selection, 'Quit leaves a selected recursive frame immediately')
  keys('<CR>vl')
  storage.write(path, rectangle(2, 2), nil, true)
  keys(':edit!<CR>')
  assert(not s.selection, 'Reload invalidates selection before document/frame replacement')
  print('Native replay, operation footprints, register provenance and selection lifecycle invariants pass')
end, debug.traceback)
for _, path in ipairs(files) do vim.fn.delete(path) end
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
vim.cmd('qa!')
