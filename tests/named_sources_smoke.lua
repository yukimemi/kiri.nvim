-- Use a Kiri worker supporting named sources (set KIRI_BIN if not on PATH).
local api = vim.api
local kiri = require("kiri")
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local file = vim.fs.joinpath(root, "notes.txt")
local config = vim.fs.joinpath(root, "config.toml")
vim.fn.writefile({ "notes contents" }, file)
vim.fn.writefile({ "notes.txt" }, vim.fs.joinpath(root, "notes.list"))
vim.fn.writefile({
  "[history]",
  "enabled = false",
  "[sources.notes]",
  'kind = "path_list"',
  'file = "notes.list"',
}, config)

vim.o.columns, vim.o.lines = 140, 40
kiri.setup({ bin = vim.env.KIRI_BIN or "kiri", config = config, initial_mode = "normal" })
local ok, err = xpcall(function()
  vim.cmd.runtime("plugin/kiri.lua")
  vim.cmd("KiriPick notes " .. vim.fn.fnameescape(root))
  assert(
    vim.wait(3000, function()
      for _, win in ipairs(api.nvim_list_wins()) do
        local buf = api.nvim_win_get_buf(win)
        if vim.b[buf].kiri_preview and api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "notes contents" then
          return true
        end
      end
    end, 10),
    "named path did not render a file preview"
  )
  for _, map in ipairs(api.nvim_buf_get_keymap(0, "n")) do
    if map.lhs:lower() == "<cr>" then
      map.callback()
      break
    end
  end
  assert(api.nvim_get_current_buf() == vim.fn.bufnr(file), "named path did not open its file")
end, debug.traceback)
kiri.shutdown()
vim.fn.delete(root, "rf")
if not ok then
  error(err)
end
