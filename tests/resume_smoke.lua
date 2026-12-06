-- Requires a worker advertising shared resume in the protocol v2 hello.
-- nvim --headless -u NONE --cmd "set rtp+=." -l tests/resume_smoke.lua
local kiri = require("kiri")
local api = vim.api
local bin = vim.env.KIRI_BIN or "kiri"
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/tree", "p")
local config = root .. "/config.toml"
vim.fn.writefile(
  { "[history]", "path = " .. vim.json.encode(root .. "/history.sqlite3"), "[update]", 'mode = "off"' },
  config
)
vim.fn.writefile({ "needle" }, root .. "/tree/alpha-file.txt")
vim.fn.writefile({ "needle" }, root .. "/tree/beta-file.txt")
vim.fn.writefile({ "needle" }, root .. "/tree/.hidden.txt")
vim.o.columns = 140
vim.o.lines = 40
kiri.setup({ bin = bin, config = config })

local function wait_for(what, predicate)
  assert(vim.wait(5000, predicate, 10), "timed out waiting for " .. what)
end

local function picker_buf(filetype)
  for _, win in ipairs(api.nvim_list_wins()) do
    local buf = api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == filetype then
      return buf
    end
  end
end

local function press(key)
  local prompt = assert(picker_buf("kiri_prompt"))
  for _, map in ipairs(api.nvim_buf_get_keymap(prompt, "i")) do
    if map.lhs:lower() == key:lower() then
      map.callback()
      return
    end
  end
  error("missing mapping " .. key)
end

local function selected_text()
  local buf = picker_buf("kiri_results")
  if not buf then
    return nil
  end
  local marks = api.nvim_buf_get_extmarks(buf, api.nvim_create_namespace("kiri"), 0, -1, { details = true })
  for _, mark in ipairs(marks) do
    if mark[4].line_hl_group == "Visual" then
      return api.nvim_buf_get_lines(buf, mark[2], mark[2] + 1, false)[1]
    end
  end
end

local function results()
  local buf = picker_buf("kiri_results")
  return buf and api.nvim_buf_get_lines(buf, 0, -1, false) or {}
end

