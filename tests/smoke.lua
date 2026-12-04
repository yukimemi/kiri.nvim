-- Run from the kiri.nvim repository after building or installing kiri:
-- nvim --headless -u NONE --cmd "set rtp+=." -l tests/smoke.lua
-- Set KIRI_BIN to the built executable when it is not on PATH.
local kiri = require("kiri")
local api = vim.api
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/files", "p")
vim.fn.writefile({ "[history]", "enabled = false" }, root .. "/config.toml")
vim.fn.writefile({ "file contents" }, root .. "/files/日本語 file.txt")
kiri.setup({ bin = vim.env.KIRI_BIN or "kiri", config = root .. "/config.toml" })

local function picker_buf(filetype)
  for _, win in ipairs(api.nvim_list_wins()) do
    local buf = api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == filetype then
      return buf
    end
  end
end

local function wait_for_results(expected)
  assert(
    vim.wait(5000, function()
      local buf = picker_buf("kiri_results")
      return buf and vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), expected)
    end, 10),
    "timed out waiting for picker results: " .. vim.inspect(expected)
  )
end

local function press(key)
  local prompt = assert(picker_buf("kiri_prompt"))
  for _, map in ipairs(api.nvim_buf_get_keymap(prompt, "i")) do
    if map.lhs:lower() == key:lower() then
      map.callback()
      return
    end
  end
  error("missing picker mapping " .. key)
end

local ok, err = xpcall(function()
  local first = { text = "same", payload = 1 }
  local second = { text = "same", payload = 2 }
  local selected
  kiri.pick({ first, second, "different" }, function(item)
    selected = item
  end, { query = "different", matcher = "exact", sort = "index:asc" })
  wait_for_results({ "different" })
  local prompt = assert(picker_buf("kiri_prompt"))
  api.nvim_buf_set_lines(prompt, 0, -1, false, { "same" })
  api.nvim_exec_autocmds("TextChanged", { buffer = prompt })
  wait_for_results({ "same", "same" })
  press("<C-n>")
  press("<CR>")
  assert(selected == second, "custom picker lost the selected item's identity")

  kiri.files({ cwd = root .. "/files", matcher = "exact", query = "file" })
  wait_for_results({ "日本語 file.txt" })
  press("<CR>")
  assert(vim.fn.fnamemodify(api.nvim_buf_get_name(0), ":t") == "日本語 file.txt")
  assert(api.nvim_buf_get_lines(0, 0, 1, false)[1] == "file contents")
end, debug.traceback)
kiri.shutdown()
vim.fn.delete(root, "rf")
if not ok then
  error(err)
end
