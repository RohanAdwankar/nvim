local M, model = {}, require('recursive_vim.model')
local document = require('recursive_vim.document')

local function text_width(value)
  return vim.fn.strdisplaywidth(' ' .. value) - 1
end

local function encode(value)
  value = value:gsub('\\', '\\\\'):gsub('│', '\\u2502'):gsub('%c', function(char)
    return ({ ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' })[char] or string.format('\\x%02X', char:byte())
  end)
  value = value:gsub('^ +', function(spaces) return string.rep('\\s', #spaces) end)
    :gsub(' +$', function(spaces) return string.rep('\\s', #spaces) end)
  return (value:gsub('^%[', '\\['))
end

local function decode(value)
  local parts, at = {}, 1
  while at <= #value do
    local escape = value:find('\\', at, true)
    if not escape then parts[#parts + 1] = value:sub(at); break end
    parts[#parts + 1] = value:sub(at, escape - 1)
    local code = value:sub(escape + 1, escape + 1)
    local literal = ({ n = '\n', r = '\r', t = '\t', s = ' ', ['['] = '[', ['\\'] = '\\' })[code]
    at = escape + 2
    if code == 'x' or code == 'u' then
      local count = code == 'x' and 2 or 4
      local hex = value:sub(at, at + count - 1)
      assert(#hex == count and hex:match('^%x+$'), 'Invalid table character escape')
      local number = tonumber(hex, 16)
      assert(number < 0xd800 or number > 0xdfff, 'Invalid Unicode character escape')
      literal = (code == 'x' or number < 128) and string.char(number) or vim.fn.nr2char(number)
      at = at + count
    end
    assert(literal, 'Invalid table text escape')
    parts[#parts + 1] = literal
  end
  return table.concat(parts)
end

function M.encode(root)
  model.validate(root)
  assert(root.kind == 'sheet', 'Document root must be a sheet')
  if root.name == '' and not next(root.cells) then return '' end
  local lines = {}
  local function section(sheet, id)
    if #lines > 0 then lines[#lines + 1] = '' end
    if id ~= 'Root' or sheet.name ~= '' then
      lines[#lines + 1] = 'Sheet ' .. id .. ':' .. (sheet.name == '' and '' or (' ' .. encode(sheet.name)))
    end
    local rows, cols = document.coordinates(sheet)
    if #cols == 0 then cols = { 1 } end
    local fields, children = { { 'Row' } }, {}
    for _, col in ipairs(cols) do fields[1][#fields[1] + 1] = model.column(col) end
    for _, row in ipairs(rows) do
      local values = { tostring(row) }
      for _, col in ipairs(cols) do
        local cell, value = model.cell(sheet, row, col), ''
        if cell and cell.kind == 'text' then value = encode(cell.text)
        elseif cell then
          local target = document.child_id(id, row, col)
          value = '[Sheet ' .. target .. ']'
          children[#children + 1] = { cell, target }
        end
        values[#values + 1] = value
      end
      fields[#fields + 1] = values
    end
    local widths, stroke_width = {}, vim.fn.strdisplaywidth('─')
    for _, values in ipairs(fields) do
      for col, value in ipairs(values) do widths[col] = math.max(widths[col] or 3, text_width(value)) end
    end
    for col, width in ipairs(widths) do widths[col] = math.ceil((width + 2) / stroke_width) * stroke_width - 2 end
    local function border(left, join, right)
      local parts = {}
      for _, width in ipairs(widths) do parts[#parts + 1] = string.rep('─', (width + 2) / stroke_width) end
      lines[#lines + 1] = left .. table.concat(parts, join) .. right
    end
    border('┌', '┬', '┐')
    for row, values in ipairs(fields) do
      local parts = {}
      for col, value in ipairs(values) do parts[col] = value .. string.rep(' ', widths[col] - text_width(value)) end
      lines[#lines + 1] = '│ ' .. table.concat(parts, ' │ ') .. ' │'
      if row == 1 then border('├', '┼', '┤') end
    end
    border('└', '┴', '┘')
    for _, child in ipairs(children) do section(child[1], child[2]) end
  end
  section(root, 'Root')
  return table.concat(lines, '\n') .. '\n'
end

local function border(line, left, join, right)
  assert(line and vim.startswith(line, left) and vim.endswith(line, right), 'Expected boxed table border')
  local widths = {}
  for _, part in ipairs(vim.split(line:sub(#left + 1, -#right - 1), join, { plain = true })) do
    assert(part ~= '' and part:gsub('─', '') == '' and vim.fn.strchars(part) >= 3, 'Invalid boxed table border')
    widths[#widths + 1] = vim.fn.strchars(part)
  end
  return widths
end

local function fields(line)
  assert(vim.startswith(line, '│') and vim.endswith(line, '│'), 'Expected boxed table row')
  return vim.tbl_map(vim.trim, vim.split(line:sub(#'│' + 1, -#'│' - 1), '│', { plain = true }))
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
  while true do
    local top = next_line()
    if not top then break end
    local id, name = top:match('^Sheet ([A-Za-z%d%-]+):(.*)$')
    if id then
      assert(name == '' or name:sub(1, 1) == ' ', 'Invalid sheet name separator')
      name, top = decode(name:sub(2)), next_line()
    else id, name = 'Root', '' end
    document.validate_id(id)
    assert(not sections[id], 'Duplicate sheet section')
    local sheet, widths = model.sheet(name), border(top, '┌', '┬', '┐')
    sections[id] = sheet
    local header = fields(assert(next_line(), 'Missing table header'))
    assert(header[1] == 'Row' and #header >= 2 and #header == #widths, 'Invalid table header')
    assert(vim.deep_equal(widths, border(next_line(), '├', '┼', '┤')), 'Inconsistent table separator')
    local cols, seen_cols, seen_rows = {}, {}, {}
    for at = 2, #header do
      local col = document.column(header[at])
      assert(not seen_cols[col], 'Duplicate column coordinate')
      cols[at], seen_cols[col] = col, true
    end
    while true do
      local line = assert(next_line(), 'Missing closing table border')
      if vim.startswith(line, '└') then
        assert(vim.deep_equal(widths, border(line, '└', '┴', '┘')), 'Inconsistent closing table border')
        break
      elseif vim.startswith(line, '├') then
        assert(vim.deep_equal(widths, border(line, '├', '┼', '┤')), 'Inconsistent row separator')
      else
        local values = fields(line)
        assert(#values == #header, 'Table row has the wrong number of cells')
        local row = document.number(values[1])
        assert(not seen_rows[row], 'Duplicate row coordinate')
        seen_rows[row] = true
        for at = 2, #values do
          local target = values[at]:match('^%[Sheet ([A-Z%d%-]+)%]$')
          local key = model.key(row, cols[at])
          if target then
            assert(target == document.child_id(id, row, cols[at]), 'Invalid nested sheet reference')
            references[#references + 1] = { sheet = sheet, key = key, target = target }
          else sheet.cells[key] = model.text(decode(values[at])) end
        end
      end
    end
  end
  return document.resolve(sections, references)
end

return M
