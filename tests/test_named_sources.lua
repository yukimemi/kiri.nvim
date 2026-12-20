local T = MiniTest.new_set()
local eq = MiniTest.expect.equality
local api = vim.api

local function with_worker(run)
  local original_worker = package.loaded["kiri.worker"]
  local original_kiri = package.loaded.kiri
  local original_notify = vim.notify
  local columns, lines = vim.o.columns, vim.o.lines
  local origin = api.nvim_get_current_buf()
  local root = vim.fn.tempname() .. " test root"
  vim.fn.mkdir(root, "p")
  local root_path = vim.fn.fnamemodify(root, ":p")
  local file = vim.fs.joinpath(root_path, "file.txt")
  vim.fn.writefile({ "first", "second" }, file)
  local emit
  local requests, messages, ready = {}, {}, {}
  local worker = { git_files_enabled = true }
  function worker:hello(named)
    self.ready = true
    self.named_sources_enabled = named
    for _, callback in ipairs(ready) do
      callback(false)
    end
    ready = {}
  end
  function worker:when_ready(callback)
    if self.ready then
      callback(false)
    else
      ready[#ready + 1] = callback
    end
  end
  function worker:request(message)
    message.request_id = #requests + 1
    requests[#requests + 1] = message
    return message.request_id
  end
  function worker:shutdown()
    self.closing = true
  end
  package.loaded["kiri.worker"] = {
    start = function(_, on_event)
      emit = on_event
      return worker
    end,
  }
  package.loaded.kiri = nil
  vim.notify = function(message, severity)
    messages[#messages + 1] = { message, severity }
  end
  local kiri = require("kiri")
  kiri.setup({ initial_mode = "normal" })
  vim.cmd.runtime("plugin/kiri.lua")
  local function latest(kind)
    for i = #requests, 1, -1 do
      if requests[i].type == kind then
        return requests[i]
      end
    end
  end
  local function snapshot_with_error(error_message, ...)
    local results = { ... }
    for i, result in ipairs(results) do
      result.id, result.ranges = i, {}
    end
    local opened = assert(latest("open"))
    emit({
      type = "snapshot",
      session_id = opened.session_id,
      revision = opened.revision,
      snapshot = { candidates = #results, matched = #results, results = results, error = error_message },
    })
  end
  local function snapshot(...)
    snapshot_with_error(nil, ...)
  end
  local function press(key)
    for _, map in ipairs(api.nvim_buf_get_keymap(api.nvim_get_current_buf(), "n")) do
      if map.lhs:lower() == key:lower() then
        map.callback()
        return
      end
    end
    error("missing picker mapping " .. key)
  end
  local ok, err = xpcall(function()
    run(kiri, worker, root, root_path, file, latest, snapshot, press, messages, snapshot_with_error)
  end, debug.traceback)
  kiri.shutdown()
  api.nvim_set_current_buf(origin)
  local test_buf = vim.fn.bufnr(file)
  if test_buf ~= -1 then
    api.nvim_buf_delete(test_buf, { force = true })
  end
  vim.o.columns, vim.o.lines = columns, lines
  vim.fn.delete(root, "rf")
  package.loaded["kiri.worker"] = original_worker
  package.loaded.kiri = original_kiri
  vim.notify = original_notify
  if not ok then
    error(err)
  end
end

T["built-in names retain legacy actions on a worker without named sources"] = function()
  with_worker(function(kiri, worker, root, _, file, latest, snapshot, press, messages)
    local windows = api.nvim_list_wins()
    kiri.source("notes", { cwd = root })
    eq(latest("open"), nil)
    eq(api.nvim_list_wins(), windows)
    worker:hello(false)
    eq(messages[1][2], vim.log.levels.ERROR)
    assert(messages[1][1]:find("Update the kiri worker", 1, true))
    eq(latest("open"), nil)
    eq(api.nvim_list_wins(), windows)

    for _, name in ipairs({ "files", "grep", "git_files" }) do
      vim.cmd("KiriPick " .. name .. " " .. vim.fn.fnameescape(root))
      eq(latest("open").source.type, name)
      snapshot({ text = "label", value = file, line = 2, column = 3 })
      press("<CR>")
      eq(api.nvim_get_current_buf(), vim.fn.bufnr(file))
      if name == "grep" then
        eq(api.nvim_win_get_cursor(0), { 2, 2 })
      end
    end
    eq(latest("accept").values, { file })
  end)
end

T["configured sources preview and open only explicit paths"] = function()
  with_worker(function(kiri, worker, root, root_path, file, latest, snapshot, press, messages)
    vim.o.columns, vim.o.lines = 140, 40
    local origin = api.nvim_get_current_buf()
    vim.cmd("KiriPick notes " .. vim.fn.fnameescape(root))
    eq(latest("open"), nil)
    worker:hello(true)
    eq(latest("open").source, { type = "named", name = "notes", root = root_path })
    snapshot({ text = "annotation", value = "opaque value", path = file })
    assert(vim.wait(1000, function()
      return latest("preview") ~= nil
    end, 5))
    eq(latest("preview").path, file)
    press("<CR>")
    eq(api.nvim_get_current_buf(), vim.fn.bufnr(file))
    api.nvim_set_current_buf(origin)

    kiri.source("notes", { cwd = root })
    snapshot({ text = file, value = file })
    press("<CR>")
    eq(api.nvim_get_current_buf(), origin)
    eq(messages[1], { "No file target for the selection", vim.log.levels.INFO })

    local selected
    kiri.source("notes", {
      cwd = root,
      on_select = function(value, match)
        selected = { value, match.text, match.path }
      end,
    })
    snapshot({ text = "formatted label", value = "original text" })
    press("<CR>")
    eq(selected, { "original text", "formatted label" })
    eq(api.nvim_get_current_buf(), origin)
  end)
end

T["resume distinguishes a file target from matching plain text"] = function()
  with_worker(function(kiri, worker, root, _, file, _, snapshot, press)
    worker:hello(true)
    kiri.source("notes", { cwd = root, preview = false })
    local function results()
      snapshot({ text = file, value = file }, { text = "file", value = file, path = file })
    end
    results()
    press("j")
    press("q")
    kiri.resume()
    results()
    press("<CR>")
    eq(api.nvim_get_current_buf(), vim.fn.bufnr(file))
  end)
end

T["named resume prefers the selected label when multiple rows open the same file"] = function()
  with_worker(function(kiri, worker, root, _, file, _, snapshot, press)
    local selected
    worker:hello(true)
    kiri.source("notes", {
      cwd = root,
      preview = false,
      on_select = function(value, item)
        selected = { value, item.text }
      end,
    })
    local function results()
      snapshot({ text = "first", value = file, path = file }, { text = "second", value = file, path = file })
    end
    results()
    press("j")
    press("q")
    kiri.resume()
    results()
    press("<CR>")
    eq(selected, { file, "second" })
  end)
end

T["partial command results report failure once per session and can be resumed"] = function()
  with_worker(function(kiri, worker, root, _, _, latest, snapshot, press, messages, snapshot_with_error)
    local selected
    worker:hello(true)
    kiri.source("notes", {
      cwd = root,
      preview = false,
      on_select = function(value)
        selected = value
      end,
    })
    local error_message = "source command exited with status 7"
    local item = { text = "partial", value = "original" }
    snapshot_with_error(error_message, item)
    snapshot(item)
    snapshot_with_error(error_message, item)
    eq(messages, { { error_message, vim.log.levels.ERROR } })
    local session = latest("open").session_id
    press("q")
    kiri.resume()
    assert(latest("open").session_id ~= session)
    snapshot_with_error(error_message, item)
    press("<CR>")
    eq(selected, "original")
  end)
end

return T
