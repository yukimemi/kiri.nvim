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

T["default picker uses 90 percent width and 75 percent height without a row cap"] = function()
  local geometry = layout.compute(200, 101, 1, false)
  eq(geometry.preview, nil)
  eq(geometry.prompt.width, 178)
  eq(geometry.list.width, 178)
  eq(geometry.prompt.col, 10)
  eq(geometry.prompt.row, 12)
  eq(geometry.list.height, 70)
end

T["fractional sizes measure the whole picker including borders"] = function()
  local geometry = layout.compute(200, 81, 1, true, 0.5, 0.5)
  eq(geometry.prompt.col, 50)
  eq(geometry.prompt.row, 20)
  eq(geometry.list.width + geometry.preview.width + 4, 100)
  eq(geometry.list.height + 5, 40)
  eq(geometry.preview.height + 2, 40)
end

T["fixed sizes remain constant across editor sizes and clamp when needed"] = function()
  local geometry = layout.compute(200, 60, 1, false, 80, 30)
  eq(geometry.list.width, 78)
  eq(geometry.list.height, 25)
  local larger = layout.compute(240, 80, 1, false, 80, 30)
  eq(larger.list.width, 78)
  eq(larger.list.height, 25)
  local small = layout.compute(40, 18, 2, true, 80, 30)
  eq(small.preview, nil)
  eq(small.list.width, 38)
  eq(small.list.height, 11)
  eq(small.prompt.row, 0)
  eq(small.prompt.col, 0)
end

T["a narrow requested width hides preview even in a wide editor"] = function()
  local geometry = layout.compute(200, 50, 1, true, 40, 20)
  eq(geometry.preview, nil)
  eq(geometry.list.width, 38)
  assert(layout.compute(200, 50, 1, true, 60, 20).preview)
end

T["full-screen fractions and minimum sizes fit the available editor"] = function()
  local full = layout.compute(140, 40, 2, true, 1, 1)
  eq(full.prompt.col, 0)
  eq(full.prompt.row, 0)
  eq(full.preview.col + full.preview.width + 2, 140)
  eq(full.preview.height + 2, 38)
  local tiny = layout.compute(40, 12, 1, true, 0, 0)
  eq(tiny.preview, nil)
  eq(tiny.list.width, 1)
  eq(tiny.list.height, 1)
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
