local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(project)
local api = vim.api
local editor = require('recursive_vim')
editor.setup()
local function keys(value) api.nvim_feedkeys(api.nvim_replace_termcodes(value, true, false, true), 'xt', false) end
local function equal(actual, expected, message) assert(vim.deep_equal(actual, expected), message .. '\n' .. vim.inspect(actual)) end
local ok, err = xpcall(function()
  local s = editor.open()
  keys('ifirst label<Esc>lisecond label<Esc>')
  local root, history = vim.deepcopy(s.root), #s.undo
  for _, motion in ipairs({ 'ge', '{', '}' }) do
    local selected = { s.frames[#s.frames].row, s.frames[#s.frames].col }
    local cursor = api.nvim_win_get_cursor(0)
    keys(motion)
    api.nvim_exec_autocmds('CursorMoved', { buffer = s.buf })
    equal(api.nvim_win_get_cursor(0), cursor, 'Native buffer motions cannot displace the normal grid cursor from its selected cell')
    equal({ s.frames[#s.frames].row, s.frames[#s.frames].col }, selected, 'Unmapped text motions preserve the logical cell selection')
    equal(s.root, root, 'Grid cursor alignment never changes cell data')
    equal(#s.undo, history, 'Grid cursor alignment never changes document history')
  end
  keys('b'); equal(s.frames[1].col, 1, 'Grid b moves to the previous populated cell')
  keys('w'); equal(s.frames[1].col, 2, 'Grid w moves to the next populated cell')
  keys('v0')
  assert(s.selection and s.frames[1].col == 1, 'Grid visual selections follow logical cell movement')
  keys('<Esc>')
  equal(api.nvim_win_get_cursor(0), { s.layout.row + 1, s.layout.col }, 'Leaving cell selection retains cursor alignment')
  keys('h')
  equal(s.frames[1].col, 1, 'Mapped grid navigation still changes selection')
  keys('s$')
  local before = api.nvim_win_get_cursor(0)
  keys('b')
  assert(api.nvim_win_get_cursor(0)[2] < before[2], 'Fullscreen text b remains native word motion')
  keys('vll')
  assert(api.nvim_get_mode().mode == 'v', 'Native visual movement remains available inside text')
  keys('<Esc>S')
  equal(#s.frames, 1, 'Cell parent navigation remains available after native text motions')
  local model, storage = require('recursive_vim.model'), require('recursive_vim.storage')
  for _, text in ipairs({ '# Heading\nBody paragraph', 'Short\r\nBody paragraph', '\nBody paragraph', '界界界界界界界界界界界界\nBody paragraph' }) do
    local path, document = vim.fn.tempname() .. '.sheet', model.sheet()
    document.cells['1:1'] = model.text(text)
    storage.write(path, document)
    local multiline = editor.open(path)
    local preview = api.nvim_buf_get_lines(multiline.buf, 1, 2, false)[1]
    assert(not preview:find('Body', 1, true), 'Grid previews never append later logical lines')
    local first = text:match('^[^\r\n]*')
    if vim.fn.strdisplaywidth(first) < 21 then
      assert(preview:find(first, 1, true) and not preview:find('…', 1, true), 'Short first lines stay complete without a body truncation marker')
    else assert(preview:find('…', 1, true), 'Long first lines retain width clipping') end
    keys('s')
    equal(table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n'), text, 'Focused editing retains all original line boundaries')
    keys('Syyjp')
    equal(multiline.root.cells['2:1'].text, text, 'Cell copy retains complete multiline source')
    editor.save(multiline)
    equal(storage.read(path), multiline.root, 'Save and reload retain complete multiline values')
    vim.fn.delete(path)
  end
  print('Grid cursor checks passed')
end, debug.traceback)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
vim.cmd('qa!')
