---Preview window contents and the rules that keep stale previews off screen.
local api = vim.api
local M = {}
local ns = api.nvim_create_namespace("kiri_preview")

---Treesitter/syntax highlighting is skipped for windows with more lines.
M.HIGHLIGHT_MAX_LINES = 150
---Delay between a selection change and its preview request.
M.DEBOUNCE_MS = 30

---Identity of what a hit displays: preview content depends only on the file
---and the focused line, so the same file/line keeps its preview across queries.
---@param hit table a snapshot match
---@return string
function M.key(hit)
  return hit.value .. "\0" .. (hit.line or 0)
end

---Build the `preview` request for the selected hit (without the ids the
---transport adds). The window is `before` lines above and `after` below the hit.
---@param hit table a snapshot match; `line` is set for grep hits
---@param height integer preview window height
function M.request(hit, height)
  return {
    type = "preview",
    path = hit.value,
    line = hit.line,
    before = math.max(1, math.floor(height / 2) + 1),
    after = math.max(1, height),
  }
end

---Whether a worker `preview` event may still be displayed. Only the reply to
---the latest request of the open picker qualifies; anything else is stale.
---@param picker table|nil
---@param event table
---@return boolean
function M.accepts(picker, event)
  local pending = picker and picker.preview_pending
  return pending ~= nil
    and not picker.closed
    and event.type == "preview"
    and type(event.preview) == "table"
    and event.session_id == picker.id
    and event.request_id == pending.request_id
end

---First visible buffer line that centers `row` while using the whole window.
---@param row integer 1-based buffer line to center
---@param height integer window height
---@param line_count integer
function M.topline(row, height, line_count)
  local top = row - math.floor((height - 1) / 2)
  return math.max(1, math.min(top, line_count - height + 1))
end

local function clean(text)
  -- A buffer line cannot hold line breaks; other control bytes only garble the
  -- display. Tabs are kept.
  return (text:gsub("[%z\1-\8\10-\31\127]", " "))
end

---Lines shown for a preview, with the 1-based number of the first one (nil
---for placeholders, which are not numbered).
local function content(preview)
  -- Absent values decode as vim.NIL (truthy), so test the type.
  if type(preview.error) == "string" then
    return { "[error: " .. clean(preview.error) .. "]" }, nil
  elseif preview.binary == true then
    return { "[binary file]" }, nil
  elseif #preview.lines == 0 then
    return { "[empty file]" }, nil
  end
  local lines = {}
  for i, line in ipairs(preview.lines) do
    lines[i] = clean(line)
  end
  return lines, preview.start_line
end

local function highlight(buf, path, count)
  pcall(vim.treesitter.stop, buf)
  vim.bo[buf].syntax = ""
  if count > M.HIGHLIGHT_MAX_LINES then
    return
  end
  local ft = vim.filetype.match({ filename = path })
  vim.b[buf].kiri_filetype = ft
  if not ft then
    return
  end
  local lang = vim.treesitter.language.get_lang(ft)
  if not (lang and pcall(vim.treesitter.start, buf, lang)) then
    vim.bo[buf].syntax = ft
  end
end

---Show `preview` (a worker preview payload) in `win`, replacing its content.
---Lines are numbered with the file's own line numbers using inline virtual
---text, so buffer row N is file line `start_line + N - 1`.
---@param win integer
---@param preview table
function M.render(win, preview)
  if not api.nvim_win_is_valid(win) then
    return
  end
  local buf = api.nvim_win_get_buf(win)
  local lines, first = content(preview)
  local focus = type(preview.focus) == "number" and preview.focus or nil
  local previous_first = vim.b[buf].kiri_preview_start_line
  local view, offset
  if
    first
    and previous_first
    and vim.b[buf].kiri_preview == preview.path
    and vim.b[buf].kiri_preview_focus == focus
  then
    view = api.nvim_win_call(win, vim.fn.winsaveview)
    offset = previous_first - first
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.b[buf].kiri_preview = preview.path
  vim.b[buf].kiri_preview_start_line = first
  vim.b[buf].kiri_preview_focus = focus
  highlight(buf, preview.path, first and #lines or math.huge)
  local focus_row
  if first then
    local width = #tostring(first + #lines - 1)
    for i = 1, #lines do
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {
        virt_text = { { ("%" .. width .. "d "):format(first + i - 1), "LineNr" } },
        virt_text_pos = "inline",
      })
    end
    if focus then
      focus_row = focus - first + 1
      if focus_row >= 1 and focus_row <= #lines then
        api.nvim_buf_set_extmark(buf, ns, focus_row - 1, 0, { line_hl_group = "Visual" })
      else
        focus_row = nil
      end
    end
    if preview.truncated then
      api.nvim_buf_set_extmark(buf, ns, #lines - 1, 0, { virt_lines = { { { "…", "Comment" } } } })
    end
  end
  vim.wo[win].cursorline = focus_row ~= nil
  api.nvim_win_call(win, function()
    if view then
      view.lnum = math.max(1, math.min(#lines, view.lnum + offset))
      view.topline = math.max(1, math.min(#lines, view.topline + offset))
      vim.fn.winrestview(view)
      return
    end
    local row = focus_row or 1
    vim.fn.winrestview({
      lnum = row,
      col = 0,
      topline = focus_row and M.topline(row, api.nvim_win_get_height(win), #lines) or 1,
    })
  end)
end

---Blank the preview (no selection).
function M.clear(win)
  if not api.nvim_win_is_valid(win) then
    return
  end
  local buf = api.nvim_win_get_buf(win)
  pcall(vim.treesitter.stop, buf)
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, {})
  vim.bo[buf].modifiable = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.b[buf].kiri_preview = nil
  vim.b[buf].kiri_preview_start_line = nil
  vim.b[buf].kiri_preview_focus = nil
  vim.wo[win].cursorline = false
end

return M
