local M = {}

---Convert a grep hit position to an `nvim_win_set_cursor` position.
---`line` is 1-based and `column` a 1-based byte column. The file may have
---changed since it was searched, so both are clamped into the buffer.
---@param line integer|nil
---@param column integer|nil
---@param line_count integer
---@param text fun(row: integer): string  returns the text of a 1-based buffer line
---@return integer[]|nil position `{ row, col }` (1-based row, 0-based byte col)
function M.cursor(line, column, line_count, text)
  if type(line) ~= "number" or line_count < 1 then
    return nil
  end
  local row = math.max(1, math.min(line, line_count))
  local col = math.max(0, (type(column) == "number" and column or 1) - 1)
  return { row, math.min(col, math.max(0, #text(row) - 1)) }
end

return M
