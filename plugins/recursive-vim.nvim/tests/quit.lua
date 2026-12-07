local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(project)
local api = vim.api
local editor, model, storage = require('recursive_vim'), require('recursive_vim.model'), require('recursive_vim.storage')
editor.setup()
local function keys(value) api.nvim_feedkeys(api.nvim_replace_termcodes(value, true, false, true), 'xt', false) end
local path = vim.fn.tempname() .. '.sheet'
storage.write(path, model.set(model.sheet(), { { 1, 1 } }, model.text('starting text')))
local ok, err = xpcall(function()
  local s = editor.open(path)
  for _, entry in ipairs({ '<CR>', 's' }) do
    for _, command in ipairs({ 'q', 'quit', 'q!', 'silent quit' }) do
      keys(entry)
      assert(#s.frames == 2, 'Each entry route focuses one child')
      local windows = #api.nvim_list_wins()
      keys('A appended<Esc>:' .. command .. '<CR>')
      assert(#s.frames == 1 and api.nvim_get_current_buf() == s.buf, 'Quit returns to containing grid')
      assert(#api.nvim_list_wins() == windows, 'Cell quit preserves native windows')
      assert(s.root.cells['1:1'].text:sub(-9) == ' appended', 'Cell quit retains the draft in the document')
      assert(vim.bo[s.buf].modified, 'Navigation does not save the document')
      assert(vim.fn.histget(':', -1) == command, 'Quit preserves the original command history')
    end
  end
  keys('iinline<C-\\><C-n>:q<CR>')
  assert(#s.frames == 1 and not s.edit and api.nvim_get_current_buf() == s.buf, 'Inline quit returns to its containing grid')
  assert(s.root.cells['1:1'].text:sub(1, 6) == 'inline', 'Inline quit retains its edited cell')
  keys('<CR>s:q<Esc>')
  assert(#s.frames == 2, 'Canceled command lines do not navigate')
  keys(':q<CR>')
  assert(#s.frames == 1, 'Quit from virtual sheet grid leaves one frame')
  keys('<CR><Right>ineighbor<Esc><CR>')
  assert(#s.frames == 3, 'Open a text cell inside a promoted sheet')
  keys('A unsaved<Esc>:qa<CR>')
  assert(#s.frames == 3 and vim.bo.modified, 'Application quit retains native dirty-cell protection')
  keys(':q<CR>')
  assert(#s.frames == 2 and s.frames[2].col == 2, 'Deep quit restores immediate parent selection')
  keys(':q<CR>')
  assert(#s.frames == 1, 'Second quit reaches root')
  editor.save(s)
  assert(vim.deep_equal(storage.read(path), s.root), 'Returned edits save and reload losslessly')
  keys('<CR><Left><CR>A dirty<Esc>:q<CR>:q<CR>:q<CR>')
  assert(api.nvim_buf_is_valid(s.buf) and vim.bo[s.buf].modified, 'Root quit retains native unsaved protection')
  vim.cmd('new')
  local windows = #api.nvim_list_wins()
  keys(':q<CR>')
  assert(#api.nvim_list_wins() == windows - 1, 'Ordinary buffer quit closes its window')
  for _, command in ipairs({ 'q', 'qa', 'qall', 'qa!', 'q | q', 'echo 1 | q' }) do
    local script, marker = vim.fn.tempname() .. '.lua', vim.fn.tempname()
    vim.fn.writefile({
      'vim.opt.rtp:prepend(' .. string.format('%q', project) .. ')',
      "local e=require('recursive_vim');e.setup();e.open(" .. string.format('%q', path) .. ')',
      command ~= 'q' and "vim.api.nvim_feedkeys('s', 'xt', false)" or '',
      "vim.api.nvim_create_autocmd('VimLeavePre',{callback=function()vim.fn.writefile({'exited'}," .. string.format('%q', marker) .. ')end})',
      "vim.api.nvim_feedkeys(':" .. command .. "\\r', 'xt', false)",
      "error('Quit did not exit')",
    }, script)
    local result = vim.system({ vim.v.progpath, '--headless', '-u', 'NONE', '-l', script }, { text = true }):wait(5000)
    assert(result.code == 0 and vim.fn.filereadable(marker) == 1, command .. ' exits the application: ' .. result.stderr)
    vim.fn.delete(script); vim.fn.delete(marker)
  end
end, debug.traceback)
vim.fn.delete(path)
if not ok then error(err) end
print('Cell quit navigation, retained drafts, root guards and application exit pass')
vim.cmd('qa!')
