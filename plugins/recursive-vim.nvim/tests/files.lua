local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(project)
local api = vim.api
local editor, model, storage = require('recursive_vim'), require('recursive_vim.model'), require('recursive_vim.storage')
editor.setup()
local directory = vim.fn.tempname()
vim.fn.mkdir(directory, 'p')
local function keys(value) api.nvim_feedkeys(api.nvim_replace_termcodes(value, true, false, true), 'xt', false) end
local function edit(path) keys(':edit ' .. vim.fn.fnameescape(path) .. '<CR>') end
local function same(actual, expected, message) assert(vim.deep_equal(actual, expected), message) end
local function root_text(value) return model.set(model.sheet(), { { 1, 1 } }, model.text(value)) end
local original = model.set(root_text('Top note'), { { 3, 4 }, { 2, 2 } }, model.text('Deep\ncontent'))
original.cells['3:4'].name = 'Nested notes'
local existing, created = directory .. '/readable notes.sheet', directory .. '/new notes.sheet'
storage.write(existing, original)
local ok, err = xpcall(function()
  edit(existing)
  assert(vim.bo.filetype == 'recursive-vim', 'Native edit must automatically open the .sheet view')
  local adopted = api.nvim_get_current_buf()
  same(editor.open(existing).root, original, 'Automatic loading must preserve the whole nested document')
  local matches = 0
  for _, buf in ipairs(api.nvim_list_bufs()) do if api.nvim_buf_get_name(buf) == existing then matches = matches + 1 end end
  assert(matches == 1 and api.nvim_get_current_buf() == adopted, 'Automatic loading adopts the actual file buffer')
  keys('iEdited <pipe>| text<Esc>:write<CR>')
  local saved = storage.read(existing)
  assert(saved.cells['1:1'].text == 'Edited <pipe>| textTop note', 'Native writes save model text rather than the rendered grid')
  same(saved.cells['3:4'], original.cells['3:4'], 'Writing a visible cell preserves nested sheets')
  local external = root_text('External table edit')
  storage.write(existing, external, nil, true)
  keys(':edit!<CR>')
  same(editor.open(existing).root, external, 'Native reload reads externally edited Markdown')
  keys(':bwipeout<CR>')
  edit(created)
  assert(vim.bo.filetype == 'recursive-vim', 'A new .sheet filename starts the editor automatically')
  keys('iNew file text<Esc>:write<CR>')
  same(storage.read(created), root_text('New file text'), 'The filename chosen by native edit is the save location')
  keys(':bwipeout<CR>')
  local background = vim.fn.bufadd(existing)
  local active = api.nvim_get_current_buf()
  vim.fn.bufload(background)
  assert(api.nvim_get_current_buf() == active, 'Loading a hidden sheet must not steal focus')
  keys(':buffer ' .. background .. '<CR>')
  assert(vim.bo.filetype == 'recursive-vim' and api.nvim_get_current_buf() == background, 'Displaying a loaded background file attaches in place')
  keys(':bwipeout<CR>')
  local corrupt = directory .. '/invalid.sheet'
  vim.fn.writefile({ '# Broken source', '| A | B |' }, corrupt)
  local notices, notify = {}, vim.notify
  vim.notify = function(message) notices[#notices + 1] = tostring(message) end
  edit(corrupt)
  vim.notify = notify
  assert(#notices == 1, 'Malformed input reports one failed automatic load')
  assert(vim.bo.modifiable and vim.bo.filetype ~= 'recursive-vim', 'Malformed input remains an ordinary editable source buffer')
  same(api.nvim_buf_get_lines(0, 0, -1, false), { '# Broken source', '| A | B |' }, 'A failed load must not discard the source')
  same(vim.fn.readfile(corrupt), { '# Broken source', '| A | B |' }, 'A failed load never rewrites disk contents')
  storage.write(corrupt, root_text('Repaired source'), nil, true)
  keys(':edit!<CR>')
  assert(vim.bo.filetype == 'recursive-vim', 'Reloading repaired source retries automatic opening')
  same(editor.open(corrupt).root, root_text('Repaired source'), 'The repaired table is authoritative')
  local empty = directory .. '/empty.sheet'
  vim.fn.writefile({}, empty)
  edit(empty)
  assert(vim.bo.filetype == 'recursive-vim', 'An existing empty .sheet file starts an empty sheet')
  keys(':bwipeout<CR>')
  local raw_file = directory .. '/protected raw.sheet'
  storage.write(raw_file, original)
  keys(':enew<CR>')
  local protected = vim.fn.bufadd(raw_file)
  vim.fn.bufload(protected)
  assert(vim.bo[protected].modifiable and vim.bo[protected].filetype ~= 'recursive-vim', 'The control must begin with a hidden ordinary source buffer')
  local changed_source = require('recursive_vim.markdown').encode(root_text('Unsaved source edit'))
  api.nvim_buf_set_lines(protected, 0, -1, false, vim.split(changed_source, '\n', { plain = true }))
  keys(':buffer ' .. protected .. '<CR>')
  assert(vim.bo.modifiable and vim.bo.filetype ~= 'recursive-vim' and vim.bo.modified, 'Automatic opening never overwrites modified raw source')
  assert(table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n'):find('Unsaved source edit', 1, true), 'Modified raw values must remain available')
  keys(':write<CR>')
  assert(vim.bo.filetype == 'recursive-vim', 'Saving valid raw source activates the sheet only after the user saves it')
  same(editor.open(raw_file).root, root_text('Unsaved source edit'), 'The newly saved source remains authoritative')
  keys(':bwipeout!<CR>')
  keys(':sheet<CR>iSave as Markdown<C-\\><C-n>')
  local destination = directory .. '/saved draft.sheet'
  keys(':write ' .. vim.fn.fnameescape(destination) .. '<CR>')
  same(storage.read(destination), root_text('Save as Markdown'), 'An active cell editor can save directly to .sheet')
  storage.write(destination, root_text('Reload after save-as'), nil, true)
  keys(':edit!<CR>')
  same(editor.open(destination).root, root_text('Reload after save-as'), 'Save-as retains correct reload handling')
  local startup = vim.system({ vim.v.progpath, '--headless', '-u', 'NONE', '--cmd', 'set rtp+=' .. project,
    '--cmd', "lua require('recursive_vim').setup()", destination,
    '+lua assert(vim.bo.filetype == "recursive-vim"); assert(vim.bo.buftype == "acwrite")', '+qa!' }, { text = true }):wait()
  assert(startup.code == 0, 'Opening a .sheet startup argument must activate the plugin: ' .. (startup.stderr or ''))
  local before = api.nvim_get_current_win()
  keys(':split ' .. vim.fn.fnameescape(existing) .. '<CR>')
  assert(vim.bo.filetype == 'recursive-vim' and api.nvim_get_current_win() ~= before, 'Native split opens the sheet in the requested window')
  same(editor.open(existing).root, external, 'Split loading preserves file identity and source values')
  keys(':close<CR>')
  local plain = vim.system({ vim.v.progpath, '--headless', '-u', 'NONE', destination,
    '+lua assert(vim.bo.filetype ~= "recursive-vim"); assert(table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),"\\n"):find("| Row |",1,true))', '+qa!' }, { text = true }):wait()
  assert(plain.code == 0, 'Without the plugin, an ordinary editor reads the same Markdown file: ' .. (plain.stderr or ''))
  print('Automatic file and source-readability checks passed')
end, debug.traceback)
vim.fn.delete(directory, 'rf')
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
vim.cmd('qa!')
