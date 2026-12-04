local M, model = {}, require('recursive_vim.model')
local marker = '<!-- recursive-vim:sheet v1 -->'

local function encode(value)
  value = value:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'):gsub('|', '&#124;')
  value = value:gsub('[\\`*_%[%]]', '\\%0'):gsub('%c', function(char)
    return char == '\n' and '<br>' or ('&#' .. char:byte() .. ';')
  end)
  value = value:gsub('^ +', function(spaces) return string.rep('&#32;', #spaces) end)
  return (value:gsub(' +$', function(spaces) return string.rep('&#32;', #spaces) end))
end

local function decode(value)
  value = value:gsub('<br%s*/?>', '\n'):gsub('\\(.)', function(char)
    return char:match('%p') and char or ('\\' .. char)
  end)
  return (value:gsub('&([^;]+);', function(entity)
    local named = { amp = '&', lt = '<', gt = '>', quot = '"', apos = "'", nbsp = vim.fn.nr2char(160) }
    if named[entity] then return named[entity] end
    local code = entity:match('^#(%d+)$') or entity:match('^#x(%x+)$')
    if not code then return '&' .. entity .. ';' end
    code = tonumber(code, entity:sub(1, 2) == '#x' and 16 or 10)
    assert(code and code <= 0x10ffff and not (code >= 0xd800 and code <= 0xdfff), 'Invalid character entity')
    return code < 128 and string.char(code) or vim.fn.nr2char(code)
  end))
end

local function number(value)
  assert(value:match('^[1-9]%d*$'), 'Invalid row coordinate')
  local result = tonumber(value)
  assert(result <= 1000000000, 'Coordinate exceeds document bounds')
  return result
end

local function column(value)
  assert(value:match('^[A-Z]+$'), 'Invalid column coordinate')
  local result = 0
  for index = 1, #value do result = result * 26 + value:byte(index) - 64 end
  assert(result <= 1000000000, 'Coordinate exceeds document bounds')
  return result
end

local function child_id(parent, row, col)
  return (parent == 'Root' and '' or (parent .. '-')) .. model.label(row, col)
end

local function coordinates(sheet)
  local rows, cols = {}, {}
  for key in pairs(sheet.cells) do
    local row, col = model.position(key)
    rows[row], cols[col] = true, true
  end
  local function sorted(values)
    local result = vim.tbl_keys(values)
    table.sort(result)
    return result
  end
  return sorted(rows), sorted(cols)
end

function M.encode(root)
  model.validate(root)
  assert(root.kind == 'sheet', 'Document root must be a sheet')
  if root.name == '' and not next(root.cells) then return '' end
  local lines = { '# Sheet Document', '', marker, '' }
  local function section(sheet, id)
    vim.list_extend(lines, { '## Sheet ' .. id, '', 'Name:' .. (sheet.name == '' and '' or (' ' .. encode(sheet.name))), '' })
    local rows, cols = coordinates(sheet)
    if #cols == 0 then cols = { 1 } end
    local header, divider = { 'Row' }, { '---' }
    for _, col in ipairs(cols) do
      header[#header + 1], divider[#divider + 1] = model.column(col), '---'
    end
    lines[#lines + 1] = '| ' .. table.concat(header, ' | ') .. ' |'
    lines[#lines + 1] = '| ' .. table.concat(divider, ' | ') .. ' |'
    local children = {}
    for _, row in ipairs(rows) do
      local fields = { tostring(row) }
      for _, col in ipairs(cols) do
        local cell, value = model.cell(sheet, row, col), ''
        if cell and cell.kind == 'text' then value = encode(cell.text)
        elseif cell then
          local target = child_id(id, row, col)
          value = '[Sheet ' .. target .. '](#sheet-' .. target:lower() .. ')'
          children[#children + 1] = { cell, target }
        end
        fields[#fields + 1] = value
      end
      lines[#lines + 1] = '| ' .. table.concat(fields, ' | ') .. ' |'
    end
    lines[#lines + 1] = ''
    for _, child in ipairs(children) do section(child[1], child[2]) end
  end
  section(root, 'Root')
  return table.concat(lines, '\n')
end

local function fields(line)
  line = vim.trim(line)
  assert(line:sub(1, 1) == '|' and line:sub(-1) == '|', 'Expected Markdown table row')
  local result, value, escaped = {}, {}, false
  for index = 2, #line do
    local char = line:sub(index, index)
    if char == '|' and not escaped then
      result[#result + 1], value = vim.trim(table.concat(value)), {}
    else value[#value + 1] = char end
    escaped = char == '\\' and not escaped
  end
  assert(#value == 0, 'Missing closing table separator')
  return result
end

function M.decode(raw)
  if raw:match('^%s*$') then return model.sheet() end
  local lines = vim.split(raw:gsub('\r\n', '\n'), '\n', { plain = true })
  local index, sections, references = 1, {}, {}
  local function next_line()
    while lines[index] and vim.trim(lines[index]) == '' do index = index + 1 end
    local line = lines[index]
    index = index + 1
    return line
  end
  assert(next_line() == '# Sheet Document' and next_line() == marker, 'Unsupported Markdown sheet format')
  while true do
    local heading = next_line()
    if not heading then break end
    local id = heading:match('^## Sheet ([A-Za-z%d%-]+)$')
    assert(id and not sections[id], 'Invalid or duplicate sheet section')
    if id ~= 'Root' then
      for _, position in ipairs(vim.split(id, '-', { plain = true })) do
        local col, row = position:match('^([A-Z]+)([1-9]%d*)$')
        assert(col and row, 'Invalid sheet section coordinate')
        column(col); number(row)
      end
    end
    local name = next_line()
    assert(name and (name == 'Name:' or name:sub(1, 6) == 'Name: '), 'Expected sheet name')
    local sheet = model.sheet(decode(name:sub(7)))
    sections[id] = sheet
    local header, divider = fields(assert(next_line(), 'Missing table header')), fields(assert(next_line(), 'Missing table separator'))
    assert(header[1] == 'Row' and #header >= 2 and #divider == #header, 'Invalid table header')
    local cols, seen_cols, seen_rows = {}, {}, {}
    for _, value in ipairs(divider) do
      local dashes = value:match('^:?(%-+):?$')
      assert(dashes and #dashes >= 3, 'Invalid table separator')
    end
    for at = 2, #header do
      local col = column(header[at])
      assert(not seen_cols[col], 'Duplicate column coordinate')
      seen_cols[col], cols[at] = true, col
    end
    while lines[index] and vim.trim(lines[index]):sub(1, 1) == '|' do
      local values = fields(lines[index])
      index = index + 1
      assert(#values == #header, 'Markdown table row has the wrong number of cells')
      local row = number(values[1])
      assert(not seen_rows[row], 'Duplicate row coordinate')
      seen_rows[row] = true
      for at = 2, #values do
        local target, anchor = values[at]:match('^%[Sheet ([A-Z%d%-]+)%]%([#]sheet%-([a-z%d%-]+)%)$')
        if target then
          assert(target == child_id(id, row, cols[at]) and anchor == target:lower(), 'Invalid nested sheet reference')
          references[#references + 1] = { sheet = sheet, key = model.key(row, cols[at]), target = target }
        else
          sheet.cells[model.key(row, cols[at])] = model.text(decode(values[at]))
        end
      end
    end
  end
  local root, incoming = sections.Root, {}
  assert(root, 'Missing root sheet section')
  for _, reference in ipairs(references) do
    assert(sections[reference.target] and not incoming[reference.target], 'Missing or duplicate nested sheet')
    reference.sheet.cells[reference.key], incoming[reference.target] = sections[reference.target], true
  end
  for id in pairs(sections) do assert(id == 'Root' or incoming[id], 'Unreferenced sheet section') end
  model.validate(root)
  return root
end

return M
