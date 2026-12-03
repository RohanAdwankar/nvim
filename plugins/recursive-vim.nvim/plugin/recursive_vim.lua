if vim.g.loaded_recursive_vim then return end
vim.g.loaded_recursive_vim = true
require('recursive_vim').setup()
