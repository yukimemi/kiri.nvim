---Window geometry for the picker. Pure: depends only on its arguments, so the
---sizing rules can be tested without opening windows.
local M = {}

---The preview is hidden while the editor is narrower than this.
M.MIN_PREVIEW_COLUMNS = 100

---@param columns integer editor width
---@param lines integer editor height
---@param cmdheight integer
---@param want_preview boolean whether a preview is wanted at all
---@return table layout `prompt`, `list` and (when it fits) `preview` window geometry
function M.compute(columns, lines, cmdheight, want_preview)
  local height = math.max(1, math.min(20, math.floor((lines - cmdheight - 5) * 0.6)))
  local row = math.max(0, math.floor((lines - cmdheight - height - 5) / 2))
  local show = want_preview and columns >= M.MIN_PREVIEW_COLUMNS
  local width, col, preview
  if show then
    -- Outer widths include the two border columns of each window.
    local total = math.max(20, math.min(columns - 4, math.floor(columns * 0.9), 200))
    local list_outer = math.floor(total * 0.45)
    col = math.floor((columns - total) / 2)
    width = list_outer - 2
    -- The preview spans the prompt (3 rows) and the list (height + 2 rows).
    preview = { row = row, col = col + list_outer, width = total - list_outer - 2, height = height + 3 }
  else
    width = math.max(1, math.min(100, math.floor(columns * 0.8), columns - 4))
    col = math.floor((columns - width - 2) / 2)
  end
  return {
    prompt = { row = row, col = col, width = width, height = 1 },
    list = { row = row + 3, col = col, width = width, height = height },
    preview = preview,
  }
end

return M
