local T = MiniTest.new_set()

T["select follows the best match until explicit navigation"] = function()
  local api = vim.api
  local eq = MiniTest.expect.equality
  local original_worker = package.loaded["kiri.worker"]
  local original_kiri = package.loaded.kiri
  local emit, opened, revision
  local worker = {}
  function worker:request(message)
    if message.type == "open" then
      opened = message
      revision = message.revision
    elseif message.type == "query" then
      revision = message.revision
    end
    return 1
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
  local items = { "kanade-ops-config", "kanade-api", "kanade-web", "kanade-docs" }
  local chosen
  local function snapshot(ids, matching)
    local results = {}
    for _, id in ipairs(ids) do
      results[#results + 1] = { id = id - 1, value = tostring(id), text = items[id], ranges = {} }
    end
    emit({
      type = "snapshot",
      session_id = opened.session_id,
      revision = revision,
      snapshot = {
        candidates = #items,
        matched = #results,
        discovering = false,
        matching = matching or false,
        results = results,
      },
    })
  end
  local function selected_row()
    for _, win in ipairs(api.nvim_list_wins()) do
      local buf = api.nvim_win_get_buf(win)
      if vim.bo[buf].filetype == "kiri_results" then
        local marks = api.nvim_buf_get_extmarks(buf, api.nvim_create_namespace("kiri"), 0, -1, { details = true })
        for _, mark in ipairs(marks) do
          if mark[4].line_hl_group == "Visual" then
            return mark[2] + 1
          end
        end
      end
    end
  end
  local function query(text)
    local prompt = api.nvim_get_current_buf()
    local previous = revision
    api.nvim_buf_set_lines(prompt, 0, -1, false, { text })
    api.nvim_exec_autocmds("TextChanged", { buffer = prompt })
    eq(revision, previous + 1)
    -- Let the pending-query redraw run before delivering the next snapshot.
    local cleared = vim.wait(1000, function()
      return selected_row() == nil
    end)
    eq(cleared, true)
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
    kiri.select(items, {}, function(item, index)
      chosen = { item, index }
    end)
    snapshot({ 1, 2, 3, 4 })
    eq(selected_row(), 1)
    query("kanade-")
    snapshot({ 1, 2 }, true)
    snapshot({ 2, 3, 1, 4 })
    eq(selected_row(), 1)

    press("<C-n>")
    eq(selected_row(), 2)
    query("kanade")
    snapshot({ 2, 1, 4 }, true)
    eq(selected_row(), 2)
    snapshot({ 3, 1, 2, 4 })
    eq(selected_row(), 1)
    snapshot({ 2, 1, 3, 4 })
    eq(selected_row(), 3)
    press("<CR>")
    eq(chosen, { items[3], 3 })
  end, debug.traceback)
  kiri.shutdown()
  package.loaded["kiri.worker"] = original_worker
  package.loaded.kiri = original_kiri
  if not ok then
    error(err)
  end
end

return T
