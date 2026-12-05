local eq = MiniTest.expect.equality
local layout = require("kiri.layout")
local location = require("kiri.location")
local T = MiniTest.new_set()

T["preview is hidden while the editor is narrower than 100 columns"] = function()
  eq(layout.compute(99, 40, 1, true).preview, nil)
  assert(layout.compute(100, 40, 1, true).preview ~= nil)
  -- The default (no preview) geometry is the same one the narrow editor gets.
  eq(layout.compute(99, 40, 1, true), layout.compute(99, 40, 1, false))
end

T["a disabled preview leaves the classic centered picker"] = function()
  local geometry = layout.compute(200, 50, 1, false)
  eq(geometry.preview, nil)
  eq(geometry.prompt.width, 100)
  eq(geometry.list.width, 100)
  eq(geometry.prompt.col, (200 - 100 - 2) / 2)
end

T["windows with a preview stay inside the editor and do not overlap"] = function()
  for _, size in ipairs({ { 100, 24 }, { 120, 30 }, { 160, 45 }, { 240, 60 }, { 400, 80 } }) do
    local columns, lines = size[1], size[2]
    local geometry = layout.compute(columns, lines, 1, true)
    local list, prompt, preview = geometry.list, geometry.prompt, geometry.preview
    eq(prompt.col, list.col)
    eq(prompt.width, list.width)
    -- Outer extents include the border (one cell on each side).
    local list_right = list.col + list.width + 2
    assert(list_right <= preview.col, "preview overlaps the list at " .. columns)
    assert(preview.col + preview.width + 2 <= columns, "preview leaves the editor at " .. columns)
    assert(list.col >= 0 and preview.row >= 0)
    assert(preview.row + preview.height + 2 <= lines - 1, "preview runs below the editor at " .. lines)
    -- Prompt (3 rows) plus list (height + 2 rows) is exactly the preview's outer height.
    eq(preview.row, prompt.row)
    eq(preview.height + 2, 3 + list.height + 2)
    assert(preview.width >= 20, "preview too narrow at " .. columns)
  end
end

T["VimResized geometry follows the new size"] = function()
  local wide = layout.compute(200, 50, 1, true)
  local narrow = layout.compute(120, 50, 1, true)
  assert(wide.preview.col + wide.preview.width > narrow.preview.col + narrow.preview.width)
  eq(layout.compute(80, 50, 1, true).preview, nil)
end

T["grep cursor uses a 1-based byte column and clamps to the file"] = function()
  local lines = { "first", "  日本語 needle", "x" }
  local function text(row)
    return lines[row]
  end
  eq(location.cursor(2, 10, #lines, text), { 2, 9 })
  eq(location.cursor(1, 1, #lines, text), { 1, 0 })
  -- The file shrank since the search: land on the last line, inside it.
  eq(location.cursor(50, 30, #lines, text), { 3, 0 })
  eq(location.cursor(2, nil, #lines, text), { 2, 0 })
  eq(location.cursor(nil, 4, #lines, text), nil)
  eq(location.cursor(1, 1, 0, text), nil)
end

return T
