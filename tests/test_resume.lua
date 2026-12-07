local T = MiniTest.new_set()

T["resume follows the saved identity until acceptance or explicit selection"] = function()
  local api = vim.api
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  local visible = root .. "/visible.txt"
  local saved = root .. "/later.txt"
  vim.fn.writefile({ "visible" }, visible)
  local original_worker = package.loaded["kiri.worker"]
  local original_kiri = package.loaded.kiri
  local emit, requests = nil, {}
  local worker = {}
  function worker:request(message)
    message.request_id = #requests + 1
    requests[#requests + 1] = message
    return message.request_id
  end
  function worker:when_ready(callback)
    callback(true)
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
  local kiri = require("kiri")
  kiri.setup({ preview = false })
  local function latest(kind)
    for i = #requests, 1, -1 do
      if requests[i].type == kind then
        return requests[i]
      end
    end
    error("missing request " .. kind)
  end
  local function resume()
    kiri.resume()
    emit({
      type = "resume",
      request_id = latest("load_resume").request_id,
      state = {
        source = { type = "files", root = root },
        query = "",
        selected = { value = saved },
        preview = false,
      },
    })
    local opened = latest("open")
    emit({
      type = "snapshot",
      session_id = opened.session_id,
      revision = opened.revision,
      snapshot = {
        candidates = 1,
        matched = 1,
        discovering = true,
        matching = true,
        results = { { id = 1, text = "visible.txt", value = visible, ranges = {} } },
      },
    })
  end
  local function press(key)
    for _, map in ipairs(api.nvim_buf_get_keymap(api.nvim_get_current_buf(), "i")) do
      if map.lhs:lower() == key:lower() then
        map.callback()
        return
      end
    end
    error("missing picker mapping " .. key)
  end
  local ok, err = xpcall(function()
    resume()
    press("<C-c>")
    MiniTest.expect.equality(latest("save_resume").state.selected.value, saved)
    resume()
    press("<CR>")
    MiniTest.expect.equality(vim.fn.fnamemodify(api.nvim_buf_get_name(0), ":t"), "visible.txt")
    MiniTest.expect.equality(latest("save_resume").state.selected.value, visible)

    resume()
    local opened = latest("open")
    local first = { id = 1, text = "visible.txt", value = visible, ranges = {} }
    local restored = { id = 2, text = "later.txt", value = saved, ranges = {} }
    emit({
      type = "snapshot",
      session_id = opened.session_id,
      revision = opened.revision,
      snapshot = {
        candidates = 2,
        matched = 2,
        discovering = false,
        matching = false,
        results = { first, restored },
      },
    })
    local prompt = api.nvim_get_current_buf()
    api.nvim_buf_set_lines(prompt, 0, -1, false, { ".txt" })
    api.nvim_exec_autocmds("TextChanged", { buffer = prompt })
    local query = latest("query")
    emit({
      type = "snapshot",
      session_id = opened.session_id,
      revision = query.revision,
      snapshot = {
        candidates = 2,
        matched = 2,
        discovering = false,
        matching = false,
        results = { first, restored },
      },
    })
    press("<C-c>")
    MiniTest.expect.equality(latest("save_resume").state.selected.value, saved)
  end, debug.traceback)
  kiri.shutdown()
  package.loaded["kiri.worker"] = original_worker
  package.loaded.kiri = original_kiri
  vim.fn.delete(root, "rf")
  if not ok then
    error(err)
  end
end

return T
