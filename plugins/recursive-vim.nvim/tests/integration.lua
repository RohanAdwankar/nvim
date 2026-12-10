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
  keys('iOverview<Esc><CR>')
  local focused = assert(s.edit)
  assert(focused.persistent, 'Enter must open focused text before checking statusline ownership')
  status_contains('root > A1')
  local insert_status
  api.nvim_create_autocmd('InsertEnter', { buffer = focused.buf, once = true, callback = function()
    insert_status = vim.wo.statusline
  end })
  keys('A<Esc>')
  assert(insert_status and insert_status:find('%#lualine_', 1, true), 'Typing must leave lualine in control between refreshes')
  keys('<Right>iDetails<Esc><Esc>iWorking notes<Esc><CR>')
  status_contains('A1 Working notes')
  keys('l<CR><Down>iNext action<Esc><Esc>iAction notes<Esc><CR>')
  status_contains('A1 Working notes > B1 Action notes')
  keys('a draft<C-\\><C-n>')
  status_contains('normal')
  keys('<Esc><Esc><Esc>')
  local insert_observation
  vim.defer_fn(function()
    insert_observation = { pcall(function()
      assert(api.nvim_get_mode().mode:sub(1, 1) == 'i', 'Observe the UI while actual insert mode is active')
      local edit = assert(s.edit)
      require('lualine').refresh({ force = true, scope = 'all', place = { 'statusline', 'winbar' } })
      local parent = api.nvim_eval_statusline(vim.wo[edit.parent_win].statusline, { winid = edit.parent_win, maxwidth = 120 }).str
      assert(parent:find('insert', 1, true) and parent:find('A2', 1, true), 'The parent bottom bar must show insert and the edited cell')
      require('lualine').refresh({ force = true, scope = 'window', place = { 'statusline' } })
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
  local tree, path = require('nvim-tree.api'), vim.fn.tempname() .. '.sheet'
  local model, storage = require('recursive_vim.model'), require('recursive_vim.storage')
  local document = model.set(model.sheet(), { { 1, 1 }, { 1, 2 } }, model.text('Tree-opened content'))
  document.cells['1:1'].name = 'Tree notes'
  storage.write(path, document)
  tree.tree.open({ path = vim.fn.fnamemodify(path, ':h') })
  tree.tree.find_file({ buf = path, open = true, focus = true, update_root = true })
  assert(vim.wait(3000, function()
    local selected = tree.tree.get_node_under_cursor()
    return selected and selected.absolute_path == path
  end), 'The file-tree control must select the actual sheet node')
  local tree_window = api.nvim_get_current_win()
  keys('<CR>')
  assert(vim.bo.filetype == 'recursive-vim' and api.nvim_buf_get_name(0) == path and api.nvim_get_current_win() ~= tree_window,
    'NvimTree opens the selected sheet automatically in its file window')
  assert(vim.deep_equal(editor.open(path).root, document), 'File-tree opening preserves the nested source document')
  tree.tree.focus()
  assert(vim.bo.filetype == 'NvimTree' and tree.tree.get_node_under_cursor().absolute_path == path, 'Returning to the tree preserves source selection')
  tree.tree.close()
  keys(':enew<CR>')
  assert(vim.wo.number and vim.wo.relativenumber and vim.wo.spell, 'File-tree sheet opening restores ordinary file-window preferences')
  vim.fn.delete(path)
  print('Configuration integration checks passed')
end, debug.traceback)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
vim.cmd('qa!')
