vim.g.mapleader = " "
vim.g.maplocalleader = " "
vim.opt.number            = true
vim.opt.relativenumber    = true
vim.opt.mouse             = "a"
vim.opt.clipboard         = "unnamedplus"
vim.opt.expandtab         = true
vim.opt.shiftwidth        = 2
vim.opt.tabstop           = 2
vim.opt.smartindent       = true
vim.opt.wrap              = false
vim.opt.foldmethod      = "indent"
vim.opt.foldlevelstart  = 99
vim.opt.spell = true
vim.opt.spelllang = { 'en_us' }

vim.cmd('syntax on')
vim.cmd('filetype plugin indent on')
vim.opt.synmaxcol = 200
local function format_jsonl(opts)
  opts = opts or {}

  if vim.fn.executable("jq") ~= 1 then
    vim.notify("jq is required to format jsonl", vim.log.levels.WARN)
    return
  end

  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  if table.concat(lines, ""):match("^%s*$") then
    return
  end

  local formatted = vim.fn.systemlist({ "jq", "." }, table.concat(lines, "\n"))
  if vim.v.shell_error ~= 0 then
    vim.notify("jsonl format failed: " .. table.concat(formatted, "\n"), vim.log.levels.ERROR)
    return
  end

  vim.api.nvim_buf_set_lines(0, 0, -1, false, formatted)

  if opts.keep_unmodified then
    vim.bo.modified = false
  end
end

vim.api.nvim_create_autocmd({ "BufRead", "BufNewFile" }, {
  pattern = { "*.jsonl", "*.ndjson" },
  callback = function()
    vim.bo.filetype = "jsonl"
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  pattern = "jsonl",
  callback = function()
    vim.bo.syntax = "json"
    vim.bo.formatprg = "jq ."
    vim.opt_local.foldmethod = "indent"
    vim.opt_local.foldlevel = 0
    vim.api.nvim_buf_create_user_command(0, "FormatJsonl", format_jsonl, {})
    vim.schedule(function()
      if vim.bo.filetype == "jsonl" and vim.bo.modifiable and not vim.bo.modified then
        format_jsonl({ keep_unmodified = true })
      end
    end)
  end,
})

vim.api.nvim_create_autocmd("BufWritePre", {
  pattern = { "*.jsonl", "*.ndjson" },
  callback = format_jsonl,
})
vim.api.nvim_set_keymap('i', 'jj', '<Esc>', { noremap = true, silent = true })
vim.cmd('cnoreabbrev W w')
vim.cmd('cnoreabbrev Wq wq')
vim.cmd('cnoreabbrev Q q')
vim.cmd('cnoreabbrev Qa qa')
vim.cmd('cnoreabbrev Wqa wqa')

local map = vim.keymap.set
-- Window navigation (normal mode)
map("n", "<leader>h", "<C-w>h")
map("n", "<leader>j", "<C-w>j")
map("n", "<leader>k", "<C-w>k")
map("n", "<leader>l", "<C-w>l")
-- Window navigation (terminal mode)
map("t", "jj", [[<C-\><C-n>]], { silent = true })
map("t", "<leader>h", [[<C-\><C-n><C-w>h]])
map("t", "<leader>j", [[<C-\><C-n><C-w>j]])
map("t", "<leader>k", [[<C-\><C-n><C-w>k]])
map("t", "<leader>l", [[<C-\><C-n><C-w>l]])
-- Open terminal split
map("n", "<leader>T", ":belowright split | terminal<CR>", { silent = true })
local function return_to_tmuxtui()
  if not vim.env.TMUX then
    vim.notify("not inside tmux", vim.log.levels.WARN)
    return
  end

  local function tmux_value(format)
    return vim.fn.system({ "tmux", "display-message", "-p", format }):gsub("%s+$", "")
  end

  vim.fn.system({ "tmux", "set-option", "-gq", "@tmuxtui-session", tmux_value("#{session_id}") })
  vim.fn.system({ "tmux", "set-option", "-gq", "@tmuxtui-window", tmux_value("#{window_id}") })
  vim.fn.system({ "tmux", "set-option", "-gq", "@tmuxtui-pane", tmux_value("#{pane_id}") })
  vim.fn.system({ "tmux", "detach-client" })
