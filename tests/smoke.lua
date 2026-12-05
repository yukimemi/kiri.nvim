-- Run from the kiri.nvim repository after building or installing kiri:
-- nvim --headless -u NONE --cmd "set rtp+=." -l tests/smoke.lua
-- Set KIRI_BIN to the built executable when it is not on PATH.
local kiri = require("kiri")
local api = vim.api
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/files", "p")
vim.fn.writefile({ "[history]", "enabled = false" }, root .. "/config.toml")
vim.fn.writefile({ "file contents" }, root .. "/files/日本語 file.txt")
vim.fn.mkdir(root .. "/tree/src", "p")
vim.fn.mkdir(root .. "/tree/docs", "p")
vim.fn.writefile({ "// header", "", "fn needle() {}", "// end" }, root .. "/tree/src/main.rs")
vim.fn.writefile({ "先頭", "第3回 議事録", "末尾" }, root .. "/tree/docs/日本語.txt")
-- The preview needs a wide enough editor.
vim.o.columns = 140
vim.o.lines = 40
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

local function floats()
  local count = 0
  for _, win in ipairs(api.nvim_list_wins()) do
    if api.nvim_win_get_config(win).relative ~= "" then
      count = count + 1
    end
  end
  return count
end

local function wait_for(what, predicate)
  assert(vim.wait(5000, predicate, 10), "timed out waiting for " .. what)
end

local function results()
  local buf = picker_buf("kiri_results")
  return buf and api.nvim_buf_get_lines(buf, 0, -1, false) or {}
end

-- The buffer of the preview window, once it shows something.
local function preview_buf()
  for _, win in ipairs(api.nvim_list_wins()) do
    local buf = api.nvim_win_get_buf(win)
    if vim.b[buf].kiri_preview ~= nil then
      return buf
    end
  end
end

local function cursor_in(name)
  return vim.fn.fnamemodify(api.nvim_buf_get_name(0), ":t") == name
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

  -- Live grep: the hit carries its file, line and column; the preview shows the
  -- hit's window with the line focused; accepting opens that exact position.
  kiri.grep({ cwd = root .. "/tree", query = "needle", matcher = "exact" })
  wait_for("grep hit", function()
    local lines = results()
    return #lines == 1 and lines[1]:find("main.rs:3: fn needle() {}", 1, true) ~= nil
  end)
  assert(floats() == 3, "preview window missing")
  wait_for("grep preview", function()
    local buf = preview_buf()
    return buf and api.nvim_buf_get_lines(buf, 0, -1, false)[3] == "fn needle() {}"
  end)
  local focus =
    api.nvim_buf_get_extmarks(preview_buf(), api.nvim_create_namespace("kiri_preview"), 0, -1, { details = true })
  local focused
  for _, mark in ipairs(focus) do
    if mark[4].line_hl_group then
      focused = mark[2] + 1
    end
  end
  assert(focused == 3, "preview did not focus the hit line")
  press("<CR>")
  assert(cursor_in("main.rs"), "grep did not open the hit file")
  assert(vim.deep_equal(api.nvim_win_get_cursor(0), { 3, 3 }), vim.inspect(api.nvim_win_get_cursor(0)))
  assert(floats() == 0, "picker windows left open")

  -- Romaji finds Japanese text through Migemo.
  kiri.grep({ cwd = root .. "/tree", query = "giji", matcher = "fuzzy_migemo" })
  wait_for("migemo grep hit", function()
    local lines = results()
    return #lines == 1 and lines[1]:find("議事録", 1, true) ~= nil
  end)
  press("<CR>")
  assert(cursor_in("日本語.txt"), "grep did not open the Japanese file")
  assert(vim.deep_equal(api.nvim_win_get_cursor(0), { 2, 8 }), vim.inspect(api.nvim_win_get_cursor(0)))

  -- The files picker previews from the top; <M-p> toggles the preview window.
  kiri.files({ cwd = root .. "/tree/src", query = "main", matcher = "exact" })
  wait_for("file result", function()
    return #results() == 1
  end)
  wait_for("file preview", function()
    local buf = preview_buf()
    return buf and api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "// header"
  end)
  press("<M-p>")
  assert(floats() == 2, "preview did not hide")
  press("<M-p>")
  assert(floats() == 3, "preview did not return")
  wait_for("preview after toggle", function()
    local buf = preview_buf()
    return buf and api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "// header"
  end)
  press("<Esc>")
  assert(floats() == 0, "picker windows left open")

  -- A preview that arrives after its picker closed is dropped without error.
  kiri.files({ cwd = root .. "/tree/src", query = "main", matcher = "exact" })
  wait_for("file result", function()
    return #results() == 1
  end)
  press("<Esc>")
  vim.wait(200)
  assert(floats() == 0 and preview_buf() == nil, "stale preview survived its picker")
end, debug.traceback)
kiri.shutdown()
vim.fn.delete(root, "rf")
if not ok then
  error(err)
end
