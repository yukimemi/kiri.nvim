-- Run from the kiri.nvim repository after building or installing kiri:
-- nvim --headless -u NONE --cmd "set rtp+=." -l tests/smoke.lua
-- Set KIRI_BIN to the built executable when it is not on PATH.
local kiri = require("kiri")
local api = vim.api
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/files", "p")
vim.fn.writefile({ "[history]", "enabled = false" }, root .. "/config.toml")
vim.fn.writefile({ "file contents" }, root .. "/files/日本語 file.txt")
local long_file = {}
for i = 1, 120 do
  long_file[i] = "line " .. i
end
vim.fn.writefile(long_file, root .. "/files/long.txt")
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

local function press(key, mode)
  local prompt = assert(picker_buf("kiri_prompt"))
  for _, map in ipairs(api.nvim_buf_get_keymap(prompt, mode or "i")) do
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

local child
local function child_lua(code, ...)
  return vim.rpcrequest(child, "nvim_exec_lua", code, { ... })
end

local function child_press(keys)
  vim.rpcrequest(child, "nvim_input", keys)
end

local function child_mode(mode)
  wait_for("child mode " .. mode, function()
    return child_lua("return vim.api.nvim_get_mode().mode") == mode
  end)
end

local function child_closed()
  wait_for("child picker closed", function()
    return child_lua("return vim.bo.filetype ~= 'kiri_prompt'")
  end)
end

local function test_modes()
  child = vim.fn.jobstart({ vim.v.progpath, "--headless", "--embed", "-u", "NONE" }, { rpc = true })
  assert(child > 0)
  child_lua(
    [[
    vim.opt.runtimepath:prepend(vim.fn.getcwd())
    kiri = require("kiri")
    kiri.setup(...)
    function pick_mode(opts)
      kiri.pick({ "first", "second", "third" }, function(item)
        selected = item
      end, opts)
    end
    pick_mode()
  ]],
    { bin = vim.env.KIRI_BIN or "kiri", config = root .. "/config.toml" }
  )
  child_mode("i")
  child_press("jkiaqggG")
  wait_for("insert text", function()
    return child_lua("return vim.api.nvim_get_current_line()") == "jkiaqggG"
  end)
  child_press("<Esc>")
  child_mode("n")
  assert(child_lua("return vim.bo.filetype") == "kiri_prompt")
  child_press("i")
  child_mode("i")
  child_press("<Esc>")
  child_mode("n")
  child_press("a")
  child_mode("i")
  child_press("<Esc><Esc>")
  child_closed()

  child_lua([[kiri.setup({ initial_mode = "normal" }); pick_mode({ sort = "index:asc" })]])
  child_mode("n")
  assert(child_lua("return vim.bo.filetype") == "kiri_prompt")
  wait_for("child results", function()
    return child_lua([[
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[buf].filetype == "kiri_results" then
          return vim.api.nvim_buf_get_lines(buf, 0, -1, false)[3] == "third"
        end
      end
      error(vim.api.nvim_exec2("messages", { output = true }).output)
    ]])
  end)
  child_mode("n")
  child_press("jjk<CR>")
  child_closed()
  assert(child_lua("return selected") == "second", "normal navigation selected the wrong item")

  -- Five visible rows and more than three pages of results.
  for _, case in ipairs({
    { "G", 20, 20, 16 },
    { "Ggg", 20, 1, 1 },
    { "<C-f>", 20, 6, 6 },
    { "<C-f><C-f><C-b>", 20, 6, 6 },
    { "G<C-b>", 20, 15, 11 },
    { "G<C-f>", 20, 20, 16 },
    { "gg<C-b>", 20, 1, 1 },
    { "<C-d>", 20, 3, 3 },
    { "<C-d><C-d><C-u>", 20, 3, 3 },
    { "G<C-u>", 20, 18, 14 },
    { "G<C-d>", 20, 20, 16 },
    { "gg<C-u>", 20, 1, 1 },
    { "<C-d><C-u>", 1, 1, 1 },
    { "<C-d>", 20, 2, 2, 1 },
    { "<C-d><C-u>", 20, 1, 1, 1 },
    { "Ggg<C-f><C-b>", 1, 1, 1 },
  }) do
    local keys, count, expected, top, rows = unpack(case)
    rows = rows or 5
    child_lua(
      [[
      local count, rows = ...
      local items = {}
      for i = 1, count do
        items[i] = ("item %02d"):format(i)
      end
      selected = nil
      kiri.pick(items, function(item)
        selected = item
      end, { height = rows + 5, sort = "index:asc" })
    ]],
      count,
      rows
    )
    wait_for("child page results", function()
      return child_lua(
        [[
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "kiri_results" then
            return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, 1, false)[1] == "item 01"
              and vim.api.nvim_win_get_height(win) == ...
          end
        end
        ]],
        rows
      )
    end)
    child_mode("n")
    child_press(keys)
    wait_for("child page top", function()
      return child_lua([[
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          if vim.bo[buf].filetype == "kiri_results" then
            return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
          end
        end
      ]]) == ("item %02d"):format(top)
    end)
    child_press("<CR>")
    child_closed()
    assert(child_lua("return selected") == ("item %02d"):format(expected), keys .. " selected the wrong item")
  end

  child_lua([[pick_mode({ query = "no match", matcher = "exact" })]])
  wait_for("empty child results", function()
    return child_lua([[
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[buf].filetype == "kiri_results" then
          return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "No matches"
        end
      end
    ]])
  end)
  child_press("ggG<C-f><C-b><C-d><C-u><CR>")
  child_mode("n")
  assert(child_lua("return vim.bo.filetype") == "kiri_prompt", "empty navigation closed the picker")
  child_press("q")
  child_closed()

  child_lua([[pick_mode({ initial_mode = "insert" })]])
  child_mode("i")
  child_press("<C-c>")
  child_closed()
  child_lua([[kiri.setup({ initial_mode = "insert" }); pick_mode({ initial_mode = "normal" })]])
  child_mode("n")
  child_press("q")
  child_closed()
  child_lua([[pick_mode({ initial_mode = "normal" })]])
  child_mode("n")
  child_press("<C-c>")
  child_closed()
