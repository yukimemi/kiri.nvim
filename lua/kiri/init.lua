local transport = require("kiri.worker")
local api = vim.api
local M = {}
local ns = api.nvim_create_namespace("kiri")
local settings = { bin = "kiri" }
local client, active
local next_session = 0

local function notify(message)
  vim.notify(message, vim.log.levels.ERROR, { title = "kiri" })
end

local function request(picker, message)
  message.session_id = picker.id
  local id, err = picker.client:request(message)
  if not id then
    notify(err)
  end
  return id
end

local function close(picker, tell_worker)
  if picker.closed then
    return
  end
  picker.closed = true
  if active == picker then
    active = nil
  end
  if tell_worker and picker.open_request and not picker.client.dead then
    request(picker, { type = "close" })
  end
  if picker.group then
    api.nvim_del_augroup_by_id(picker.group)
  end
  if api.nvim_get_current_win() == picker.prompt_win then
    vim.cmd.stopinsert()
  end
  for _, win in ipairs({ picker.prompt_win, picker.list_win }) do
    if api.nvim_win_is_valid(win) then
      api.nvim_win_close(win, true)
    end
  end
  for _, buf in ipairs({ picker.prompt_buf, picker.list_buf }) do
    if api.nvim_buf_is_valid(buf) then
      api.nvim_buf_delete(buf, { force = true })
    end
  end
  if api.nvim_win_is_valid(picker.origin) then
    api.nvim_set_current_win(picker.origin)
  end
end

local function render(picker)
  if picker.closed or not api.nvim_win_is_valid(picker.list_win) then
    return
  end
  local count = #picker.results
  local height = api.nvim_win_get_height(picker.list_win)
  local index = picker.index
  if count == 0 then
    index = 0
  else
    index = math.max(1, math.min(index, count))
  end
  picker.index = index
  picker.top = math.max(1, math.min(picker.top, math.max(1, count - height + 1)))
  if index < picker.top then
    picker.top = math.max(1, index)
  elseif index >= picker.top + height then
    picker.top = index - height + 1
  end
  local lines = {}
  local last = math.min(count, picker.top + height - 1)
  for i = picker.top, last do
    -- A buffer line cannot contain line breaks. Replace control bytes without
    -- shifting the UTF-8 byte ranges returned by the matcher.
    lines[#lines + 1] = picker.results[i].text:gsub("%c", " ")
  end
  if count == 0 then
    lines[1] = picker.error or ((picker.discovering or picker.matching) and "Searching…" or "No matches")
    lines[1] = lines[1]:gsub("%c", " ")
  end
  vim.bo[picker.list_buf].modifiable = true
  api.nvim_buf_set_lines(picker.list_buf, 0, -1, false, lines)
  vim.bo[picker.list_buf].modifiable = false
  api.nvim_buf_clear_namespace(picker.list_buf, ns, 0, -1)
  for i = picker.top, last do
    local row = i - picker.top
    if i == index then
      api.nvim_buf_set_extmark(picker.list_buf, ns, row, 0, { line_hl_group = "Visual" })
    end
    for _, range in ipairs(picker.results[i].ranges) do
      local start_col = math.max(0, range[1])
      local end_col = math.min(#lines[row + 1], range[2])
      if start_col < end_col then
        api.nvim_buf_add_highlight(picker.list_buf, ns, "Search", row, start_col, end_col)
      end
    end
  end
  local activity = (picker.discovering or picker.matching) and " …" or ""
  local title = (" %d / %d%s "):format(picker.matched, picker.candidates, activity)
  if picker.error and count > 0 then
    title = title .. "Error "
  end
  api.nvim_win_set_config(picker.list_win, { title = title })
end

local function schedule_render(picker)
  if picker.render_pending then
    return
  end
  picker.render_pending = true
  vim.schedule(function()
    picker.render_pending = false
    render(picker)
  end)
end

local function on_event(event)
  local picker = active
  if event.type == "error" then
    notify(event.message)
    if picker and event.request_id == picker.open_request then
      close(picker, false)
    end
    return
  end
  if event.type ~= "snapshot" or not picker or event.session_id ~= picker.id or event.revision ~= picker.revision then
    return
  end
  local snapshot = event.snapshot
  picker.results = snapshot.results
  picker.candidates = snapshot.candidates
  picker.matched = snapshot.matched
  picker.discovering = snapshot.discovering
  picker.matching = snapshot.matching
  picker.error = type(snapshot.error) == "string" and snapshot.error or nil
  -- If the selected candidate was reranked, keep it selected by its ID.
  -- If it disappeared, use the closest row that is actually still visible.
  local found
  for i, item in ipairs(picker.results) do
    if item.id == picker.selected_id then
      found = i
      break
    end
  end
  picker.index = found or math.max(1, math.min(picker.index, #picker.results))
  local selected = picker.results[picker.index]
  if selected then
    picker.selected_id = selected.id
  end
  render(picker)
end

local function connect()
  if client and not client.dead and not client.closing then
    return client
  end
  local connection, err = transport.start(settings, on_event, function(message)
    if active then
      close(active, false)
    end
    client = nil
    notify(message)
  end)
  if not connection then
    notify(err)
    return nil
  end
  client = connection
  return client
end

local function sync_query(picker)
  if picker.closed or not api.nvim_buf_is_valid(picker.prompt_buf) then
    return
  end
  local query = table.concat(api.nvim_buf_get_lines(picker.prompt_buf, 0, -1, false), " ")
  if query == picker.query then
    return
  end
  picker.query = query
  picker.revision = picker.revision + 1
  picker.results = {}
  picker.matching = true
  picker.matched = 0
  picker.error = nil
  request(picker, { type = "query", revision = picker.revision, query = query })
  schedule_render(picker)
end

local function navigate(picker, delta)
  sync_query(picker)
  local count = #picker.results
  if count == 0 then
    return
  end
  picker.index = math.max(1, math.min(count, picker.index + delta))
  picker.selected_id = picker.results[picker.index].id
  render(picker)
end

local function accept(picker)
  sync_query(picker)
  if picker.closed then
    return
  end
  local selected = picker.results[picker.index]
  if not selected then
    return
  end
  if picker.files then
    request(picker, { type = "accept", values = { selected.value } })
  end
  close(picker, true)
  local ok, err = pcall(picker.action, selected.value)
  if not ok then
    notify(tostring(err))
  end
end

local function buffer()
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  return buf
end

local function window_opts(win)
  vim.wo[win].wrap = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
end

local function open(source, action, opts)
  local connection = connect()
  if not connection then
    return
  end
  if active then
    close(active, true)
  end
  next_session = next_session + 1
  local query = (opts.query or ""):gsub("[\r\n]", " ")
  local picker = {
    id = next_session,
    client = connection,
    origin = api.nvim_get_current_win(),
    files = source.type == "files",
    action = action,
    query = query,
    revision = 0,
    results = {},
    index = 1,
    top = 1,
    discovering = true,
    matching = true,
    candidates = 0,
    matched = 0,
    prompt_buf = buffer(),
    list_buf = buffer(),
  }
  active = picker
  local width = math.max(1, math.min(100, math.floor(vim.o.columns * 0.8), vim.o.columns - 4))
  local height = math.max(1, math.min(20, math.floor((vim.o.lines - vim.o.cmdheight - 5) * 0.6)))
  local col = math.floor((vim.o.columns - width - 2) / 2)
  local row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - height - 5) / 2))
  picker.list_win = api.nvim_open_win(picker.list_buf, false, {
    relative = "editor",
    row = row + 3,
    col = col,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    focusable = false,
    title = " Searching… ",
  })
  picker.prompt_win = api.nvim_open_win(picker.prompt_buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = 1,
    style = "minimal",
    border = "rounded",
    title = " " .. (opts.title or "Kiri") .. " ",
  })
  window_opts(picker.list_win)
  window_opts(picker.prompt_win)
  vim.bo[picker.prompt_buf].filetype = "kiri_prompt"
  vim.bo[picker.list_buf].filetype = "kiri_results"
  api.nvim_buf_set_lines(picker.prompt_buf, 0, -1, false, { query })
  api.nvim_win_set_cursor(picker.prompt_win, { 1, #query })
  picker.group = api.nvim_create_augroup("KiriPicker" .. picker.id, { clear = true })
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
    group = picker.group,
    buffer = picker.prompt_buf,
    callback = function()
      sync_query(picker)
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = picker.group,
    pattern = { tostring(picker.prompt_win), tostring(picker.list_win) },
    callback = function()
      vim.schedule(function()
        close(picker, true)
      end)
    end,
  })
  local function map(lhs, fn)
    vim.keymap.set({ "i", "n" }, lhs, fn, { buffer = picker.prompt_buf, silent = true, nowait = true })
  end
  map("<CR>", function()
    accept(picker)
  end)
  for _, key in ipairs({ "<Esc>", "<C-c>" }) do
    map(key, function()
      close(picker, true)
    end)
  end
  for _, key in ipairs({ "<Down>", "<C-n>", "<C-j>", "<Tab>" }) do
    map(key, function()
      navigate(picker, 1)
    end)
  end
  for _, key in ipairs({ "<Up>", "<C-p>", "<C-k>", "<S-Tab>" }) do
    map(key, function()
      navigate(picker, -1)
    end)
  end
  render(picker)
  local search = {}
  for _, key in ipairs({ "matcher", "case_sensitive", "sort", "empty_query_sort", "limit", "history_weight" }) do
    search[key] = opts[key]
  end
  picker.open_request = request(picker, {
    type = "open",
    revision = picker.revision,
    query = picker.query,
    source = source,
    options = next(search) and search or nil,
  })
  if not picker.open_request then
    close(picker, false)
    return
  end
  vim.cmd.startinsert({ bang = true })
