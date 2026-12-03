local api = vim.api
local editor = require('recursive_vim')
local s = editor.open()
local function keys(value)
  api.nvim_feedkeys(api.nvim_replace_termcodes(value, true, false, true), 'xt', false)
end
local function status_contains(value)
  require('lualine').refresh({ force = true, scope = 'all' })
  local win = s.edit and s.edit.parent_win or s.win
  local status = api.nvim_eval_statusline(vim.wo[win].statusline, { winid = win, maxwidth = 160 }).str
  assert(status:find(value, 1, true), 'Missing breadcrumb: ' .. value .. ' in ' .. status)
end
local ok, err = xpcall(function()
  keys('iOverview<Esc><CR>liDetails<Esc><Esc>iWorking notes<Esc><CR>')
  status_contains('A1 Working notes')
  keys('l<CR>jiNext action<Esc><Esc>iAction notes<Esc><CR>')
  status_contains('A1 Working notes > B1 Action notes')
  keys('a draft<C-\\><C-n>')
  status_contains('insert')
  keys('<Esc><Esc><Esc>')
  local insert_observation
  vim.defer_fn(function()
    insert_observation = { pcall(function()
      assert(api.nvim_get_mode().mode:sub(1, 1) == 'i', 'Observe the UI while actual insert mode is active')
      local edit = assert(s.edit)
      require('lualine').refresh({ force = true, scope = 'all', place = { 'statusline', 'winbar' } })
      local parent = api.nvim_eval_statusline(vim.wo[edit.parent_win].statusline, { winid = edit.parent_win, maxwidth = 120 }).str
      assert(parent:find('insert', 1, true) and parent:find('A2', 1, true), 'The parent bottom bar must show insert and the edited cell')
      local inline = api.nvim_get_option_value('statusline', { win = edit.win, scope = 'local' })
      local winbar = api.nvim_eval_statusline(vim.wo[edit.win].winbar, { winid = edit.win, use_winbar = true }).str
      assert(vim.trim(inline) == '' and vim.trim(winbar) == '', 'The inline editor must disable its status row and winbar')
      assert(vim.deep_equal(api.nvim_buf_get_lines(edit.buf, 0, -1, false), { 'inline content' }), 'The inline editor must contain only the typed text')
    end) }
    api.nvim_feedkeys(api.nvim_replace_termcodes('<Esc>', true, false, true), 'mt', false)
  end, 30)
  api.nvim_feedkeys(api.nvim_replace_termcodes('jiinline content', true, false, true), 'xt!', false)
  assert(insert_observation and insert_observation[1], insert_observation and insert_observation[2] or 'Insert observation did not execute')
  status_contains('normal')
  local sheet = api.nvim_get_hl(0, { name = 'RecursiveVimSheet', link = false })
  local normal = api.nvim_get_hl(0, { name = 'Normal', link = false })
  assert(sheet.fg and sheet.fg ~= normal.fg, 'Sheet labels need a distinct foreground')
  local ordinary = api.nvim_create_buf(true, false)
  api.nvim_set_current_buf(ordinary)
  require('lualine').refresh({ force = true, scope = 'all' })
  assert(vim.wo.number and vim.wo.relativenumber and vim.wo.spell, 'Existing window settings must be restored')
  assert(api.nvim_get_commands({}).Riddle and api.nvim_get_commands({}).NvimTreeToggle, 'Existing plugin commands must remain registered')
  assert(vim.fn.maparg('<leader>e', 'n') ~= '', 'Existing navigation binding must remain available')
  print('Configuration integration checks passed')
end, debug.traceback)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
vim.cmd('qa!')