end
map({ "n", "t" }, "<leader>t", return_to_tmuxtui, { silent = true, desc = "return to tmuxtui" })
-- Buffer navigation
map("n", "<Space>n", "<C-i>")
map("n", "<Space>m", "<C-o>")
-- Open Panes
local function my_on_attach(bufnr)
  local api = require('nvim-tree.api')

  local function opts(desc)
    return { desc = 'nvim-tree: ' .. desc, buffer = bufnr, noremap = true, silent = true, nowait = true }
  end
  api.config.mappings.default_on_attach(bufnr)
  vim.keymap.set('n', 'v', api.node.open.vertical, opts('Open: Vertical Split'))
  vim.keymap.set('n', 's', api.node.open.horizontal, opts('Open: Horizontal Split'))
  vim.keymap.set('n', 't', api.node.open.tab, opts('Open: New Tab'))
  vim.keymap.set('n', 'o', api.fs.create, opts('Create'))
  vim.keymap.set('n', 'Y', api.fs.copy.absolute_path, opts('Copy Absolute Path'))
end

-- Scratch buffer for messing around
vim.api.nvim_create_user_command("Scratch", function()
  vim.cmd("enew")
  vim.opt_local.buftype = "nofile"
  vim.opt_local.bufhidden = "wipe"
  vim.opt_local.swapfile = false
end, {})

-- Bootstrap lazy.nvim
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.loop.fs_stat(lazypath) then
  vim.fn.system({
    "git",
    "clone",
    "--filter=blob:none",
    "https://github.com/folke/lazy.nvim.git",
    "--branch=stable", -- latest stable release
    lazypath,
  })
end
vim.opt.rtp:prepend(lazypath)

local follow_plugin_dir = vim.fn.stdpath("config") .. "/plugins/follow.nvim"

require("lazy").setup({
  {
    dir = vim.fn.stdpath("config") .. "/plugins/recursive-vim.nvim",
    name = "recursive-vim.nvim",
    config = function() require("recursive_vim").setup({ statusline = false }) end,
  },
  {
    dir = vim.fn.stdpath("config") .. "/plugins/diary.nvim",
    name = "diary.nvim",
    config = function() require("diary").setup() end,
  },
  {
    dir = follow_plugin_dir,
    name = "follow.nvim",
    config = function()
      local follow = require("follow")
      follow.setup()
      -- follow.start()
    end,
  },
  -- UI & navigation
  { "nvim-telescope/telescope.nvim", dependencies = { "nvim-lua/plenary.nvim" } },
  { "nvim-tree/nvim-tree.lua",    dependencies = { "nvim-tree/nvim-web-devicons" } },
  { "nvim-lualine/lualine.nvim",  dependencies = { "nvim-tree/nvim-web-devicons" } },
  { "lewis6991/gitsigns.nvim" },
  
  -- ─── LSP & Tooling ──────────────────────────────────────────────────────
  { "williamboman/mason.nvim",           build        = ":MasonUpdate" },
  { "williamboman/mason-lspconfig.nvim", dependencies = { "williamboman/mason.nvim", "neovim/nvim-lspconfig" } },
  { "neovim/nvim-lspconfig",             dependencies = { "williamboman/mason.nvim" } },

  -- ─── Treesitter (Enhanced Syntax) ───────────────────────────────────────
  {
    "nvim-treesitter/nvim-treesitter",
    branch = "main",
    build = function()
      require("nvim-treesitter").install({ "lua", "python", "go", "typescript", "markdown", "markdown_inline" }):wait(300000)
    end,
    config = function()
      vim.api.nvim_create_autocmd("FileType", {
        pattern = { "lua", "python", "go", "typescript", "markdown" },
        callback = function()
          vim.treesitter.start()
        end,
      })
    end,
  },

  -- dev tools
  -- {
  -- "CopilotC-Nvim/CopilotChat.nvim",
  --  dependencies = {
  --    "github/copilot.vim",
  --    "nvim-lua/plenary.nvim"
  --  }
  -- },
  {
    'MeanderingProgrammer/render-markdown.nvim',
    dependencies = { 'nvim-treesitter/nvim-treesitter', 'nvim-mini/mini.nvim' },            -- if you use the mini.nvim suite
    -- dependencies = { 'nvim-treesitter/nvim-treesitter', 'nvim-mini/mini.icons' },        -- if you use standalone mini plugins
    -- dependencies = { 'nvim-treesitter/nvim-treesitter', 'nvim-tree/nvim-web-devicons' }, -- if you prefer nvim-web-devicons
    ---@module 'render-markdown'
    ---@type render.md.UserConfig
    opts = {},
  }
  
})

