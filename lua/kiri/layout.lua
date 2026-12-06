---Window geometry for the picker. Pure: depends only on its arguments, so the
---sizing rules can be tested without opening windows.
local M = {}

---The preview is hidden while the editor is narrower than this.
M.MIN_PREVIEW_COLUMNS = 100

local function extent(value, available, minimum)
  local cells = value <= 1 and available * value or value
  return math.max(minimum, math.min(available, math.floor(cells)))
end

---@param columns integer editor width
---@param lines integer editor height
---@param cmdheight integer
---@param want_preview boolean whether a preview is wanted at all
---@param requested_width? number picker outer width, fraction or columns
---@param requested_height? number picker outer height, fraction or rows
---@return table layout `prompt`, `list` and (when it fits) `preview` window geometry
function M.compute(columns, lines, cmdheight, want_preview, requested_width, requested_height)
  local available_lines = lines - cmdheight
  local total_width = extent(requested_width or 0.9, columns, 3)
  local total_height = extent(requested_height or 0.75, available_lines, 6)
  local height = total_height - 5
  local row = math.max(0, math.floor((available_lines - total_height) / 2))
  local col = math.max(0, math.floor((columns - total_width) / 2))
  local list_outer = math.floor(total_width * 0.45)
  -- Each pane needs at least 20 content columns plus its borders.
  local show = want_preview and columns >= M.MIN_PREVIEW_COLUMNS and list_outer >= 22
  local width, preview
  if show then
    width = list_outer - 2
    preview = { row = row, col = col + list_outer, width = total_width - list_outer - 2, height = height + 3 }
  else
    width = total_width - 2
  end
  return {
    prompt = { row = row, col = col, width = width, height = 1 },
    list = { row = row + 3, col = col, width = width, height = height },
    preview = preview,
  }
end

return M
