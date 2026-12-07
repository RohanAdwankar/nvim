local model = require('recursive_vim.model')
local M, blocks = {}, {}
vim.api.nvim_create_autocmd('TextYankPost', { callback = function()
  local event = vim.v.event
  local register = event.regname == '' and '"' or event.regname:lower()
  if register == '_' then return end
  blocks[register], blocks['"'] = nil, nil
  if event.operator == 'y' then
    if register == '"' then blocks['0'] = nil end
  else for index = 1, 9 do blocks[tostring(index)] = nil end; blocks['-'] = nil end
  if register == '"' then
    local options = vim.opt.clipboard:get()
    if vim.list_contains(options, 'unnamedplus') then blocks['+'] = nil end
    if vim.list_contains(options, 'unnamed') then blocks['*'] = nil end
  end
end })
local function label(cell)
  if not cell then return '' end
  return cell.kind == 'sheet' and cell.name or cell.text
end
local function encode(block)
  if block.rows * block.cols > 100000 then
    return require('recursive_vim.boxed').encode({ kind = 'sheet', name = '', cells = block.cells })
  end
  local lines = {}
  for row = 1, block.rows do
    local fields = {}
    for col = 1, block.cols do
      local text = label(block.cells[model.key(row, col)])
      if text:find('[\t\n\r"]') then text = '"' .. text:gsub('"', '""') .. '"' end
      fields[col] = text
    end
    lines[row] = table.concat(fields, '\t')
  end
  return table.concat(lines, '\n')
end
local function decode(text, register_type)
  local block = { rows = 1, cols = 1, cells = {} }
  local row, col, field, quoted, at = 1, 1, '', false, 1
  local function finish()
    block.cells[model.key(row, col)] = model.text(field)
    block.rows, block.cols, field = math.max(block.rows, row), math.max(block.cols, col), ''
  end
  if register_type == 'V' then text = text:gsub('\n$', '') end
  if not text:find('[\t\n]') then block.cells['1:1'] = model.text(text); return block end
  text = text:gsub('\r\n', '\n')
  while at <= #text do
    local char = text:sub(at, at)
    if char == '"' and (quoted or field == '') then
      if quoted and text:sub(at + 1, at + 1) == '"' then field = field .. '"'; at = at + 1
      else
        quoted = not quoted
        if not quoted then
          local next_char = text:sub(at + 1, at + 1)
          assert(next_char == '' or next_char == '\t' or next_char == '\n', 'Invalid quoted clipboard field')
        end
      end
    elseif not quoted and (char == '\t' or char == '\n') then
      finish()
      if char == '\n' then row, col = row + 1, 1 else col = col + 1 end
    else field = field .. char end
    at = at + 1
  end
  assert(not quoted, 'Unterminated quoted clipboard field')
  finish()
  return block
end
function M.read(register)
  register = (register or '"'):lower()
  local text = vim.fn.getreg(register)
  local saved = blocks[register]
  if saved and saved.text == text and saved.type == vim.fn.getregtype(register) then return vim.deepcopy(saved.block) end
  if text == '' then return nil end
  return decode(text, vim.fn.getregtype(register))
end
function M.write(block, register, cut)
  register = register or '"'
  if register == '_' then return end
  if register:match('^[A-Z]$') then
    local previous = M.read(register:lower())
    if previous then
      local joined = vim.deepcopy(previous)
      joined.cols, joined.rows = math.max(previous.cols, block.cols), previous.rows + block.rows
      for key, cell in pairs(block.cells) do
        local row, col = model.position(key)
        joined.cells[model.key(previous.rows + row, col)] = vim.deepcopy(cell)
      end
      block = joined
    end
    register = register:lower()
  end
  local text = encode(block)
  local function store(name)
    vim.fn.setreg(name, text, block.linewise and 'V' or 'v')
    blocks[name] = { text = vim.fn.getreg(name), type = vim.fn.getregtype(name), block = vim.deepcopy(block) }
  end
  store(register)
  if register ~= '"' then store('"') end
  if cut then store('1') elseif register == '"' then store('0') end
end
return M
