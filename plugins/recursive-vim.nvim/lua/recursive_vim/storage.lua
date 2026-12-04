local M, model = {}, require('recursive_vim.model')
local uv = vim.uv
local function readable(path) return path:sub(-6) == '.sheet' end

function M.read(path)
  local fd, err = io.open(path, 'rb')
  if not fd then
    if uv.fs_stat(path) then error(err) end
    local _, staterr, code = uv.fs_stat(path)
    assert(code == 'ENOENT', staterr or err)
    return model.sheet(), nil
  end
  local raw = fd:read('*a')
  fd:close()
  if readable(path) then
    local format = raw:match('^%s*# Sheet Document') and 'markdown' or 'boxed'
    return require('recursive_vim.' .. format).decode(raw), raw
  end
  local document = vim.json.decode(raw)
  assert(document.format == 'recursive-vim' and document.version == 1, 'Unsupported sheet file')
  model.validate(document.root)
  assert(document.root.kind == 'sheet', 'Document root must be a sheet')
  return document.root, raw
end

function M.write(path, root, baseline, force)
  model.validate(root)
  assert(root.kind == 'sheet', 'Document root must be a sheet')
  if not force then
    local _, current = M.read(path)
    assert(current == baseline, 'File changed on disk; use :w! to overwrite')
  end
  local raw = readable(path) and require('recursive_vim.boxed').encode(root)
    or (vim.json.encode({ format = 'recursive-vim', version = 1, root = root }) .. '\n')
  local temporary = path .. '.tmp.' .. uv.os_getpid() .. '.' .. uv.hrtime()
  local stat = uv.fs_stat(path)
  local fd, err = uv.fs_open(temporary, 'wx', stat and stat.mode or 384)
  assert(fd, err)
  local ok, failure = pcall(function()
    local offset = 0
    while offset < #raw do
      local written, writeerr = uv.fs_write(fd, raw:sub(offset + 1), offset)
      assert(written and written > 0, writeerr or 'Incomplete write')
      offset = offset + written
    end
    if stat then assert(uv.fs_fchmod(fd, stat.mode % 512)) end
    assert(uv.fs_fsync(fd))
    assert(uv.fs_close(fd))
    fd = nil
    assert(uv.fs_rename(temporary, path))
  end)
  if fd then uv.fs_close(fd) end
  if not ok then uv.fs_unlink(temporary); error(failure) end
  return raw
end

return M
