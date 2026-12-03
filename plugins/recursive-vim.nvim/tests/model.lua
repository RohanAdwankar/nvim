local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(project)
local model = require('recursive_vim.model')
local count = 0
local function check(condition)
  count = count + 1
  assert(condition, 'Model invariant failed at check ' .. count)
end
for _, pair in ipairs({ { 'north', 'south' }, { '東京', '大阪' }, { 'first line\nsecond line', 'next cell' } }) do
  for _, position in ipairs({ { 1, 1 }, { 1, 4 }, { 3, 1 }, { 7, 9 } }) do
    local original, replacement = model.text(pair[1]), model.text(pair[2])
    local updated = model.set(original, { position }, replacement)
    model.validate(updated)
    if position[1] == 1 and position[2] == 1 then
      check(vim.deep_equal(updated, replacement))
    else
      check(updated.kind == 'sheet')
      check(vim.deep_equal(model.cell(updated, 1, 1), original))
      check(vim.deep_equal(model.cell(updated, position[1], position[2]), replacement))
    end
    check(original.text == pair[1])
    check(model.set(original, { { 100, 100 } }, nil) == original)
  end
end
local root = model.sheet('Nested content')
root = model.set(root, { { 2, 3 }, { 4, 5 } }, model.text('Stored value'))
local shifted = model.shift(root, 1, 2, 1)
check(model.get(shifted, { { 3, 3 }, { 4, 5 } }).text == 'Stored value')
check(model.get(root, { { 2, 3 }, { 4, 5 } }).text == 'Stored value')
check(vim.deep_equal(model.shift(shifted, 1, 2, -1), root))
print('Passed ' .. count .. ' model checks')
