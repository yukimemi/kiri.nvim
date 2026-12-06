if vim.g.loaded_kiri then
  return
end
vim.g.loaded_kiri = true

vim.api.nvim_create_user_command("KiriFiles", function(command)
  require("kiri").files({ cwd = command.fargs[1] })
end, { nargs = "?", complete = "dir", desc = "Find files with kiri" })

vim.api.nvim_create_user_command("KiriGrep", function(command)
  require("kiri").grep({ cwd = command.fargs[1] })
end, { nargs = "?", complete = "dir", desc = "Live grep with kiri" })

vim.api.nvim_create_user_command("KiriResume", function()
  require("kiri").resume()
end, { desc = "Resume the last kiri picker" })

vim.api.nvim_create_autocmd("VimLeavePre", {
  group = vim.api.nvim_create_augroup("KiriWorker", { clear = true }),
  callback = function()
    if package.loaded.kiri then
      package.loaded.kiri.shutdown()
    end
  end,
})