local child, observer
local original_notify = vim.notify
local ok, err = xpcall(function()
  local message
  vim.notify = function(text, level)
    if level == vim.log.levels.INFO then
      message = text
    else
      original_notify(text, level)
    end
  end
  kiri.resume()
  wait_for("empty resume", function()
    return message == "No picker to resume"
  end)
  assert(not picker_buf("kiri_prompt"))
  vim.notify = original_notify

  -- Exit in the same Lua call that starts the worker, before hello can
  -- be dispatched. VimLeavePre must persist the new search before exit.
  local exit_code = string.format(
    [[vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd.runtime("plugin/kiri.lua")
local kiri = require("kiri")
kiri.setup({ bin = %q, config = %q })
kiri.files({ cwd = %q, query = "alpha", preview = false })
vim.cmd.qa()]],
    bin,
    config,
    root .. "/tree"
  )
  local exited =
    vim.system({ vim.v.progpath, "--headless", "-u", "NONE", "-c", "lua " .. exit_code:gsub("\n", ";") }):wait(10000)
  assert(exited.code == 0, vim.inspect(exited))
  kiri.resume()
  wait_for("resume after immediate exit", function()
    local prompt = picker_buf("kiri_prompt")
    return prompt and api.nvim_buf_get_lines(prompt, 0, 1, false)[1] == "alpha"
  end)
  press("<C-c>")

  kiri.files({ cwd = root .. "/tree", query = "file", matcher = "exact", sort = "alphabetical:asc", preview = false })
  wait_for("file results", function()
    return vim.deep_equal(results(), { "alpha-file.txt", "beta-file.txt" })
  end)
  press("<C-n>")
  press("<C-c>")
  kiri.resume()
  wait_for("shared selection", function()
    return selected_text() == "beta-file.txt"
  end)
  assert(api.nvim_buf_get_lines(assert(picker_buf("kiri_prompt")), 0, 1, false)[1] == "file")
  press("<C-c>")

  local filtered = vim.system({ bin, "--config", config, "resume", "--filter", "beta" }, { text = true }):wait()
  assert(filtered.code == 0 and filtered.stdout:find("beta-file.txt", 1, true), vim.inspect(filtered))

  -- A new Neovim process can resume a search from the first process's database.
  child = vim.fn.jobstart({ vim.v.progpath, "--headless", "--embed", "-u", "NONE" }, { rpc = true })
  assert(child > 0)
  local function child_lua(code, ...)
    return vim.rpcrequest(child, "nvim_exec_lua", code, { ... })
  end
  child_lua(
    [[
    vim.opt.runtimepath:prepend(vim.fn.getcwd())
    require("kiri").setup(...)
    require("kiri").resume()
  ]],
    { bin = bin, config = config }
  )
  wait_for("fresh Neovim resume", function()
    return child_lua([[
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[buf].filetype == "kiri_results" then
          for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_create_namespace("kiri"), 0, -1, {details=true})) do
            if mark[4].line_hl_group == "Visual" then
              return vim.api.nvim_buf_get_lines(buf, mark[2], mark[2] + 1, false)[1] == "beta-file.txt"
            end
          end
        end
      end
      return false
    ]])
  end)
  vim.rpcrequest(child, "nvim_input", "<CR>")
  wait_for("fresh Neovim selection", function()
    return child_lua("return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t')") == "beta-file.txt"
  end)
  child_lua("require('kiri').shutdown()")
  vim.fn.jobstop(child)
  child = nil

  -- A second worker simulates a CLI search saved with a grep-only position.
  local saved, failure
  observer = assert(require("kiri.worker").start({ bin = bin, config = config }, function(event)
    if event.type == "ack" then
      saved = event.request_id
    elseif event.type == "error" then
      failure = event.message
    end
  end, function(error)
    failure = error
  end))
  local request_id
  observer:when_ready(function(enabled)
    assert(enabled, "worker does not support shared resume")
    request_id = assert(observer:request({
      type = "save_resume",
      state = {
        source = { type = "grep", root = vim.fn.fnamemodify(root .. "/tree", ":p"), options = { hidden = true } },
        query = "NEEDLE",
        options = { matcher = "exact", case_sensitive = "ignore" },
        selected = { value = vim.fn.fnamemodify(root .. "/tree/.hidden.txt", ":p"), line = 1, column = 1 },
        preview = false,
      },
    }))
  end)
  wait_for("external save", function()
    assert(not failure, failure)
    return request_id and saved == request_id
  end)
  kiri.resume()
  wait_for("external grep resume", function()
    local text = selected_text()
    return #results() == 3 and text and text:find(".hidden.txt:1:", 1, true)
  end)
  assert(api.nvim_buf_get_lines(assert(picker_buf("kiri_prompt")), 0, 1, false)[1] == "NEEDLE")
  press("<CR>")
  assert(vim.fn.fnamemodify(api.nvim_buf_get_name(0), ":t") == ".hidden.txt")

  -- A response from an earlier resume must not replace a newly opened picker.
  kiri.resume()
  local chosen
  kiri.pick({ "new picker" }, function(item)
    chosen = item
  end)
  wait_for("replacement picker", function()
    return vim.deep_equal(results(), { "new picker" })
  end)
  press("<CR>")
  assert(chosen == "new picker")
end, debug.traceback)
vim.notify = original_notify
if child then
  pcall(vim.rpcrequest, child, "nvim_exec_lua", "require('kiri').shutdown()", {})
  vim.fn.jobstop(child)
end
if observer then
  observer:shutdown()
end
kiri.shutdown()
vim.fn.delete(root, "rf")
if not ok then
  error(err)
end
