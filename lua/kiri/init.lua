local transport = require("kiri.worker")
local layout = require("kiri.layout")
local location = require("kiri.location")
local preview = require("kiri.preview")
local sources = require("kiri.sources")
local api = vim.api
local uv = vim.uv or vim.loop
local M = {}
local ns = api.nvim_create_namespace("kiri")
local settings = { bin = "kiri", preview = true, initial_mode = "insert" }
local client, active
local last_picker
local pending_resume, reopen_shared
local pending_open
local previous_select
local next_session = 0
local style_groups = { accent = "KiriLabelAccent", muted = "KiriLabelMuted" }

local function define_highlights()
  api.nvim_set_hl(0, style_groups.accent, { default = true, link = "Special" })
  api.nvim_set_hl(0, style_groups.muted, { default = true, link = "Comment" })
end

define_highlights()
api.nvim_create_autocmd("ColorScheme", {
  group = api.nvim_create_augroup("KiriLabelHighlights", { clear = true }),
  callback = define_highlights,
})

local function notify(message)
  vim.notify(message, vim.log.levels.ERROR, { title = "kiri" })
end

local function send(connection, message)
  local id, err = connection:request(message)
  if not id then
    notify(err)
  end
  return id
end

local function request(picker, message)
  message.session_id = picker.id
  return send(picker.client, message)
end

local function selection_identity(item, named)
  return item
      and {
        value = item.value,
        line = item.line,
        column = item.column,
        path = named and item.path or nil,
        text = named and item.text or nil,
      }
    or nil
end

local function no_picker()
  vim.notify("No picker to resume", vim.log.levels.INFO, { title = "kiri" })
end

local function shared_resume_source(source)
  return source.type == "files" or source.type == "grep"
end

