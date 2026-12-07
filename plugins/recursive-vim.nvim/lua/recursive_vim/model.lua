local M = {}

function M.sheet(name)
  return { kind = 'sheet', name = name or '', cells = {} }
end

function M.key(row, col)
  return row .. ':' .. col
end

function M.position(key)
  local split = assert(key:find(':', 1, true), 'Invalid cell position')
  return tonumber(key:sub(1, split - 1)), tonumber(key:sub(split + 1))
end

function M.cell(node, row, col)
  if not node then return nil end
  if node.kind == 'sheet' then return node.cells[M.key(row, col)] end
  if row == 1 and col == 1 then return node end
end

function M.get(root, path)
  local node = root
  for _, pos in ipairs(path) do node = M.cell(node, pos[1], pos[2]) end
  return node
end

-- Virtual origin edits preserve a scalar; only structural content promotes it.
function M.set(node, path, value, index)
  index = index or 1
  if index > #path then return value end
  local pos = path[index]
  local child = M.set(M.cell(node, pos[1], pos[2]), path, value, index + 1)
  if not node or node.kind == 'text' then
    if pos[1] == 1 and pos[2] == 1 and (not child or child.kind == 'text') then return child end
    if not child then return node end
    local sheet = M.sheet()
    if node then sheet.cells['1:1'] = node end
    node = sheet
  else
    node = vim.deepcopy(node)
  end
  node.cells[M.key(pos[1], pos[2])] = child
  return node
end

function M.text(value)
  if value ~= '' then return { kind = 'text', text = value } end
end

function M.extent(node)
  local rows, cols = 1, 1
  if node and node.kind == 'sheet' then
    for key in pairs(node.cells) do
      local row, col = M.position(key)
      rows, cols = math.max(rows, row), math.max(cols, col)
    end
  end
  return rows, cols
end

function M.shift(node, axis, at, delta, count)
  if not node then return nil end
  count = count or 1
  local source = node.kind == 'sheet' and node or { cells = { ['1:1'] = node } }
  local result, changed = M.sheet(source.name), false
  for key, child in pairs(source.cells) do
    local row, col = M.position(key)
    local pos = { row, col }
    if pos[axis] >= at then
      changed = true
      if delta < 0 and pos[axis] < at + count then child = nil else pos[axis] = pos[axis] + delta * count end
    end
    if child then result.cells[M.key(pos[1], pos[2])] = child end
  end
  return changed and result or node
end

function M.column(col)
  local label = ''
  repeat
    col = col - 1
    label = string.char(65 + col % 26) .. label
    col = math.floor(col / 26)
  until col == 0
  return label
end

function M.label(row, col)
  return M.column(col) .. row
end

function M.contains(area, row, col)
  return row >= area[1] and row <= area[3] and col >= area[2] and col <= area[4]
    and (not area.linear or ((row ~= area[1] or col >= area.first_col) and (row ~= area[3] or col <= area.last_col)))
end

function M.block(node, area)
  local block = { rows = area[3] - area[1] + 1, cols = area[4] - area[2] + 1, cells = {} }
  if area.linear then
    block.rows, block.cols = 1, (area[3] - area[1]) * area[4] + area.last_col - area.first_col + 1
    assert(block.cols <= 1000000000, 'Linear cell range exceeds register bounds')
  end
  local cells = node and (node.kind == 'sheet' and node.cells or { ['1:1'] = node }) or {}
  for key, cell in pairs(cells) do
    local row, col = M.position(key)
    if M.contains(area, row, col) then
      local r, c = row - area[1] + 1, col - area[2] + 1
      if area.linear then r, c = 1, (row - area[1]) * area[4] + col - area.first_col + 1 end
      block.cells[M.key(r, c)] = vim.deepcopy(cell)
    end
  end
  return block
end

function M.clear(node, area)
  if not node then return nil end
  if node.kind == 'text' then
    if M.contains(area, 1, 1) then return nil end
    return node
  end
  local result = vim.deepcopy(node)
  for key in pairs(result.cells) do
    local row, col = M.position(key)
    if M.contains(area, row, col) then result.cells[key] = nil end
  end
  return result
end

function M.paste(node, row, col, block)
  local cleared = M.clear(node, { row, col, row + block.rows - 1, col + block.cols - 1 })
  local result = cleared and cleared.kind == 'sheet' and cleared or M.sheet()
  if cleared and cleared.kind == 'text' then result.cells['1:1'] = cleared end
  for key, cell in pairs(block.cells) do
    local r, c = M.position(key)
    result.cells[M.key(row + r - 1, col + c - 1)] = vim.deepcopy(cell)
  end
  local origin = result.cells['1:1']
  if (not node or node.kind == 'text') and vim.tbl_count(result.cells) == (origin and 1 or 0)
    and (not origin or origin.kind == 'text') then return origin end
  return result
end

function M.fill(node, area, transform, populated_only)
  local result = node and node.kind == 'sheet' and vim.deepcopy(node) or M.sheet()
  if node and node.kind == 'text' then result.cells['1:1'] = vim.deepcopy(node) end
  if populated_only then
    for key, cell in pairs(result.cells) do
      local row, col = M.position(key)
      if M.contains(area, row, col) then result.cells[key] = transform(cell) end
    end
  else
    for row = area[1], area[3] do for col = area[2], area[4] do
      if M.contains(area, row, col) then local key = M.key(row, col); result.cells[key] = transform(result.cells[key]) end
    end end
  end
  local origin = result.cells['1:1']
  if (not node or node.kind == 'text') and vim.tbl_count(result.cells) == (origin and 1 or 0)
    and (not origin or origin.kind == 'text') then return origin end
  return result
end

function M.validate(node)
  assert(type(node) == 'table', 'Invalid cell')
  if node.kind == 'text' then
    assert(type(node.text) == 'string' and node.text ~= '' and node.cells == nil and node.name == nil, 'Invalid text cell')
  else
    assert(node.kind == 'sheet' and type(node.name) == 'string' and type(node.cells) == 'table' and node.text == nil, 'Invalid sheet')
    for key, child in pairs(node.cells) do
      assert(type(key) == 'string', 'Invalid coordinate')
      local row, col = M.position(key)
      assert(row and col and row >= 1 and col >= 1 and row % 1 == 0 and col % 1 == 0
        and row <= 1000000000 and col <= 1000000000 and M.key(row, col) == key, 'Invalid coordinate')
      M.validate(child)
    end
  end
end

return M
