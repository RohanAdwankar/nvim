local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(project)
local codec, model, storage = require('recursive_vim.markdown'), require('recursive_vim.model'), require('recursive_vim.storage')
local samples = { 'plain text', '  boundary spaces  ', 'one\ntwo\n', '<br> &amp; &#124;', '| \\ [link](#sheet-a1) *emphasis* _value_',
  '海辺', '\tcontrol\rvalue', '[Sheet A1](#sheet-a1)', '`code` and ![image](url)', 'multiple  spaces', string.char(0, 1, 31) }
local function roundtrip(root)
  local raw = codec.encode(root)
  if root.name == '' and not next(root.cells) then
    assert(raw == '', 'An unnamed root with no cells must encode to zero bytes')
  else
    assert(raw:find('| Row |', 1, true) and raw:find('| --- |', 1, true), 'Saved data and metadata must retain readable Markdown tables')
  end
  assert(vim.deep_equal(codec.decode(raw), root), 'Markdown must round-trip every cell and its sheet metadata')
  return raw
end
local root = model.sheet('Root title')
for index, value in ipairs(samples) do root = model.set(root, { { index, index % 3 + 1 } }, model.text(value)) end
root = model.set(root, { { 17, 26 } }, model.sheet('Empty child'))
root = model.set(root, { { 20, 4 }, { 3, 5 } }, model.text('Nested value'))
root.cells['20:4'].name = 'Nested | name\nwith spaces  '
local raw = roundtrip(root)
local changed = codec.decode(raw:gsub('Nested value', 'Edited elsewhere'))
assert(changed.cells['20:4'].cells['3:5'].text == 'Edited elsewhere', 'Table contents are the authoritative saved data')
local escaped = codec.decode(raw:gsub('Nested value', 'Pipe \\| value'))
assert(escaped.cells['20:4'].cells['3:5'].text == 'Pipe | value', 'Standard Markdown pipe escapes remain editable')
roundtrip(model.sheet())
roundtrip(model.sheet('Retained title'))
roundtrip(model.set(model.sheet(), { { 2, 3 } }, model.sheet()))
roundtrip(model.set(model.sheet(), { { 1000000000, 1000000000 } }, model.text('Sparse corner')))
math.randomseed(2718)
local function generate(depth)
  local sheet = model.sheet(samples[math.random(#samples)])
  for _ = 1, math.random(1, 8) do
    local row, col = math.random(1, 15), math.random(1, 7)
    sheet.cells[model.key(row, col)] = depth > 0 and math.random(3) == 1 and generate(depth - 1) or model.text(samples[math.random(#samples)])
  end
  return sheet
end
for _ = 1, 80 do roundtrip(generate(3)) end
for _, invalid in ipairs({
  raw:gsub('recursive%-vim:sheet v1', 'recursive-vim:sheet v9'),
  raw:gsub('## Sheet Root', '## Sheet Missing'),
  raw:gsub('## Sheet Z17', '## Sheet R17'),
  raw .. '\n## Sheet A999\n\nName: orphan\n\n| Row | A |\n| --- | --- |\n',
  raw:gsub('%[Sheet Z17%]%(#sheet%-z17%)', '[Sheet Z17](#sheet-a1)'),
  (raw:gsub('Name: Root title', 'Name: &#1114112;')),
}) do
  if invalid ~= raw then assert(not pcall(codec.decode, invalid), 'Malformed or disconnected documents must be rejected') end
end
local path = vim.fn.tempname() .. ' readable.sheet'
local ok, err = xpcall(function()
  local empty = model.sheet()
  local empty_baseline = storage.write(path, empty)
  assert(empty_baseline == '' and vim.uv.fs_stat(path).size == 0, 'Saving an empty root produces a zero-byte file')
  assert(vim.deep_equal(storage.read(path), empty), 'An empty saved file reopens as an empty sheet')
  local baseline = storage.write(path, root, empty_baseline)
  assert(vim.deep_equal(storage.read(path), root), 'The .sheet path reads the current saved representation')
  assert(baseline == require('recursive_vim.boxed').encode(root), 'New .sheet writes use the authoritative boxed representation')
  local external = raw:gsub('Nested value', 'External edit')
  vim.fn.writefile(vim.split(external, '\n', { plain = true }), path, 'b')
  assert(not pcall(storage.write, path, root, baseline), 'External Markdown edits participate in conflict detection')
  assert(storage.read(path).cells['20:4'].cells['3:5'].text == 'External edit', 'Rejected writes preserve external Markdown')
  storage.write(path, root, baseline, true)
  assert(vim.deep_equal(storage.read(path), root), 'Explicit force retains the requested nested document')
end, debug.traceback)
vim.fn.delete(path)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
print('Markdown round-trip and storage checks passed')