local function close(picker, tell_worker)
  if picker.closed then
    return
  end
  if
    tell_worker
    and picker.open_request
    and picker.resume
    and (not picker.error or (picker.named and #picker.results > 0))
  then
    local state = picker.resume
    local query = picker.query
    if api.nvim_buf_is_valid(picker.prompt_buf) then
      query = table.concat(api.nvim_buf_get_lines(picker.prompt_buf, 0, -1, false), " ")
    end
    state.opts.query = query
    state.opts.preview = picker.show_preview
    local pending = (picker.discovering or picker.matching) and picker.resume_target
    state.selected = query == picker.query and selection_identity(pending or picker.results[picker.index], picker.named)
      or nil
    last_picker = state
    if shared_resume_source(state.source) then
      local connection = picker.client
      local wire = {
        source = state.source,
        query = query,
        options = picker.search,
        selected = state.selected,
        preview = picker.show_preview,
      }
      connection:when_ready(function(enabled)
        if enabled then
          send(connection, { type = "save_resume", state = wire })
        end
      end)
    end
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
  if picker.preview_timer then
    picker.preview_timer:stop()
    picker.preview_timer:close()
    picker.preview_timer = nil
  end
  picker.preview_pending = nil
  for _, win in ipairs({ picker.prompt_win, picker.list_win, picker.preview_win or -1 }) do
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
  if picker.on_cancel then
    vim.schedule(picker.on_cancel)
  end
end

local function highlight_label_parts(buf, row, width, styles, ranges)
  if type(styles) ~= "table" then
    return
  end
  -- Both lists arrive sorted by byte offset. Leave matches completely unstyled
  -- here so Search can inherit the ordinary foreground when it has none.
  local range_index = 1
  for _, span in ipairs(styles) do
    local group = style_groups[span.style]
    local start_col = math.max(0, span.start)
    local end_col = math.min(width, span["end"])
    if group and start_col < end_col then
      while ranges[range_index] and ranges[range_index][1] < end_col do
        local range = ranges[range_index]
        if start_col < range[1] then
          api.nvim_buf_add_highlight(buf, ns, group, row, start_col, range[1])
        end
        start_col = math.max(start_col, range[2])
        if range[2] > end_col then
          break
        end
        range_index = range_index + 1
      end
      if start_col < end_col then
        api.nvim_buf_add_highlight(buf, ns, group, row, start_col, end_col)
      end
    end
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
    local result = picker.results[i]
    local width = #lines[row + 1]
    if i == index then
      api.nvim_buf_set_extmark(picker.list_buf, ns, row, 0, { line_hl_group = "Visual" })
    end
    highlight_label_parts(picker.list_buf, row, width, result.styles, result.ranges)
    for _, range in ipairs(result.ranges) do
      local start_col = math.max(0, range[1])
      local end_col = math.min(width, range[2])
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

local function preview_valid(picker)
  return not picker.closed and picker.preview_win ~= nil and api.nvim_win_is_valid(picker.preview_win)
end

local function file_preview(path, hit)
  return { path = path, line = hit.line }
end

local function preview_target(picker)
  local selected = picker.results[picker.index]
  if not selected then
    return nil
  end
  local target = picker.resolve_target(selected.value, selected)
  if target and target.bufnr and api.nvim_buf_is_valid(target.bufnr) and not api.nvim_buf_is_loaded(target.bufnr) then
    local name = api.nvim_buf_get_name(target.bufnr)
    if name ~= "" then
      return { path = name, line = target.line }
    end
  end
  return target
end

-- Debounce selection changes and preview growth. Keep the larger slice on
-- shrink, and discard replies for a superseded hit or requested height.
local function update_preview(picker)
  if not preview_valid(picker) then
    return
  end
  local target = preview_target(picker)
  local height = api.nvim_win_get_height(picker.preview_win)
  local key = target and preview.key(target)
  if key == picker.preview_key and (not key or height <= picker.preview_requested_height) then
    return
  end
  picker.preview_key = key
  picker.preview_requested_height = height
  picker.preview_pending = nil
  if picker.preview_timer then
    picker.preview_timer:stop()
  end
  if not target then
    preview.clear(picker.preview_win)
    return
  end
  picker.preview_timer = picker.preview_timer or uv.new_timer()
  picker.preview_timer:start(
    preview.DEBOUNCE_MS,
    0,
    vim.schedule_wrap(function()
      if picker.preview_key ~= key or picker.preview_requested_height ~= height or not preview_valid(picker) then
        return
      end
      if target.bufnr then
        preview.render(picker.preview_win, preview.from_buffer(target, height))
        return
      end
      local id = request(picker, preview.request(target, height))
      if id then
        picker.preview_pending = { request_id = id, key = key }
      end
    end)
  )
end

local function close_preview(picker)
  if picker.preview_win and api.nvim_win_is_valid(picker.preview_win) then
    api.nvim_win_close(picker.preview_win, true)
  end
  picker.preview_win = nil
  picker.preview_key = nil
  picker.preview_requested_height = nil
  picker.preview_pending = nil
  if picker.preview_timer then
    picker.preview_timer:stop()
  end
end

local function window_opts(win)
  vim.wo[win].wrap = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
end

local function place(win, geometry)
  if win and api.nvim_win_is_valid(win) then
    api.nvim_win_set_config(win, {
      relative = "editor",
      row = geometry.row,
      col = geometry.col,
      width = geometry.width,
      height = geometry.height,
    })
  end
end

local function picker_geometry(picker)
  return layout.compute(
    vim.o.columns,
    vim.o.lines,
    vim.o.cmdheight,
    picker.previewable and picker.show_preview,
    picker.width,
    picker.height
  )
end

-- Position every picker window for the current editor size. The preview window
-- exists only while the editor is wide enough and the preview is enabled.
local function apply_layout(picker)
  if picker.closed then
    return
  end
  local geometry = picker_geometry(picker)
  place(picker.prompt_win, geometry.prompt)
  place(picker.list_win, geometry.list)
  if geometry.preview then
    if not (picker.preview_win and api.nvim_win_is_valid(picker.preview_win)) then
      local buf = api.nvim_create_buf(false, true)
      vim.bo[buf].bufhidden = "wipe"
      vim.bo[buf].swapfile = false
      picker.preview_win = api.nvim_open_win(buf, false, {
        relative = "editor",
        row = geometry.preview.row,
        col = geometry.preview.col,
        width = geometry.preview.width,
        height = geometry.preview.height,
        style = "minimal",
        border = "rounded",
        focusable = false,
        title = " Preview ",
      })
      window_opts(picker.preview_win)
      vim.wo[picker.preview_win].winhighlight = "NormalFloat:NormalFloat"
      picker.preview_key = nil
    end
    place(picker.preview_win, geometry.preview)
  else
    close_preview(picker)
  end
  render(picker)
  update_preview(picker)
end

local function on_event(event)
  local picker = active
  if event.type == "resume" then
    if pending_resume and event.request_id == pending_resume.request_id then
      pending_resume = nil
      if type(event.state) == "table" then
        reopen_shared(event.state)
      else
        no_picker()
      end
    end
    return
  end
  if event.type == "error" then
    if pending_resume and event.request_id == pending_resume.request_id then
      pending_resume = nil
    end
    local pending = picker and picker.preview_pending
    if pending and event.request_id == pending.request_id then
      picker.preview_pending = nil
      if preview_valid(picker) then
        preview.render(picker.preview_win, { path = "", lines = {}, error = event.message })
      end
      return
    end
    notify(event.message)
    if picker and event.request_id == picker.open_request then
      close(picker, false)
    end
    return
  end
  if event.type == "preview" then
    if preview.accepts(picker, event) and preview_valid(picker) then
      picker.preview_pending = nil
      preview.render(picker.preview_win, event.preview)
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
  local error_message = type(snapshot.error) == "string" and snapshot.error or nil
  if picker.named and error_message and error_message ~= picker.reported_source_error and #picker.results > 0 then
    picker.reported_source_error = error_message
    notify(error_message)
  end
  picker.error = error_message
  -- Until explicit navigation, follow the best match. Keep an explicit
  -- selection (or a restored identity) even through partial snapshots.
  local found, fallback
  local target = picker.resume_target
  if target or picker.selected_id ~= nil then
    for i, item in ipairs(picker.results) do
      if target then
        if
          item.value == target.value
          and item.line == target.line
          and item.column == target.column
          and (not picker.named or item.path == target.path)
        then
          if not target.text or item.text == target.text then
            found = i
            break
          end
          fallback = fallback or i
        end
      elseif item.id == picker.selected_id then
        found = i
        break
      end
    end
  end
  if target then
    found = found or fallback
    if found then
      picker.selected_id = picker.results[found].id
    end
  end
  if target or picker.selected_id == nil then
    picker.index = found or 1
  else
    picker.index = found or math.max(1, math.min(picker.index, #picker.results))
  end
  render(picker)
  update_preview(picker)
end

local function connect()
  if client and not client.dead and not client.closing then
    return client
  end
  local connection, err
  connection, err = transport.start(settings, function(event)
    if client == connection then
      on_event(event)
    end
  end, function(message)
    if client ~= connection then
      return
    end
    if active then
      close(active, false)
    end
    pending_resume = nil
    pending_open = nil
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
  picker.resume_target = nil
  picker.revision = picker.revision + 1
  picker.results = {}
  picker.matching = true
  picker.matched = 0
  if picker.grep then
    -- Grep candidate ids belong to one search; the next query starts over.
    picker.selected_id = nil
    picker.index = 1
    picker.top = 1
  end
  picker.error = nil
  request(picker, { type = "query", revision = picker.revision, query = query })
  schedule_render(picker)
end

local function navigate(picker, delta, page)
  sync_query(picker)
  local count = #picker.results
  if count == 0 then
    return
  end
  picker.resume_target = nil
  picker.index = math.max(1, math.min(count, picker.index + delta))
  picker.selected_id = picker.results[picker.index].id
  if page then
    picker.top = picker.top + delta
  end
  render(picker)
  update_preview(picker)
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
  picker.resume_target = nil
  picker.on_cancel = nil
  close(picker, true)
  local ok, err = pcall(picker.action, selected.value, selected)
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

local function open(source, action, opts, on_cancel, resume_target, resolve_target)
  pending_resume = nil
  pending_open = nil
  local connection = connect()
  if not connection then
    if on_cancel then
      vim.schedule(on_cancel)
    end
    return
  end
  if source.type == "git_files" or source.type == "named" then
    if not connection.ready then
      local token, origin = {}, api.nvim_get_current_win()
      pending_open = token
      connection:when_ready(function()
        if pending_open == token then
          pending_open = nil
          if api.nvim_get_current_win() == origin then
            open(source, action, opts, on_cancel, resume_target, resolve_target)
          end
        end
      end)
      return
    end
    if source.type == "git_files" and not connection.git_files_enabled then
      notify("Update the kiri worker to use the Git files picker")
      return
    end
    if source.type == "named" and not connection.named_sources_enabled then
      notify("Update the kiri worker to use configured sources")
      return
    end
  end
  if active then
    close(active, true)
  end
  next_session = next_session + 1
  local query = (opts.query or ""):gsub("[\r\n]", " ")
  if source.type == "files" or source.type == "grep" or source.type == "git_files" then
    resolve_target = file_preview
  end
  local picker = {
    id = next_session,
    client = connection,
    origin = api.nvim_get_current_win(),
    files = source.type == "files",
    named = source.type == "named",
    previewable = resolve_target ~= nil,
    resolve_target = resolve_target,
    grep = source.type == "grep",
    show_preview = opts.preview == nil and settings.preview ~= false or opts.preview == true,
    width = opts.width or settings.width,
    height = opts.height or settings.height,
    action = action,
    on_cancel = on_cancel,
    resume = not on_cancel and {
      source = source,
      action = action,
      opts = vim.tbl_extend("force", {}, opts),
      resolve_target = resolve_target,
    } or nil,
    resume_target = resume_target,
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
  local geometry = picker_geometry(picker)
  picker.list_win = api.nvim_open_win(picker.list_buf, false, {
    relative = "editor",
    row = geometry.list.row,
    col = geometry.list.col,
    width = geometry.list.width,
    height = geometry.list.height,
    style = "minimal",
    border = "rounded",
    focusable = false,
    title = " Searching… ",
  })
  picker.prompt_win = api.nvim_open_win(picker.prompt_buf, true, {
    relative = "editor",
    row = geometry.prompt.row,
    col = geometry.prompt.col,
    width = geometry.prompt.width,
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
  api.nvim_create_autocmd("VimResized", {
    group = picker.group,
    callback = function()
      apply_layout(picker)
    end,
  })
  local function map(lhs, fn, mode)
    vim.keymap.set(mode or { "i", "n" }, lhs, fn, { buffer = picker.prompt_buf, silent = true, nowait = true })
  end
  map("<CR>", function()
    accept(picker)
  end)
  map("<Esc>", "<Esc>", "i")
  map("<Esc>", function()
    close(picker, true)
  end, "n")
  map("<C-c>", function()
    close(picker, true)
  end)
  map("q", function()
    close(picker, true)
  end, "n")
  map("j", function()
    navigate(picker, 1)
  end, "n")
  map("k", function()
    navigate(picker, -1)
  end, "n")
  map("gg", function()
    navigate(picker, -math.huge)
  end, "n")
  map("G", function()
    navigate(picker, math.huge)
  end, "n")
  map("<C-f>", function()
    navigate(picker, api.nvim_win_get_height(picker.list_win), true)
  end, "n")
  map("<C-b>", function()
    navigate(picker, -api.nvim_win_get_height(picker.list_win), true)
  end, "n")
  map("<C-d>", function()
    navigate(picker, math.max(1, math.floor(api.nvim_win_get_height(picker.list_win) / 2)), true)
  end, "n")
  map("<C-u>", function()
    navigate(picker, -math.max(1, math.floor(api.nvim_win_get_height(picker.list_win) / 2)), true)
  end, "n")
  map("i", "i", "n")
  map("a", "a", "n")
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
  if picker.previewable then
    map("<M-p>", function()
      picker.show_preview = not picker.show_preview
      apply_layout(picker)
    end)
    for _, key in ipairs({ "<C-d>", "<C-u>" }) do
      map(key, function()
        if preview_valid(picker) then
          api.nvim_win_call(picker.preview_win, function()
            vim.cmd.normal({ args = { vim.keycode(key) }, bang = true })
          end)
        end
      end, "i")
    end
  end
  apply_layout(picker)
  local search = {}
  local keys = { "matcher", "case_sensitive", "sort", "empty_query_sort", "limit", "history_weight" }
  if source.type == "grep" then
    keys = { "matcher", "case_sensitive", "limit" }
  end
  for _, key in ipairs(keys) do
    search[key] = opts[key]
  end
  picker.search = next(search) and search or nil
  picker.open_request = request(picker, {
    type = "open",
    revision = picker.revision,
    query = picker.query,
    source = source,
    options = picker.search,
  })
  if not picker.open_request then
    close(picker, false)
    return
  end
  if (opts.initial_mode or settings.initial_mode) == "normal" then
    vim.cmd.stopinsert()
  else
    vim.cmd.startinsert({ bang = true })
  end
end

local function resume_local()
  if not last_picker then
    no_picker()
    return
  end
  open(last_picker.source, last_picker.action, last_picker.opts, nil, last_picker.selected, last_picker.resolve_target)
end

---Reopen a file/grep search from the shared store, or a local custom picker.
function M.resume()
  pending_resume = nil
  pending_open = nil
  if active and active.resume then
    close(active, true)
  end
  if last_picker and not shared_resume_source(last_picker.source) then
    resume_local()
    return
  end
  local connection = connect()
  if not connection then
    return
  end
  local pending = {}
  pending_resume = pending
  connection:when_ready(function(enabled)
    if pending_resume ~= pending then
      return
    end
    if enabled then
      pending.request_id = send(connection, { type = "load_resume" })
      if not pending.request_id then
        pending_resume = nil
      end
    else
      pending_resume = nil
      resume_local()
    end
  end)
end

local function open_file(path)
  local buf = vim.fn.bufadd(path)
  if buf == 0 then
    error("cannot open " .. path)
  end
  vim.bo[buf].buflisted = true
  api.nvim_set_current_buf(buf)
end

local function jump(line, column)
  if type(line) ~= "number" then
    return
  end
  local buf = api.nvim_get_current_buf()
  local position = location.cursor(line, column, api.nvim_buf_line_count(buf), function(row)
    return api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
  end)
  if position then
    api.nvim_win_set_cursor(0, position)
    vim.cmd.normal({ args = { "zvzz" }, bang = true })
  end
end

local function open_hit(path, hit)
  open_file(path)
  jump(hit.line, hit.column)
end

local function open_existing_file(path)
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    error("not a readable file: " .. path)
  end
  open_file(path)
end

local function open_target(target)
  if target.bufnr then
    if not api.nvim_buf_is_valid(target.bufnr) then
      error("buffer no longer exists")
    end
    api.nvim_set_current_buf(target.bufnr)
  else
    open_existing_file(target.path)
  end
  jump(target.line, target.column)
end

reopen_shared = function(state)
  local source = state.source
  local opts = {}
  for key, value in pairs(state.options or {}) do
    if value ~= vim.NIL then
      opts[key] = value
    end
  end
  opts.query = state.query
  if type(state.preview) == "boolean" then
    opts.preview = state.preview
  end
  local selected
  if type(state.selected) == "table" then
    selected = {
      value = state.selected.value,
      line = type(state.selected.line) == "number" and state.selected.line or nil,
      column = type(state.selected.column) == "number" and state.selected.column or nil,
    }
  end
  if source.type == "grep" then
    opts.title = "Grep"
    open(source, open_hit, opts, nil, selected)
  else
    open(source, open_file, opts, nil, selected)
  end
end

---Find files in opts.cwd (the current working directory by default).
function M.files(opts)
  opts = opts or {}
  local root = vim.fn.fnamemodify(opts.cwd or vim.fn.getcwd(), ":p")
  local files = { hidden = opts.hidden, respect_ignore = opts.respect_ignore }
  open({ type = "files", root = root, options = next(files) and files or nil }, open_file, opts)
end

---Search file contents under opts.cwd (the current working directory by
---default) as you type. Accepting a hit opens the file at the hit's position.
function M.grep(opts)
  opts = vim.tbl_extend("keep", opts or {}, { title = "Grep" })
  local root = vim.fn.fnamemodify(opts.cwd or vim.fn.getcwd(), ":p")
  local files = { hidden = opts.hidden, respect_ignore = opts.respect_ignore }
  open({ type = "grep", root = root, options = next(files) and files or nil }, open_hit, opts)
end

local function valid_coordinate(value)
  return value == nil or (type(value) == "number" and value >= 1 and value <= 0xffffffff and value % 1 == 0)
end

local function pick_items(items, format_item, on_select, opts, on_cancel)
  local wire, targets = {}, {}
  local originals = on_select and {} or nil
  for i, item in ipairs(items) do
    local text = format_item(item)
    assert(type(text) == "string", "kiri items must be strings or tables with a text field")
    wire[i] = { text = text, value = tostring(i) }
    if originals then
      originals[i] = item
    end
    local target = not on_cancel and type(item) == "table" and rawget(item, "target")
    if type(target) == "table" then
      local path, bufnr = rawget(target, "path"), rawget(target, "bufnr")
      local line, column = rawget(target, "line"), rawget(target, "column")
      local is_path = type(path) == "string" and path ~= "" and bufnr == nil
      local is_buffer = type(bufnr) == "number" and bufnr >= 0 and bufnr % 1 == 0 and path == nil
      if (is_path or is_buffer) and valid_coordinate(line) and valid_coordinate(column) then
        targets[i] = {
          path = is_path and vim.fn.fnamemodify(path, ":p") or nil,
          bufnr = is_buffer and (bufnr == 0 and api.nvim_get_current_buf() or bufnr) or nil,
          line = line,
          column = column,
        }
      end
    end
    assert(on_select or targets[i], "kiri items without a callback require a valid file or buffer target")
  end
  local resolve_target = next(targets) and function(value)
    return targets[tonumber(value)]
  end or nil
  open({ type = "items", items = wire }, function(value)
    local index = tonumber(value)
    if on_select then
      on_select(originals[index], index)
    else
      open_target(targets[index])
    end
  end, opts, on_cancel, nil, resolve_target)
end

---Pick from strings or { text = string, target? = table, ... } items.
---Omit the callback to open the target. Callbacks receive the original item.
function M.pick(items, on_select, opts)
  assert(type(items) == "table", "kiri items must be a table")
  if type(on_select) == "table" and opts == nil then
    opts, on_select = on_select, nil
  end
  assert(on_select == nil or type(on_select) == "function", "kiri on_select must be a function")
  pick_items(items, function(item)
    return type(item) == "table" and item.text or item
  end, on_select and function(item)
    on_select(item)
  end or nil, opts or {})
end

---Browse the current repository's tracked files.
function M.git_files(opts)
  opts = vim.tbl_extend("keep", opts or {}, { title = "Git files" })
  local root = vim.fn.fnamemodify(opts.cwd or vim.fn.getcwd(), ":p")
  open({ type = "git_files", root = root }, open_existing_file, opts)
end

local function named_preview(_, item)
  if type(item.path) == "string" then
    return file_preview(item.path, item)
  end
end

---Pick a built-in source or a source defined in the Kiri configuration.
---For configured sources, opts.on_select receives the absolute path for file
---targets (otherwise the original text), and the match including its label.
function M.source(name, opts)
  assert(type(name) == "string" and name ~= "", "kiri source name must be a nonempty string")
  if name == "files" then
    return M.files(opts)
  elseif name == "grep" then
    return M.grep(opts)
  elseif name == "git_files" then
    return M.git_files(opts)
  elseif name == "stdin" then
    notify("The stdin source is only available in the kiri terminal CLI")
    return
  end
  opts = vim.tbl_extend("keep", opts or {}, { title = name })
  local on_select = opts.on_select
  assert(on_select == nil or type(on_select) == "function", "kiri on_select must be a function")
  local root = vim.fn.fnamemodify(opts.cwd or vim.fn.getcwd(), ":p")
  open({ type = "named", name = name, root = root }, function(value, item)
    if on_select then
      on_select(value, item)
    elseif type(item.path) == "string" then
      open_existing_file(item.path)
    else
      vim.notify("No file target for the selection", vim.log.levels.INFO, { title = "kiri" })
    end
  end, opts, nil, nil, named_preview)
end

---Browse listed Neovim buffers.
function M.buffers(opts)
  M.pick(sources.buffers(), vim.tbl_extend("keep", opts or {}, { title = "Buffers" }))
end

---Browse Neovim diagnostics. Set opts.bufnr to limit the picker to one buffer.
function M.diagnostics(opts)
  opts = vim.tbl_extend("keep", opts or {}, { title = "Diagnostics" })
  M.pick(sources.diagnostics(opts), opts)
end

---A vim.ui.select-compatible picker.
function M.select(items, opts, on_choice)
  opts = opts or {}
  local function cancel()
    on_choice(nil, nil)
  end
  if #items == 0 then
    vim.schedule(cancel)
    return
  end
  pick_items(items, opts.format_item or tostring, on_choice, {
    title = opts.prompt or "Select one of:",
    width = opts.width,
    height = opts.height,
    empty_query_sort = "index:asc",
    limit = #items,
  }, cancel)
end

---Configure worker bootstrap. By default it starts on the first picker.
function M.setup(opts)
  opts = opts or {}
  settings = vim.tbl_extend("force", settings, opts)
  if opts.ui_select == true and vim.ui.select ~= M.select then
    previous_select = vim.ui.select
    vim.ui.select = M.select
  elseif opts.ui_select == false and previous_select then
    if vim.ui.select == M.select then
      vim.ui.select = previous_select
    end
    previous_select = nil
  end
  if settings.prewarm then
    vim.schedule(connect)
  end
end

function M.shutdown()
  pending_resume = nil
  pending_open = nil
  if active then
    close(active, true)
  end
  if client then
    local connection = client
    client = nil
    connection:shutdown()
  end
end

return M
