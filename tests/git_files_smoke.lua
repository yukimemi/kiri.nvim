-- Requires a compiled worker advertising git_files in its protocol v2 hello.
-- nvim --headless -u NONE --cmd "set rtp+=." -l tests/git_files_smoke.lua
local kiri = require("kiri")
local api = vim.api
local root = vim.fn.tempname()

local function git(stdin, ...)
  local result = vim.system({ "git", "-C", root, ... }, { stdin = stdin }):wait(15000)
  assert(result.code == 0, result.stderr)
  return result.stdout
end

local function wait_for_results(expected, prefix_only)
  assert(
    vim.wait(15000, function()
      for _, win in ipairs(api.nvim_list_wins()) do
        local buf = api.nvim_win_get_buf(win)
        if vim.bo[buf].filetype == "kiri_results" then
          -- Wait for matching to finish, not for the picker to draw off-screen rows.
          local title = api.nvim_win_get_config(win).title
          if type(title) == "table" then
            title = title[1] and title[1][1]
          end
          return title
            and title:match("^ %d+ / %d+ $")
            and vim.deep_equal(api.nvim_buf_get_lines(buf, 0, prefix_only and #expected or -1, false), expected)
        end
      end
      return false
    end, 10),
    "timed out waiting for Git results: " .. vim.inspect(expected)
  )
end

local function prompt()
  local buf = api.nvim_get_current_buf()
  assert(vim.bo[buf].filetype == "kiri_prompt", "Git picker prompt is not open")
  return buf
end

local function query(text)
  local buf = prompt()
  api.nvim_buf_set_lines(buf, 0, -1, false, { text })
  api.nvim_exec_autocmds("TextChanged", { buffer = buf })
end

local function press(key)
  for _, map in ipairs(api.nvim_buf_get_keymap(prompt(), "n")) do
    if map.lhs:lower() == key:lower() then
      map.callback()
      return
    end
  end
  error("missing picker mapping " .. key)
end

local ok, err = xpcall(function()
  assert(vim.fn.mkdir(root, "p") == 1)
  local config = root .. "/config.toml"
  assert(vim.fn.writefile({ "[history]", "enabled = false", "[update]", 'mode = "off"' }, config) == 0)
  kiri.setup({ bin = vim.env.KIRI_BIN or "kiri", config = config, initial_mode = "normal" })

  git(nil, "init", "--quiet", "--template=")
  local early, runner_up, endpoint = "a needle.txt", "y needle.txt", "z needle.txt"
  local contents = "tracked endpoint contents"
  local endpoint_path = root .. "/" .. endpoint
  assert(vim.fn.writefile({ contents }, endpoint_path) == 0)
  do
    local oid = vim.trim(git(contents .. "\n", "hash-object", "-w", "--stdin"))
    local prefix = "100644 " .. oid .. "\t"
    local filler = prefix .. "b/" .. (("x"):rep(200) .. "/"):rep(5)
    local entries = { prefix .. early .. "\0" }
    -- The Git path stream exceeds 16 MiB without creating the filler files.
    for i = 1, 17000 do
      entries[#entries + 1] = filler .. ("entry%05d.txt\0"):format(i)
    end
    entries[#entries + 1] = prefix .. runner_up .. "\0"
    entries[#entries + 1] = prefix .. endpoint .. "\0"
    git(table.concat(entries), "update-index", "--index-version=4", "-z", "--index-info")
  end

  kiri.git_files({ cwd = root, query = "needle", matcher = "exact", sort = "index:desc", limit = 2, preview = false })
  wait_for_results({ endpoint, runner_up })
  query("a needle")
  wait_for_results({ early })
  query("no such path")
  wait_for_results({ "No matches" })
  query("z needle")
  wait_for_results({ endpoint })
  press("<C-c>")
  kiri.resume()
  wait_for_results({ endpoint })
  assert(api.nvim_buf_get_lines(prompt(), 0, 1, false)[1] == "z needle")
  press("<CR>")
  assert(vim.uv.fs_realpath(api.nvim_buf_get_name(0)) == assert(vim.uv.fs_realpath(endpoint_path)))
  assert(api.nvim_buf_get_lines(0, 0, 1, false)[1] == contents)

  kiri.git_files({ cwd = root, matcher = "exact", empty_query_sort = "index:desc", limit = 20000, preview = false })
  wait_for_results({ endpoint, runner_up }, true)
  query("z needle")
  wait_for_results({ endpoint })
  press("<C-c>")
end, debug.traceback)
kiri.shutdown()
vim.fn.delete(root, "rf")
if not ok then
  error(err)
end
