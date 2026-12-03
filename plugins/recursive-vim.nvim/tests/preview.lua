local editor = require('recursive_vim')
local model = require('recursive_vim.model')
editor.setup()
vim.o.termguicolors = true
vim.o.laststatus = 2
vim.o.showmode = false
vim.o.showcmd = false
vim.o.ruler = false
vim.cmd.colorscheme('habamax')
local s = editor.open()
local projects, archive = model.sheet('Project notes'), model.sheet('Reference notes')
projects.cells = {
  ['1:1'] = model.text('Topic'), ['1:2'] = model.text('Next action'),
  ['2:1'] = model.text('Editor behavior'), ['2:2'] = model.text('Explore nested cells'),
  ['3:1'] = model.text('Working notes'), ['3:2'] = model.text('Keep the interface quiet'),
}
archive.cells = { ['1:1'] = model.text('A separate sheet'), ['1:2'] = model.text('Inside another cell') }
projects.cells['4:1'] = archive
s.root.cells = {
  ['1:1'] = model.text('Topic'), ['1:2'] = model.text('Details'), ['1:3'] = model.text('Status'),
  ['2:1'] = model.text('Planning'), ['2:2'] = projects, ['2:3'] = model.text('In progress'),
  ['3:1'] = model.text('Reading'), ['3:2'] = model.text('A normal text cell'),
  ['4:1'] = model.text('Notes'), ['4:2'] = model.text('Enter focuses a cell'),
  ['5:1'] = model.text('Navigation'), ['5:2'] = model.text('hjkl moves between cells'),
}
s.saved = vim.deepcopy(s.root)
local sequence = 'jl'
if vim.env.RV_PREVIEW_VARIANT == 'nested' then sequence = sequence .. '<CR>' end
if vim.env.RV_PREVIEW_VARIANT == 'text' then sequence = sequence .. 'j<CR>' end
vim.schedule(function()
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(sequence, true, false, true), 'xt', false)
end)
