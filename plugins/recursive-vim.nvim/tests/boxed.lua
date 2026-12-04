local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(project)
local codec, model, storage = require('recursive_vim.boxed'), require('recursive_vim.model'), require('recursive_vim.storage')
local samples = { 'plain', '  boundary spaces  ', 'first\nsecond\n', '| │ ┌ ┬ └ & <br>', '海辺 café 🐢',
  '[Sheet A1]', '[Sheet A1-B2]', '\\n \\s \\u2502', '\tcontrol\rvalue', string.char(0, 1, 27, 31, 127), 'multiple  spaces', vim.fn.nr2char(0x301) .. 'leading', vim.fn.nr2char(0xfe0f), vim.fn.nr2char(0x200d) .. 'joiner' }
local function roundtrip(root)
  local raw = codec.encode(root)
  assert(vim.deep_equal(codec.decode(raw), root), 'Boxed tables preserve all cell content and sheet metadata')
  if raw ~= '' then
    assert(raw:find('┌', 1, true) and raw:find('└', 1, true), 'Nonempty documents have visible table borders')
    local width
    for line in raw:gmatch('[^\n]+') do
      if vim.startswith(line, '┌') then width = vim.fn.strdisplaywidth(line) end
      if vim.startswith(line, '│') or vim.startswith(line, '├') or vim.startswith(line, '└') then
        assert(vim.fn.strdisplaywidth(line) == width, 'Every encoded border and data row aligns by terminal display width')
      end
    end
  end
  return raw
end
local flat = model.sheet()
for index, value in ipairs({ 'Cost', 'Revenue', 'Profit' }) do flat.cells[model.key(1, index)] = model.text(value) end
local flat_raw = roundtrip(flat)
assert(vim.startswith(flat_raw, '┌') and not flat_raw:find('Sheet Root', 1, true), 'An unnamed flat root contains only its table')
assert(flat_raw:find('│ 1   │ Cost │ Revenue │ Profit │', 1, true), 'Raw cat output retains an aligned readable table')
for _, code in ipairs({ 0, 9, 10, 31, 127, 0x2502 }) do
  local changed = flat_raw:gsub('Cost', function() return string.format('\\u%04X', code) end)
  local expected = code < 128 and string.char(code) or vim.fn.nr2char(code)
  assert(codec.decode(changed).cells['1:1'].text == expected, 'Explicit Unicode escapes preserve ASCII controls and Unicode values')
end
local root = model.sheet('Root title')
for index, value in ipairs(samples) do root.cells[model.key(index, index % 3 + 1)] = model.text(value) end
root.cells['17:26'] = model.sheet('Empty child')
root = model.set(root, { { 20, 4 }, { 3, 5 } }, model.text('Nested value'))
root.cells['20:4'].name = 'Nested │ name\nwith spaces  '
local raw = roundtrip(root)
assert(codec.decode(raw:gsub('Nested value', 'Edited elsewhere')).cells['20:4'].cells['3:5'].text == 'Edited elsewhere', 'External cell edits remain authoritative without resizing borders')
for _, value in ipairs({ model.sheet(), model.sheet('Retained name'), model.set(model.sheet(), { { 2, 3 } }, model.sheet()),
  model.set(model.sheet(), { { 1000000000, 1000000000 } }, model.text('Sparse corner')) }) do roundtrip(value) end
math.randomseed(381)
local function generate(depth)
  local sheet = model.sheet(samples[math.random(#samples)])
  for _ = 1, math.random(1, 6) do
    sheet.cells[model.key(math.random(1, 12), math.random(1, 6))] = depth > 0 and math.random(3) == 1 and generate(depth - 1) or model.text(samples[math.random(#samples)])
  end
  return sheet
end
for _ = 1, 60 do roundtrip(generate(3)) end
for _, invalid in ipairs({
  flat_raw:gsub('│ Row', '│ Key'), flat_raw:gsub('│ 1 ', '│ 0 '), flat_raw:gsub('Profit', '\\q'),
  flat_raw:gsub('Cost', '\\uD800'), raw:gsub('Sheet Z17:', 'Sheet R17:'),
  raw:gsub('%[Sheet Z17%]', '[Sheet A1]'), raw .. '\nSheet A999:\n' .. flat_raw,
  flat_raw:gsub('└', '┌'), flat_raw:gsub('┌', '+'),
}) do assert(not pcall(codec.decode, invalid), 'Malformed or disconnected tables fail safely') end
for _, width in ipairs({ 'single', 'double' }) do
  vim.o.ambiwidth = width
  roundtrip(root)
end
vim.o.ambiwidth = 'single'
local path = vim.fn.tempname() .. '.sheet'
local ok, err = xpcall(function()
  local old = require('recursive_vim.markdown').encode(root)
  vim.fn.writefile(vim.split(old, '\n', { plain = true }), path, 'b')
  assert(vim.deep_equal(storage.read(path), root), 'Existing Markdown sheets remain readable through explicit header dispatch')
  local saved = storage.write(path, root, old)
  assert(saved == raw and vim.deep_equal(storage.read(path), root), 'Saving an existing sheet writes the authoritative boxed representation')
  local external = raw:gsub('Nested value', 'External edit')
  vim.fn.writefile(vim.split(external, '\n', { plain = true }), path, 'b')
  assert(not pcall(storage.write, path, root, saved), 'External boxed edits retain conflict protection')
  assert(storage.read(path).cells['20:4'].cells['3:5'].text == 'External edit', 'A rejected save preserves external data')
  storage.write(path, model.sheet(), nil, true)
  assert(vim.uv.fs_stat(path).size == 0, 'An empty unnamed root still saves as zero bytes')
end, debug.traceback)
vim.fn.delete(path)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
print('Boxed document checks passed')
