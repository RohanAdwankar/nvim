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
  for _, motion in ipairs({ 'b', 'w', 'e', 'ge', '{', '}' }) do
    local selected = { s.frames[#s.frames].row, s.frames[#s.frames].col }
    local cursor = api.nvim_win_get_cursor(0)
    keys(motion)
    api.nvim_exec_autocmds('CursorMoved', { buffer = s.buf })
    equal(api.nvim_win_get_cursor(0), cursor, 'Native buffer motions cannot displace the normal grid cursor from its selected cell')
    equal({ s.frames[#s.frames].row, s.frames[#s.frames].col }, selected, 'Unmapped text motions preserve the logical cell selection')
    equal(s.root, root, 'Grid cursor alignment never changes cell data')
    equal(#s.undo, history, 'Grid cursor alignment never changes document history')
  end
  local anchored = api.nvim_win_get_cursor(0)
  keys('v0')
  assert(api.nvim_get_mode().mode == 'v', 'Grid visual selections remain available')
  keys('<Esc>')
  equal(api.nvim_win_get_cursor(0), anchored, 'Returning to normal grid mode restores cursor alignment without another motion')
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
  print('Grid cursor checks passed')
end, debug.traceback)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
vim.cmd('qa!')
