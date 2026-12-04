local M, model = {}, require('recursive_vim.model')

function M.number(value)
  assert(value:match('^[1-9]%d*$'), 'Invalid row coordinate')
  local result = tonumber(value)
  assert(result <= 1000000000, 'Coordinate exceeds document bounds')
  return result
end

function M.column(value)
  assert(value:match('^[A-Z]+$'), 'Invalid column coordinate')
  local result = 0
  for index = 1, #value do result = result * 26 + value:byte(index) - 64 end
  assert(result <= 1000000000, 'Coordinate exceeds document bounds')
  return result
end

function M.child_id(parent, row, col)
  return (parent == 'Root' and '' or (parent .. '-')) .. model.label(row, col)
end

function M.coordinates(sheet)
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

function M.validate_id(id)
  if id == 'Root' then return end
  for _, position in ipairs(vim.split(id, '-', { plain = true })) do
    local col, row = position:match('^([A-Z]+)([1-9]%d*)$')
    assert(col and row, 'Invalid sheet section coordinate')
    M.column(col); M.number(row)
  end
end

function M.resolve(sections, references)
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
