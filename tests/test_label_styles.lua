local T = MiniTest.new_set()
local eq = MiniTest.expect.equality

T["styled UTF-8 labels do not style matches and clear when styles are absent"] = function()
  local api = vim.api
  local original_worker = package.loaded["kiri.worker"]
  local original_kiri = package.loaded.kiri
  local emit, opened
  package.loaded["kiri.worker"] = {
    start = function(_, on_event)
      emit = on_event
      return {
        request = function(_, message)
          if message.type == "open" then
            opened = message
          end
          return 1
        end,
        when_ready = function(_, callback)
          callback(true)
        end,
        shutdown = function() end,
      }
    end,
  }
  package.loaded.kiri = nil
  local kiri = require("kiri")
  local ok, err = xpcall(function()
    kiri.setup({ preview = false })
    kiri.files()
    local buf
    for _, win in ipairs(api.nvim_list_wins()) do
      local candidate = api.nvim_win_get_buf(win)
      if vim.bo[candidate].filetype == "kiri_results" then
        buf = candidate
      end
    end
    assert(buf, "missing picker results buffer")
    local function snapshot(styles)
      emit({
        type = "snapshot",
        session_id = opened.session_id,
        revision = opened.revision,
        snapshot = {
          candidates = 1,
          matched = 1,
          discovering = false,
          matching = false,
          results = { { id = 1, text = "資料\tdir", ranges = { { 3, 6 } }, styles = styles } },
        },
      })
    end
    local function highlights()
      local result = {}
      for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, api.nvim_get_namespaces().kiri, 0, -1, { details = true })) do
        local detail = mark[4]
        if detail.hl_group then
          result[detail.hl_group] = { mark[3], detail.end_col, detail.priority }
        end
      end
      return result
    end
    snapshot({ { start = 0, ["end"] = 6, style = "accent" }, { start = 7, ["end"] = 10, style = "muted" } })
    eq(api.nvim_buf_get_lines(buf, 0, -1, false), { "資料 dir" })
    local styled = highlights()
    eq({ styled.KiriLabelAccent[1], styled.KiriLabelAccent[2] }, { 0, 3 })
    eq({ styled.KiriLabelMuted[1], styled.KiriLabelMuted[2] }, { 7, 10 })
    eq({ styled.Search[1], styled.Search[2] }, { 3, 6 })

    snapshot(vim.NIL)
    eq(highlights(), { Search = styled.Search })

    snapshot(nil)
    eq(highlights(), { Search = styled.Search })
  end, debug.traceback)
  kiri.shutdown()
  package.loaded["kiri.worker"] = original_worker
  package.loaded.kiri = original_kiri
  if not ok then
    error(err)
  end
end

return T
