local model = require('recursive_vim.model')
local M = {}
local function fail(message) error(message, 0) end
local function numeric(text)
  local clean = text:match('^%s*(.-)%s*$')
  local mantissa = clean:match('^([+-]?[^eE]+)[eE][+-]?%d+$') or clean
  if not mantissa:match('^[+-]?%d+%.?%d*$') and not mantissa:match('^[+-]?%.%d+$') then return nil end
  return tonumber(clean)
end
local function number(text)
  local value = numeric(text)
  if not value then fail('#VALUE!') end
  return value
end
local function coordinate(label)
  local letters, digits = label:match('^%$?([A-Za-z]+)%$?(%d+)$')
  if not letters then fail('#REF!') end
  local col = 0
  for i = 1, #letters do col = col * 26 + letters:upper():byte(i) - 64 end
  local row = tonumber(digits)
  if row < 1 or row > 1000000000 or col > 1000000000 then fail('#REF!') end
  return row, col
end

local function parse(source, reference, range)
  local at, token, value, depth = 1, nil, nil, 0
  local function advance()
    at = source:find('%S', at) or (#source + 1)
    local rest = source:sub(at)
    value = rest:match('^%d*%.?%d+[eE][+-]?%d+') or rest:match('^%d+%.?%d*') or rest:match('^%.%d+')
    if value then token = 'number'
    else
      value = rest:match('^%$?[A-Za-z]+%$?%d+')
      if value then token = 'reference'
      else
        value = rest:match('^[A-Za-z_]+')
        if value then token = 'name' else value = rest:sub(1, 1); token = value end
      end
    end
    at = at + #value
  end
  local expression
  local function expect(wanted)
    if token ~= wanted then fail('#ERROR!') end
    advance()
  end
  local function aggregate(name)
    expect('(')
    local values = {}
    local function add(v) values[#values + 1] = v end
    if token ~= ')' then
      repeat
        if token == 'reference' then
          local first = value
          local saved_at, saved_token, saved_value = at, token, value
          advance()
          if token == ':' then
            advance()
            if token ~= 'reference' then fail('#REF!') end
            range(first, value, add); advance()
          elseif token == ',' or token == ')' then range(first, first, add)
          else
            at, token, value = saved_at, saved_token, saved_value
            add(expression(0))
          end
        else add(expression(0)) end
        if token ~= ',' then break end
        advance()
      until false
    end
    expect(')')
    local sum, min, max = 0, math.huge, -math.huge
    for _, v in ipairs(values) do sum, min, max = sum + v, math.min(min, v), math.max(max, v) end
    if name == 'SUM' then return sum end
    if name == 'COUNT' then return #values end
    if name == 'AVERAGE' then if #values == 0 then fail('#DIV/0!') end; return sum / #values end
    if name == 'MIN' then return #values > 0 and min or 0 end
    if name == 'MAX' then return #values > 0 and max or 0 end
    fail('#NAME?')
  end
  local precedence = { ['+'] = 10, ['-'] = 10, ['*'] = 20, ['/'] = 20, ['^'] = 40 }
  expression = function(binding)
    depth = depth + 1
    if depth > 128 then fail('#ERROR!') end
    local result
    if token == 'number' then result = tonumber(value); advance()
    elseif token == 'reference' then result = reference(value); advance()
    elseif token == 'name' then local name = value:upper(); advance(); result = aggregate(name)
    elseif token == '(' then advance(); result = expression(0); expect(')')
    elseif token == '+' or token == '-' then
      local sign = token; advance(); result = expression(30); if sign == '-' then result = -result end
    else fail('#ERROR!') end
    while token == '%' do result = result / 100; advance() end
    while precedence[token] and precedence[token] > binding do
      local op, rank = token, precedence[token]
      advance()
      local right = expression(op == '^' and rank - 1 or rank)
      if op == '+' then result = result + right
      elseif op == '-' then result = result - right
      elseif op == '*' then result = result * right
      elseif op == '/' then if right == 0 then fail('#DIV/0!') end; result = result / right
      else result = result ^ right end
    end
    depth = depth - 1
    return result
  end
  if #source > 10000 then fail('#ERROR!') end
  advance()
  local result = expression(0)
  if token ~= '' then fail('#ERROR!') end
  if result ~= result or math.abs(result) == math.huge then fail('#NUM!') end
  return result
end

function M.resolver(sheet)
  local cache, active, depth = {}, {}, 0
  local evaluate
  evaluate = function(row, col)
    local key = model.key(row, col)
    if active[key] then fail('#CYCLE!') end
    if cache[key] then
      if cache[key].error then fail(cache[key].error) end
      return cache[key].value
    end
    local cell = model.cell(sheet, row, col)
    if not cell then return 0 end
    if cell.kind ~= 'text' then fail('#VALUE!') end
    if cell.text:sub(1, 1) ~= '=' then return number(cell.text) end
    active[key], depth = true, depth + 1
    local ok, result = pcall(function()
      if depth > 128 then fail('#ERROR!') end
      return parse(cell.text:sub(2), function(label) return evaluate(coordinate(label)) end, function(first, last, add)
        local r1, c1 = coordinate(first)
        local r2, c2 = coordinate(last)
        local cells = sheet and (sheet.kind == 'sheet' and sheet.cells or { ['1:1'] = sheet }) or {}
        for pos, child in pairs(cells) do
          local r, c = model.position(pos)
          if r >= math.min(r1, r2) and r <= math.max(r1, r2) and c >= math.min(c1, c2) and c <= math.max(c1, c2)
            and child.kind == 'text' and (child.text:sub(1, 1) == '=' or numeric(child.text)) then add(evaluate(r, c)) end
        end
      end)
    end)
    active[key], depth = nil, depth - 1
    cache[key] = ok and { value = result } or { error = result }
    if not ok then fail(result) end
    return result
  end
  return function(row, col)
    local cell = model.cell(sheet, row, col)
    if not cell or cell.kind ~= 'text' then return nil end
    if cell.text:sub(1, 2) == "'=" then return cell.text:sub(2) end
    if cell.text:sub(1, 1) ~= '=' then return cell.text end
    local ok, result = pcall(evaluate, row, col)
    return ok and string.format('%.15g', result) or result
  end
end

return M