-- Basic Colorscheme
vim.opt.background = "dark"
-- local default_colorschemes = { "habamax", "elflord", "evening", "industry", "koehler", "murphy", "pablo", "ron", "slate", "torte", "desert", "blue", "darkblue","retrobox","quiet"}
-- math.randomseed(os.time())
-- local chosen = default_colorschemes[math.random(#default_colorschemes)]
-- vim.cmd("colorscheme " .. chosen)
vim.cmd("colorscheme retrobox")

for _, group in ipairs({ "Normal", "NormalNC", "NormalFloat", "FloatBorder", "EndOfBuffer", "SignColumn", "LineNr", "FoldColumn", "NonText" }) do
  vim.api.nvim_set_hl(0, group, { bg = "none" })
end

-- Plugin Setups
local function show_recursive_status()
  return vim.api.nvim_win_get_config(0).relative == ""
end
local recursive_status = {
  lualine_c = { { function() return (vim.b.recursive_vim_status or {}).text or "" end, cond = show_recursive_status } },
  lualine_z = { { function() return (vim.b.recursive_vim_status or {}).position or "" end, cond = show_recursive_status } },
}
require("lualine").setup({
  options = { always_divide_middle = false },
  extensions = { {
    filetypes = { "recursive-vim", "recursive-vim-text" },
    sections = recursive_status,
    inactive_sections = vim.deepcopy(recursive_status),
  } },
})
vim.api.nvim_create_autocmd("User", {
  pattern = "RecursiveVimReplacePrompt",
  callback = function()
    require("lualine").refresh({ force = true, scope = "window", place = { "statusline" } })
  end,
})
require("nvim-tree").setup({
  git = {
    ignore = false,
  },
  filters = {
    dotfiles = false,
  },
  update_focused_file = { 
    enable = true
  },
  on_attach= my_on_attach,
})
require("gitsigns").setup()
-- require("CopilotChat").setup({
--   context = {"files"},
--   sticky = {"@claude-3.7-sonnet", "#files", "#buffers"},
-- })
--
map("n", ";c", "<cmd>CopilotChatToggle<CR>", { noremap = true, silent = true })

-- Telescope keymaps
map("n", "<leader>ff", require("telescope.builtin").find_files, {})
map("n", "<leader>fg", require("telescope.builtin").live_grep,   {})
map("n", "<leader>fb", require("telescope.builtin").buffers,     {})
map("n", "<leader>e", ":NvimTreeToggle<CR>",                    { silent = true })

-- Mason & LSPInstaller
require("mason").setup()
require("mason-lspconfig").setup({
  ensure_installed = { "gopls", "pyright", "ts_ls", "rust_analyzer" },
})

-- LSP configuration
local lspconfig = require("lspconfig")

local on_attach = function(client, bufnr)
  local bufmap = vim.api.nvim_buf_set_keymap
  local opts   = { noremap = true, silent = true }
  bufmap(bufnr, "n", "gd", "<cmd>lua vim.lsp.buf.definition()<CR>", opts)
  bufmap(bufnr, "n", "K",  "<cmd>lua vim.lsp.buf.hover()<CR>",      opts)
if client.server_capabilities.documentFormattingProvider then
  vim.api.nvim_create_autocmd("BufWritePre", {
    buffer = bufnr,
    callback = function()
      vim.lsp.buf.format()
    end,
  })
end
end

-- Python (Pyright)
lspconfig.pyright.setup({
  on_attach = on_attach,
})

-- Go (gopls)
lspconfig.gopls.setup({
  on_attach = on_attach,
  settings = {
    gopls = {
      analyses   = { unusedparams = true },
      staticcheck = true,
    },
  },
})

-- JavaScript/TypeScript (ts_ls)
lspconfig.ts_ls.setup({
  on_attach = on_attach,
})

-- Rust (rust_analyzer)
lspconfig.rust_analyzer.setup({
  on_attach = on_attach,
})