end

---Find files in opts.cwd (the current working directory by default).
function M.files(opts)
  opts = opts or {}
  local root = vim.fn.fnamemodify(opts.cwd or vim.fn.getcwd(), ":p")
  local files = { hidden = opts.hidden, respect_ignore = opts.respect_ignore }
  open({ type = "files", root = root, options = next(files) and files or nil }, function(path)
    local buf = vim.fn.bufadd(path)
    if buf == 0 then
      error("cannot open " .. path)
    end
    vim.bo[buf].buflisted = true
    api.nvim_set_current_buf(buf)
  end, opts)
end

---Pick from strings or { text = string, ... } tables. The callback receives
---the original item, not a serialized copy. Duplicate labels stay distinct.
function M.pick(items, on_select, opts)
  opts = opts or {}
  assert(type(items) == "table", "kiri items must be a table")
  assert(type(on_select) == "function", "kiri on_select must be a function")
  local wire, originals = {}, {}
  for i, item in ipairs(items) do
    local text = type(item) == "table" and item.text or item
    assert(type(text) == "string", "kiri items must be strings or tables with a text field")
    local value = tostring(i)
    wire[i] = { text = text, value = value }
    originals[value] = item
  end
  open({ type = "items", items = wire }, function(value)
    on_select(originals[value])
  end, opts)
end

---Configure worker bootstrap. By default it starts on the first picker.
function M.setup(opts)
  opts = opts or {}
  settings = vim.tbl_extend("force", settings, opts)
  if settings.prewarm then
    vim.schedule(connect)
  end
end

function M.shutdown()
  if active then
    close(active, true)
  end
  if client then
    client:shutdown()
    client = nil
  end
end

return M
