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

vim.api.nvim_create_user_command("KiriGitFiles", function(command)
  require("kiri").git_files({ cwd = command.fargs[1] })
end, { nargs = "?", complete = "dir", desc = "Find tracked Git files with kiri" })

vim.api.nvim_create_user_command("KiriPick", function(command)
  local name, root = unpack(command.fargs)
  if #command.fargs > 2 then
    error("Usage: KiriPick {name} [directory]")
  end
  require("kiri").source(name, { cwd = root })
end, { nargs = "+", desc = "Open a named kiri source" })

vim.api.nvim_create_user_command("KiriBuffers", function()
  require("kiri").buffers()
end, { desc = "Find buffers with kiri" })

vim.api.nvim_create_user_command("KiriDiagnostics", function()
  require("kiri").diagnostics()
end, { desc = "Find diagnostics with kiri" })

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
