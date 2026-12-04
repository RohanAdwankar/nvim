local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(project)
local api = vim.api
local editor, model, storage = require('recursive_vim'), require('recursive_vim.model'), require('recursive_vim.storage')
editor.setup()
local function keys(value) api.nvim_feedkeys(api.nvim_replace_termcodes(value, true, false, true), 'xt', false) end
local function equal(actual, expected, message) assert(vim.deep_equal(actual, expected), message .. '\n' .. vim.inspect(actual)) end
local path = vim.fn.tempname() .. '.sheet'
local ok, err = xpcall(function()
  for _, nested in ipairs({ false, true }) do
    for _, opening in ipairs({ '<CR>', 's' }) do
      local content = model.set(model.sheet('Container label'), { { 2, 1 } }, model.text('first line\nsecond line'))
      local root = nested and model.set(model.sheet(), { { 3, 2 } }, content) or content
      path = vim.fn.tempname() .. '.sheet'
      storage.write(path, root)
      local s = editor.open(path)
      if nested then keys('jjl<CR>') end
      keys('j')
      local parent_depth, parent_path = #s.frames, vim.deepcopy(s.frames[#s.frames].path)
      local parent_selection = { s.frames[#s.frames].row, s.frames[#s.frames].col }
      keys(opening)
      equal(#s.frames, parent_depth + 1, 'Every fullscreen entry creates exactly one cell focus level')
      assert(vim.bo.filetype == 'recursive-vim-text', 'Every fullscreen route opens editable native text')
      local focused_path, native = vim.deepcopy(s.frames[#s.frames].path), api.nvim_get_current_buf()
      assert(vim.b.recursive_vim_status.position:find('depth ' .. parent_depth, 1, true), 'Displayed depth matches the focused cell level')
      assert(vim.b.recursive_vim_status.text:find('A2', 1, true), 'Focused ancestry identifies the cell in its containing sheet')
      keys('j0A changed<Esc>ss')
      equal(api.nvim_get_current_buf(), native, 'Text/grid toggles retain the focused native buffer')
      equal(s.frames[#s.frames].path, focused_path, 'Text/grid toggles retain the focused cell path')
      equal(#s.frames, parent_depth + 1, 'Text/grid toggles retain the focused depth')
      keys('u<C-r>S')
      equal(#s.frames, parent_depth, 'Capital S exits directly to the containing sheet')
      equal(s.frames[#s.frames].path, parent_path, 'Parent return restores its document path')
      equal({ s.frames[#s.frames].row, s.frames[#s.frames].col }, parent_selection, 'Parent return restores the selected cell')
      keys(opening .. 's<Esc>')
      equal(#s.frames, parent_depth, 'Lowercase s followed by grid Escape exits the same focused level')
      editor.save(s, path)
      equal(storage.read(path), s.root, 'Focus and return preserve edited text and metadata through saving')
      vim.fn.delete(path)
    end
  end
  print('Cell focus depth checks passed')
end, debug.traceback)
vim.fn.delete(path)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
vim.cmd('qa!')
