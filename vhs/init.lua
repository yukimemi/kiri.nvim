local api = vim.api
local root = vim.fn.tempname()
local repo = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(repo)
vim.o.termguicolors = true
vim.o.swapfile = false
vim.o.undofile = false
vim.o.laststatus = 2
vim.o.showmode = false
vim.o.shortmess = "aoOtTIcF"
vim.cmd.colorscheme("habamax")
vim.api.nvim_set_hl(0, "Search", { fg = "#f9e2af", bg = "#313244", bold = true })
vim.api.nvim_set_hl(0, "Visual", { bg = "#45475a" })
api.nvim_set_hl(0, "NormalFloat", { fg = "#cdd6f4", bg = "#242438" })
api.nvim_set_hl(0, "FloatBorder", { fg = "#89b4fa", bg = "#242438" })
api.nvim_set_hl(0, "FloatTitle", { fg = "#89b4fa", bg = "#242438", bold = true })
api.nvim_set_hl(0, "StatusLine", { fg = "#181825", bg = "#89b4fa" })

local files = {
  ["README.md"] = {
    "# Atlas",
    "",
    "A small example project",
    "",
    "Find files with :KiriFiles",
    "Search Japanese names with romaji",
    "Choose actions with :DemoActions",
  },
  ["src/parser.lua"] = { "local parser = {}", "return parser" },
  ["src/parser_test.lua"] = { "-- Parser tests", "local parser = require('parser')", "assert(parser)" },
  ["src/router.lua"] = { "return {}" },
  ["docs/guide.md"] = { "# Getting started" },
  ["docs/議事録.md"] = { "# Meeting notes", "", "Review the next release." },
  ["docs/設計.md"] = { "# Design" },
}
for path, lines in pairs(files) do
  local full = root .. "/project/" .. path
  vim.fn.mkdir(vim.fn.fnamemodify(full, ":h"), "p")
  vim.fn.writefile(lines, full)
end
local config = root .. "/config.toml"
vim.fn.writefile({
  "[matcher]",
  'mode = "fuzzy_migemo"',
  "[sorter]",
  'order = "alphabetical:asc"',
  'empty_query_order = "alphabetical:asc"',
  "[history]",
  "enabled = false",
}, config)
local kiri = require("kiri")
kiri.setup({ config = config })
vim.cmd.cd(root .. "/project")
vim.cmd.edit("README.md")

local selected
local actions = { "Build docs", { text = "Build release", value = "release" }, "Run tests", "Open guide" }
api.nvim_create_user_command("DemoActions", function()
  kiri.pick(actions, function(item)
    selected = item
    vim.cmd.enew()
    local text = type(item) == "table" and item.text or item
    local value = type(item) == "table" and item.value or item
    api.nvim_buf_set_lines(0, 0, -1, false, { "Action selected", "", text, "value = " .. value })
    vim.bo.modified = false
  end, { matcher = "fuzzy", sort = "alphabetical:asc", title = "Actions" })
end, {})

local function results(expected, query, highlight)
  local prompt, list, title
  for _, win in ipairs(api.nvim_list_wins()) do
    local buf = api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == "kiri_prompt" then
      prompt = buf
    elseif vim.bo[buf].filetype == "kiri_results" then
      list = buf
      title = api.nvim_win_get_config(win).title
    end
  end
  if not prompt or not list or vim.inspect(title):find("…", 1, true) then
    return false
  end
  if api.nvim_buf_get_lines(prompt, 0, -1, false)[1] ~= query then
    return false
  end
  local lines = vim.tbl_map(function(line)
    return (line:gsub("\\", "/"))
  end, api.nvim_buf_get_lines(list, 0, -1, false))
  if type(expected) == "number" then
    if #lines ~= expected then
      return false
    end
  elseif not vim.deep_equal(lines, expected) then
    return false
  end
  local matched, second = false, false
  for _, mark in ipairs(api.nvim_buf_get_extmarks(list, api.nvim_get_namespaces().kiri, 0, -1, { details = true })) do
    matched = matched or mark[4].hl_group == "Search"
    second = second or (mark[2] == 1 and mark[4].line_hl_group == "Visual")
  end
  return (query == "" or matched) and (not highlight or second)
end

local function opened(name)
  return vim.fn.fnamemodify(api.nvim_buf_get_name(0), ":t") == name
end

local parser = { "src/parser.lua", "src/parser_test.lua" }
local stages = {
  {
    "Files ready",
    function()
      return results(vim.tbl_count(files), "")
    end,
  },
  {
    "Parser matches",
    function()
      return results(parser, "parser")
    end,
  },
  {
    "Second match",
    function()
      return results(parser, "parser", true)
    end,
  },
  {
    "Opened parser test",
    function()
      return opened("parser_test.lua")
    end,
  },
  {
    "Files reopened",
    function()
      return results(vim.tbl_count(files), "")
    end,
  },
  {
    "Migemo match",
    function()
      return results({ "docs/議事録.md" }, "giji")
    end,
  },
  {
    "Opened meeting notes",
    function()
      return opened("議事録.md")
    end,
  },
  {
    "Custom actions",
    function()
      return results(#actions, "")
    end,
  },
  {
    "Build matches",
    function()
      return results({ "Build docs", "Build release" }, "build")
    end,
  },
  {
    "Release highlighted",
    function()
      return results({ "Build docs", "Build release" }, "build", true)
    end,
  },
  {
    "Release selected",
    function()
      return selected == actions[2]
    end,
  },
}
local stage = 1
vim.o.statusline = " Demo: ready | %t"
local function check()
  local current = stages[stage]
  if current[2]() then
    vim.o.statusline = " Demo: " .. current[1] .. " | %t"
    vim.cmd.redrawstatus()
    stage = stage + 1
    if stage > #stages then
      vim.fn.writefile({ "demo complete" }, assert(vim.env.KIRI_DEMO_MARKER))
      return
    end
  end
  vim.defer_fn(check, 50)
end
vim.defer_fn(check, 50)
api.nvim_create_autocmd("VimLeavePre", {
  callback = function()
    kiri.shutdown()
    vim.fn.delete(root, "rf")
  end,
})
