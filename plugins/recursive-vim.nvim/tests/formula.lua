local project = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(project)
local model, formula = require('recursive_vim.model'), require('recursive_vim.formula')
local function evaluate(expression, cells)
  local sheet = model.sheet()
  for key, value in pairs(cells or {}) do sheet.cells[key] = model.text(value) end
  sheet.cells['1:4'] = model.text(expression)
  return formula.resolver(sheet)(1, 4)
end
for expression, expected in pairs({
  ['=2+3*4'] = '14', ['=(2+3)*4'] = '20', ['=-2^2'] = '-4', ['=2^-2'] = '0.25',
  ['=2^3^2'] = '512', ['=50%+1'] = '1.5', ['=1e2+.5'] = '100.5',
  ['=A2+A3'] = '12', ['=$a$2+A3*2'] = '19', ['=A9+1'] = '1',
  ['=SUM(A2:A3,1)'] = '13', ['=AVERAGE(A2:A3)'] = '6', ['=COUNT(A1:A1000000000)'] = '2',
  ['=MIN(A2:A3)'] = '5', ['=MAX(A2:A3)'] = '7', ['=SUM(A3:A2)'] = '12',
  ['=1/0'] = '#DIV/0!', ['=A0+1'] = '#REF!', ['=A2+'] = '#ERROR!',
  ['=os.execute(1)'] = '#ERROR!', ['=UNKNOWN(2)'] = '#NAME?', ['=D1'] = '#CYCLE!',
  ['=10^999'] = '#NUM!', ["'=A2+A3"] = '=A2+A3',
}) do assert(evaluate(expression, { ['2:1'] = '5', ['3:1'] = '7' }) == expected, expression) end
assert(evaluate('=A1+1', { ['1:1'] = 'notes' }) == '#VALUE!')
assert(evaluate('=A1', { ['1:1'] = '=A2', ['2:1'] = '=A1' }) == '#CYCLE!')
assert(evaluate('=A1*2', { ['1:1'] = '=A2+A3', ['2:1'] = '3', ['3:1'] = '4' }) == '14')
for _, function_name in ipairs({ 'SUM', 'AVERAGE', 'MIN', 'MAX', 'COUNT' }) do
  for _, value in ipairs({ '', 'notes', '3.5', '-2e1', '0x10' }) do
    local cells = { ['1:1'] = value }
    assert(evaluate('=' .. function_name .. '(A1)', cells) == evaluate('=' .. function_name .. '(A1:A1)', cells), 'Aggregate single references and one-cell ranges share numeric semantics')
  end
end
assert(evaluate('=A1+0', { ['1:1'] = '0x10' }) == '#VALUE!', 'Reference coercion uses the declared decimal numeric grammar')

local editor, api, storage = require('recursive_vim'), vim.api, require('recursive_vim.storage')
editor.setup()
local function keys(value) api.nvim_feedkeys(api.nvim_replace_termcodes(value, true, false, true), 'xt', false) end
local function visible() return table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n') end
local s = editor.open()
keys('ji5<Esc>ji7<Esc>ggi=A2+A3<Esc>')
assert(visible():find('12', 1, true) and s.root.cells['1:1'].text == '=A2+A3', 'Grid calculates without replacing source')
keys('s')
assert(visible() == '=A2+A3', 'Focused editing retains formula source')
keys('s')
assert(visible():find('12', 1, true), 'Virtual grid uses owning sheet references')
keys('<Esc>ji<C-\\><C-n>cc10<Esc>')
assert(visible():find('17', 1, true), 'Editing a dependency recalculates the result')
keys('u')
assert(visible():find('12', 1, true), 'Undo recalculates')
keys('<C-r>')
assert(visible():find('17', 1, true), 'Redo recalculates')
local path = vim.fn.tempname() .. '.sheet'
editor.save(s, path)
assert(storage.read(path).cells['1:1'].text == '=A2+A3', 'Save persists formula source')
keys(':edit!<CR>')
assert(visible():find('17', 1, true), 'Reload recalculates')
vim.fn.delete(path)
print('Formula evaluation, references, errors, edits and persistence pass')
vim.cmd('qa!')