end

local ok, err = xpcall(function()
  test_modes()
  local function check_list_size(width, height)
    local win = vim.fn.bufwinid(assert(picker_buf("kiri_results")))
    assert(api.nvim_win_get_width(win) == width, "incorrect picker width")
    assert(api.nvim_win_get_height(win) == height, "incorrect picker height")
  end
  kiri.setup({ width = 0.5, height = 0.5 })
  kiri.pick({ "resize" }, function() end)
  wait_for_results({ "resize" })
  check_list_size(68, math.floor((40 - vim.o.cmdheight) * 0.5) - 5)
  vim.o.columns = 100
  vim.o.lines = 30
  api.nvim_exec_autocmds("VimResized", {})
  check_list_size(48, math.floor((30 - vim.o.cmdheight) * 0.5) - 5)
  press("<C-c>")
  vim.o.columns = 140
  vim.o.lines = 40
  kiri.setup({ width = 0.9, height = 0.9 })

  local first = { text = "same", payload = 1, target = { bufnr = 0, line = "production" } }
  local second = { text = "same", payload = 2, target = "staging" }
  local different = setmetatable({ text = "different" }, {
    __index = function(_, key)
      error("unknown field " .. key)
    end,
  })
  local selected
  kiri.pick({ first, second, different }, function(item)
    selected = item
  end, { query = "different", matcher = "exact", sort = "index:asc" })
  wait_for_results({ "different" })
  local prompt = assert(picker_buf("kiri_prompt"))
  api.nvim_buf_set_lines(prompt, 0, -1, false, { "same" })
  api.nvim_exec_autocmds("TextChanged", { buffer = prompt })
  wait_for_results({ "same", "same" })
  assert(floats() == 2, "legacy metadata opened a preview")
  press("<C-n>")
  press("<CR>")
  assert(selected == second, "custom picker lost the selected item's identity")

  local original_select = vim.ui.select
  kiri.setup({ ui_select = true })
  local choices = { first, "別の候補", second, false }
  local calls = {}
  local function chosen(item, index)
    calls[#calls + 1] = { item = item, index = index }
  end
  local function select_items()
    vim.ui.select(choices, {
      prompt = "Choose an action",
      width = 80,
      height = 24,
      format_item = function(item)
        return type(item) == "table" and item.text or tostring(item)
      end,
    }, chosen)
    wait_for_results({ "same", "別の候補", "same", "false" })
    check_list_size(78, 19)
  end
  select_items()
  assert(api.nvim_win_get_config(0).title[1][1]:find("Choose an action", 1, true))
  press("<C-n>")
  press("<C-n>")
  press("<CR>")
  assert(#calls == 1 and calls[1].item == second and calls[1].index == 3)
  assert(floats() == 0)

  select_items()
  press("<C-n>")
  press("<C-n>")
  press("<C-n>")
  press("<CR>")
  assert(#calls == 2 and calls[2].item == false and calls[2].index == 4)

  select_items()
  press("<C-c>")
  wait_for("cancel callback", function()
    return #calls == 3
  end)
  assert(next(calls[3]) == nil and floats() == 0)

  select_items()
  api.nvim_win_close(0, true)
  wait_for("window close callback", function()
    return #calls == 4
  end)
  assert(next(calls[4]) == nil and floats() == 0)

  select_items()
  select_items()
  wait_for("replaced picker callback", function()
    return #calls == 5
  end)
  assert(next(calls[5]) == nil and floats() == 2)
  press("<CR>")
  assert(#calls == 6 and calls[6].item == first and calls[6].index == 1)
  kiri.setup({ ui_select = false })
  assert(vim.ui.select == original_select)
  -- A one-shot select must not replace the last custom picker or replay its callback.
  selected = nil
  kiri.resume()
  assert(api.nvim_buf_get_lines(assert(picker_buf("kiri_prompt")), 0, -1, false)[1] == "same")
  wait_for_results({ "same", "same" })
  press("<CR>")
  assert(selected == second and #calls == 6, "resume lost custom item identity or replayed a select")

  local deploy = { text = "Deploy", target = "staging" }
  kiri.pick({ deploy }, function(item)
    selected = item
  end, { preview = false })
  wait_for_results({ "Deploy" })
  press("<CR>")
  assert(selected == deploy, "custom picker with preview disabled lost the selected item's identity")

  kiri.files({ cwd = root .. "/files", matcher = "exact", query = "file" })
  wait_for_results({ "日本語 file.txt" })
  press("<CR>")
  assert(vim.fn.fnamemodify(api.nvim_buf_get_name(0), ":t") == "日本語 file.txt")
  assert(api.nvim_buf_get_lines(0, 0, 1, false)[1] == "file contents")

  local cwd = vim.fn.getcwd()
  vim.cmd.cd(root .. "/tree")
  kiri.resume()
  wait_for_results({ "日本語 file.txt" })
  press("<CR>")
  assert(cursor_in("日本語 file.txt"), "resume did not preserve the original search directory")
  vim.cmd.cd(cwd)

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

  kiri.grep({ cwd = root .. "/tree", query = "//", matcher = "exact" })
  wait_for("two grep hits", function()
    return #results() == 2
  end)
  local second_hit = results()[2]
  press("<C-n>")
  press("<M-p>")
  press("<C-c>")
  vim.cmd.runtime("plugin/kiri.lua")
  vim.cmd.KiriResume()
  wait_for("resumed grep hits", function()
    return #results() == 2
  end)
  assert(floats() == 2, "resume lost the preview setting")
  press("<CR>")
  local line = tonumber(second_hit:match(":(%d+):"))
  assert(cursor_in("main.rs") and api.nvim_win_get_cursor(0)[1] == line, "resume lost the selected grep hit")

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
  kiri.files({ cwd = root .. "/tree/src", query = "main", matcher = "exact", width = 100, height = 24 })
  wait_for("file result", function()
    return #results() == 1
  end)
  wait_for("file preview", function()
    local buf = preview_buf()
    return buf and api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "// header"
  end)
  check_list_size(43, 19)
  press("<M-p>")
  assert(floats() == 2, "preview did not hide")
  check_list_size(98, 19)
  press("<M-p>")
  assert(floats() == 3, "preview did not return")
  check_list_size(43, 19)
  wait_for("preview after toggle", function()
    local buf = preview_buf()
    return buf and api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "// header"
  end)
  press("<Esc>", "n")
  assert(floats() == 0, "picker windows left open")

  -- Expanding the editor must fetch enough preview lines for the same hit.
  kiri.files({ cwd = root .. "/files", query = "long", matcher = "exact" })
  wait_for("long file preview", function()
    local buf = preview_buf()
    return buf and api.nvim_buf_line_count(buf) >= 20
  end)
  local old_count = api.nvim_buf_line_count(assert(preview_buf()))
  local preview_win = vim.fn.bufwinid(assert(preview_buf()))
  press("<C-d>")
  local scrolled_row = api.nvim_win_get_cursor(preview_win)[1]
  assert(scrolled_row > 1, "preview did not scroll")
  press("<C-d>", "n")
  assert(api.nvim_win_get_cursor(preview_win)[1] == scrolled_row, "normal Ctrl-d scrolled the preview")
  press("<C-u>", "n")
  assert(api.nvim_win_get_cursor(preview_win)[1] == scrolled_row, "normal Ctrl-u scrolled the preview")
  press("<C-u>")
  assert(api.nvim_win_get_cursor(preview_win)[1] < scrolled_row, "insert Ctrl-u did not scroll the preview")
  press("<C-d>")
  scrolled_row = api.nvim_win_get_cursor(preview_win)[1]
  vim.o.lines = 80
  api.nvim_exec_autocmds("VimResized", {})
  assert(vim.fn.bufwinid(assert(preview_buf())) == preview_win)
  local grown_height = api.nvim_win_get_height(preview_win)
  assert(grown_height > old_count, "preview resize did not grow beyond the first response")
  wait_for("expanded preview contents", function()
    return api.nvim_buf_line_count(assert(preview_buf())) >= grown_height
  end)
  assert(api.nvim_win_get_cursor(preview_win)[1] == scrolled_row, "preview resize reset the scroll position")
  local expanded_count = api.nvim_buf_line_count(assert(preview_buf()))
  api.nvim_win_call(preview_win, function()
    vim.cmd.normal({ args = { "G" }, bang = true })
  end)
  local expanded_row = api.nvim_win_get_cursor(preview_win)[1]
  assert(expanded_row > old_count, "preview did not scroll beyond the original slice")
  vim.o.lines = 40
  api.nvim_exec_autocmds("VimResized", {})
  assert(not vim.wait(200, function()
    return api.nvim_buf_line_count(assert(preview_buf())) < expanded_count
  end, 10), "shrinking the preview discarded loaded lines")
  assert(api.nvim_win_get_cursor(preview_win)[1] == expanded_row, "shrinking the preview reset the scroll position")
  press("<C-c>")

  -- A preview that arrives after its picker closed is dropped without error.
  kiri.files({ cwd = root .. "/tree/src", query = "main", matcher = "exact" })
  wait_for("file result", function()
    return #results() == 1
  end)
  press("<C-c>")
  vim.wait(200)
  assert(floats() == 0 and preview_buf() == nil, "stale preview survived its picker")

  local function wait_for_preview_line(line)
    wait_for("preview containing " .. line, function()
      local buf = preview_buf()
      return buf and vim.tbl_contains(api.nvim_buf_get_lines(buf, 0, -1, false), line)
    end)
  end

  local target_file = root .. "/tree/src/main.rs"
  local missing = root .. "/files/missing.txt"
  local same = {
    { text = "same target", target = { path = missing } },
    { text = "same target", target = { path = target_file, line = 3, column = 4 } },
  }
  kiri.pick(same, { empty_query_sort = "index:asc" })
  wait_for_results({ "same target", "same target" })
  wait_for("missing file preview", function()
    local buf = preview_buf()
    return buf and api.nvim_buf_get_lines(buf, 0, 1, false)[1]:match("^%[error:")
  end)
  press("<C-n>")
  wait_for_preview_line("fn needle() {}")
  press("<CR>")
  assert(cursor_in("main.rs") and vim.deep_equal(api.nvim_win_get_cursor(0), { 3, 3 }))
  kiri.resume()
  wait_for_results({ "same target", "same target" })
  wait_for_preview_line("fn needle() {}")
  press("<C-c>")

  local bufnr = api.nvim_get_current_buf()
  api.nvim_buf_set_lines(bufnr, 2, 3, false, { "unsaved text is what we want" })
  -- Switch away so this tests jumping into a buffer, not only moving its cursor.
  local unnamed = api.nvim_create_buf(true, false)
  api.nvim_buf_set_lines(unnamed, 0, -1, false, { "unsaved unnamed buffer" })
  api.nvim_set_current_buf(unnamed)
  kiri.buffers({ query = "main.rs", matcher = "exact" })
  wait_for_preview_line("unsaved text is what we want")
  press("<CR>")
  assert(api.nvim_get_current_buf() == bufnr)
  api.nvim_set_current_buf(unnamed)
  local custom_target = { text = "Open unsaved file", target = { bufnr = bufnr } }
  kiri.pick({ custom_target }, function(item)
    selected = item
  end)
  wait_for_results({ "Open unsaved file" })
  wait_for_preview_line("unsaved text is what we want")
  press("<CR>")
  assert(selected == custom_target and api.nvim_get_current_buf() == unnamed)

  kiri.buffers({ query = "#" .. unnamed, matcher = "exact" })
  wait_for_preview_line("unsaved unnamed buffer")
  press("<CR>")
  assert(api.nvim_get_current_buf() == unnamed)

  local diag_ns = api.nvim_create_namespace("kiri-smoke-diagnostics")
  vim.diagnostic.set(diag_ns, bufnr, {
    { lnum = 2, col = 8, message = "diagnostic needle", severity = vim.diagnostic.severity.ERROR },
    { lnum = 1, col = 0, message = "diagnostic warning", severity = vim.diagnostic.severity.WARN },
  })
  kiri.diagnostics({ query = "diagnostic", matcher = "exact", severity = vim.diagnostic.severity.ERROR })
  wait_for("filtered diagnostic", function()
    local lines = results()
    return #lines == 1 and lines[1]:find("diagnostic needle", 1, true) ~= nil
  end)
  wait_for_preview_line("unsaved text is what we want")
  press("<CR>")
  assert(api.nvim_get_current_buf() == bufnr and vim.deep_equal(api.nvim_win_get_cursor(0), { 3, 8 }))

  local git_root = root .. "/git"
  vim.fn.mkdir(git_root .. "/subdir", "p")
  vim.fn.writefile({ "tracked content" }, git_root .. "/日本語 tracked.txt")
  vim.fn.writefile({ "untracked content" }, git_root .. "/untracked.txt")
  local function git(...)
    local cmd = { "git", "-C", git_root, ... }
    local result = vim.system(cmd, { text = true }):wait(3000)
    assert(result.code == 0, result.stderr)
  end
  git("init", "--quiet")
  git("add", "--", "日本語 tracked.txt")
  kiri.git_files({ cwd = git_root .. "/subdir" })
  wait_for_results({ "日本語 tracked.txt" })
  wait_for_preview_line("tracked content")
  press("<CR>")
  assert(cursor_in("日本語 tracked.txt"))

  -- Shutdown may run the select cancellation callback while draining
  -- the old worker. A picker opened by that callback must stay managed.
  kiri.shutdown()
  local function processes()
    local count = 0
    vim.uv.walk(function(handle)
      if handle:get_type() == "process" and not handle:is_closing() then
        count = count + 1
      end
    end)
    return count
  end
  local baseline = processes()
  kiri.select({ "cancel me" }, {}, function(item, index)
    assert(item == nil and index == nil)
    kiri.pick({ "replacement" }, function() end)
  end)
  wait_for_results({ "cancel me" })
  kiri.shutdown()
  assert(picker_buf("kiri_prompt"), "replacement picker was not opened during shutdown")
  wait_for_results({ "replacement" })
  kiri.shutdown()
  wait_for("replacement worker shutdown", function()
    return processes() == baseline
  end)
  assert(floats() == 0)
end, debug.traceback)
if child then
  pcall(child_lua, "require('kiri').shutdown()")
  vim.fn.jobstop(child)
end
kiri.shutdown()
vim.fn.delete(root, "rf")
if not ok then
  error(err)
end
