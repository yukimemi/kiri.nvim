local eq = MiniTest.expect.equality
local api = vim.api
local preview = require("kiri.preview")
local T = MiniTest.new_set()

local function event(request_id, overrides)
  return vim.tbl_extend("force", {
    type = "preview",
    request_id = request_id,
    session_id = 3,
    preview = { path = "a.txt", start_line = 1, lines = { "x" }, focus = vim.NIL, truncated = false, binary = false },
  }, overrides or {})
end

T["only the reply to the latest request of the open picker is accepted"] = function()
  local picker = { id = 3, closed = false, preview_pending = { request_id = 7 } }
  assert(preview.accepts(picker, event(7)))
  -- A reply to an older request, another session, or another event type.
  assert(not preview.accepts(picker, event(6)))
  assert(not preview.accepts(picker, event(8)))
  assert(not preview.accepts(picker, event(7, { session_id = 4 })))
  assert(not preview.accepts(picker, event(7, { type = "snapshot" })))
  assert(not preview.accepts(picker, event(7, { preview = vim.NIL })))
  -- A changed selection invalidates the request before its reply arrives.
  picker.preview_pending = nil
  assert(not preview.accepts(picker, event(7)))
  -- A closed picker, or none at all, never displays anything.
  picker.preview_pending = { request_id = 7 }
  picker.closed = true
  assert(not preview.accepts(picker, event(7)))
  assert(not preview.accepts(nil, event(7)))
end

T["a preview is keyed by file and line, not by search candidate id"] = function()
  eq(preview.key({ id = 1, value = "/a" }), preview.key({ id = 9, value = "/a" }))
  assert(preview.key({ id = 1, value = "/a", line = 3 }) ~= preview.key({ id = 1, value = "/a", line = 4 }))
  assert(preview.key({ id = 1, value = "/a", line = 3 }) ~= preview.key({ id = 1, value = "/b", line = 3 }))
end

T["the request centers grep hits and starts files at the top"] = function()
  local grep = preview.request({ value = "C:\\repo\\a.rs", line = 40 }, 20)
  eq(grep, { type = "preview", path = "C:\\repo\\a.rs", line = 40, before = 11, after = 20 })
  eq(preview.request({ value = "/a" }, 1).line, nil)
  eq(preview.request({ value = "/a" }, 0).after, 1)
end

T["topline centers the focus but uses the whole window"] = function()
  eq(preview.topline(21, 21, 41), 11)
  eq(preview.topline(3, 21, 41), 1)
  eq(preview.topline(40, 21, 41), 21)
  eq(preview.topline(1, 21, 5), 1)
end

local function window()
  local buf = api.nvim_create_buf(false, true)
  local win = api.nvim_open_win(buf, false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 40,
    height = 9,
    style = "minimal",
  })
  return win, buf
end

local ns = api.nvim_create_namespace("kiri_preview")

T["lines keep their file numbers and the focus line is highlighted and centered"] = function()
  local win, buf = window()
  local lines = {}
  for i = 1, 31 do
    lines[i] = "line " .. (i + 89)
  end
  preview.render(win, {
    path = "src/main.rs",
    start_line = 90,
    lines = lines,
    focus = 110,
    truncated = true,
    binary = false,
    error = vim.NIL,
  })
  eq(api.nvim_buf_get_lines(buf, 0, -1, false), lines)
  local marks = api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
  local numbers, focused, ellipsis = {}, {}, nil
  for _, mark in ipairs(marks) do
    local details = mark[4]
    if details.virt_text and details.virt_text_pos == "inline" then
      numbers[mark[2] + 1] = details.virt_text[1][1]
    end
    if details.line_hl_group then
      focused[#focused + 1] = mark[2] + 1
    end
    if details.virt_lines then
      ellipsis = { mark[2] + 1, details.virt_lines[1][1][1] }
    end
  end
  eq(numbers[1], " 90 ")
  eq(numbers[21], "110 ")
  eq(numbers[31], "120 ")
  eq(focused, { 21 })
  eq(ellipsis, { 31, "…" })
  eq(api.nvim_win_get_cursor(win), { 21, 0 })
  eq(vim.fn.getwininfo(win)[1].topline, 17)
  eq(vim.wo[win].cursorline, true)
  api.nvim_win_close(win, true)
end

T["refreshing the same grep hit preserves the viewed file lines across a shifted slice"] = function()
  local win = window()
  local function render(first, last, focus)
    local lines = {}
    for i = first, last do
      lines[#lines + 1] = "line " .. i
    end
    preview.render(win, { path = "a.txt", start_line = first, lines = lines, focus = focus })
  end
  render(90, 120, 100)
  api.nvim_win_call(win, function()
    vim.fn.winrestview({ lnum = 21, col = 0, topline = 17 })
  end)
  render(80, 130, 100)
  eq(api.nvim_win_get_cursor(win), { 31, 0 })
  eq(vim.fn.getwininfo(win)[1].topline, 27)
  render(80, 130, 105)
  eq(api.nvim_win_get_cursor(win), { 26, 0 })
  api.nvim_win_close(win, true)
end

T["files are shown from the top without a focus line"] = function()
  local win, buf = window()
  preview.render(win, { path = "a.lua", start_line = 1, lines = { "a", "b" }, focus = vim.NIL, truncated = false })
  eq(api.nvim_buf_get_lines(buf, 0, -1, false), { "a", "b" })
  eq(vim.wo[win].cursorline, false)
  eq(api.nvim_win_get_cursor(win), { 1, 0 })
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    assert(not mark[4].line_hl_group and not mark[4].virt_lines)
  end
  api.nvim_win_close(win, true)
end

T["binary files, errors and empty files show a placeholder"] = function()
  local win, buf = window()
  local function shown(payload)
    preview.render(win, vim.tbl_extend("force", { path = "p", start_line = 1, lines = {} }, payload))
    return api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  eq(shown({ binary = true }), { "[binary file]" })
  eq(shown({ error = "No such file\nor directory" }), { "[error: No such file or directory]" })
  eq(shown({ error = vim.NIL }), { "[empty file]" })
  api.nvim_win_close(win, true)
end

T["control bytes cannot split or corrupt buffer lines"] = function()
  local win, buf = window()
  preview.render(win, { path = "p", start_line = 5, lines = { "a\0b\1c\td" }, focus = 5 })
  eq(api.nvim_buf_get_lines(buf, 0, -1, false), { "a b c\td" })
  api.nvim_win_close(win, true)
end

T["rendering twice replaces the previous preview entirely"] = function()
  local win, buf = window()
  preview.render(win, { path = "a.txt", start_line = 1, lines = { "one", "two" }, focus = 2, truncated = true })
  preview.render(win, { path = "b.txt", start_line = 7, lines = { "three" }, focus = vim.NIL, truncated = false })
  eq(api.nvim_buf_get_lines(buf, 0, -1, false), { "three" })
  eq(vim.b[buf].kiri_preview, "b.txt")
  local marks = api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
  eq(#marks, 1)
  eq(marks[1][4].virt_text[1][1], "7 ")
  preview.clear(win)
  eq(api.nvim_buf_get_lines(buf, 0, -1, false), { "" })
  eq(#api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}), 0)
  api.nvim_win_close(win, true)
end

return T
