local uv = vim.uv or vim.loop
local M = {}
local Client = {}
Client.__index = Client

local VERSION = 2
local MAX_FRAME_SIZE = 16 * 1024 * 1024

-- Each pipe read can end anywhere in a header or payload, or contain many
-- frames. Retain only the incomplete frame and concatenate its parts once.
local function decoder(emit)
  local header, length, remaining, parts = "", nil, 0, {}
  return function(chunk)
    local cursor = 1
    while cursor <= #chunk do
      if not length then
        local count = math.min(4 - #header, #chunk - cursor + 1)
        header = header .. chunk:sub(cursor, cursor + count - 1)
        cursor = cursor + count
        if #header == 4 then
          local a, b, c, d = header:byte(1, 4)
          length = ((a * 256 + b) * 256 + c) * 256 + d
          if length == 0 or length > MAX_FRAME_SIZE then
            error("invalid kiri frame length: " .. length)
          end
          remaining, header = length, ""
        end
      else
        local count = math.min(remaining, #chunk - cursor + 1)
        parts[#parts + 1] = chunk:sub(cursor, cursor + count - 1)
        cursor, remaining = cursor + count, remaining - count
        if remaining == 0 then
          local event = vim.mpack.decode(table.concat(parts))
          length, parts = nil, {}
          if type(event) ~= "table" or type(event.type) ~= "string" then
            error("invalid kiri event")
          end
          emit(event)
        end
      end
    end
  end
end

local function close(handle)
  if handle and not handle:is_closing() then
    handle:close()
  end
end

function Client:fail(message)
  if self.dead then
    return
  end
  self.dead = true
  self.ready_callbacks = {}
  close(self.stdin)
  close(self.stdout)
  close(self.stderr)
  if self.process and not self.process:is_closing() then
    self.process:kill("sigterm")
  end
  if not self.closing then
    self.on_error(message)
  end
end

function Client:request(message)
  if self.dead or self.closing then
    return nil, "kiri worker has closed"
  end
  self.request_id = self.request_id + 1
  message.request_id = self.request_id
  local ok, payload = pcall(vim.mpack.encode, message)
  if not ok then
    return nil, tostring(payload)
  end
  local n = #payload
  if n == 0 or n > MAX_FRAME_SIZE then
    return nil, "kiri request exceeds frame size limit"
  end
  local header =
    string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
  local req, err = self.stdin:write({ header, payload }, function(write_error)
    if write_error then
      vim.schedule(function()
        self:fail("writing to kiri: " .. write_error)
      end)
    end
  end)
  if not req then
    return nil, tostring(err)
  end
  return message.request_id
end

function Client:when_ready(callback)
  if self.ready then
    callback(self.resume_enabled)
  else
    self.ready_callbacks[#self.ready_callbacks + 1] = callback
  end
end

function Client:shutdown()
  if self.dead or self.closing then
    return
  end
  -- A picker closed before hello may have a resume save waiting for
  -- capability negotiation. Let it enqueue the save before shutdown.
  if not self.ready and #self.ready_callbacks > 0 then
    vim.wait(2000, function()
      return self.ready or self.dead
    end, 10)
    if self.dead or self.closing then
      return
    end
  end
  self:request({ type = "shutdown" })
  self.closing = true
  -- Wait for queued writes, then close the worker's input. EOF also triggers
  -- worker cleanup if Neovim exits before the shutdown frame is delivered.
  local req = self.stdin:shutdown(function()
    close(self.stdin)
  end)
  if not req then
    close(self.stdin)
  end
  -- VimLeavePre can be followed immediately by process exit. Drain the
  -- worker through shutdown so preceding saves have reached the store.
  vim.wait(2000, function()
    return self.exit_message ~= nil or self.dead
  end, 10)
end

function M.start(opts, on_event, on_error)
  local self = setmetatable({
    stdin = uv.new_pipe(false),
    stdout = uv.new_pipe(false),
    stderr = uv.new_pipe(false),
    request_id = 0,
    ready_callbacks = {},
    on_error = on_error,
    stderr_text = "",
  }, Client)
  local args = {}
  if opts.config then
    args = { "--config", opts.config }
  end
  args[#args + 1] = "serve"
  args[#args + 1] = "--stdio"
  local process, err = uv.spawn(opts.bin or "kiri", {
    args = args,
    stdio = { self.stdin, self.stdout, self.stderr },
    hide = true,
  }, function(code, signal)
    close(self.process)
    close(self.stdin)
    -- Let the stdout reader drain any final events before EOF.
    vim.schedule(function()
      self.exit_message = ("kiri worker exited (%d, signal %d)"):format(code, signal)
      if self.stdout_eof then
        self:fail(self.exit_message .. (self.stderr_text ~= "" and ": " .. self.stderr_text or ""))
      end
    end)
  end)
  if not process then
    close(self.stdin)
    close(self.stdout)
    close(self.stderr)
    return nil, "could not start kiri: " .. tostring(err)
  end
  self.process = process
  local decode = decoder(function(event)
    if event.type == "hello" then
      if event.version ~= VERSION or event.request_id ~= self.hello_id then
        self:fail("incompatible kiri protocol version")
      else
        self.ready = true
        self.resume_enabled = event.resume == true
        self.git_files_enabled = event.git_files == true
        self.named_sources_enabled = type(event.capabilities) == "table"
          and vim.tbl_contains(event.capabilities, "named_sources")
        local callbacks = self.ready_callbacks
        self.ready_callbacks = {}
        if not self.closing then
          for _, callback in ipairs(callbacks) do
            callback(self.resume_enabled)
          end
        end
      end
    elseif self.ready or event.type == "error" then
      if not self.closing then
        on_event(event)
      end
    else
      self:fail("kiri worker did not complete protocol handshake")
    end
  end)
  self.stdout:read_start(function(read_error, chunk)
    vim.schedule(function()
      if self.dead then
        return
      end
      if read_error then
        self:fail("reading from kiri: " .. read_error)
      elseif chunk then
        local ok, decode_error = pcall(decode, chunk)
        if not ok then
          self:fail("invalid kiri response: " .. tostring(decode_error))
        end
      else
        self.stdout_eof = true
        if self.exit_message or not self.closing then
          self:fail(
            (self.exit_message or "kiri worker closed its output")
              .. (self.stderr_text ~= "" and ": " .. self.stderr_text or "")
          )
        else
          close(self.stdout)
        end
      end
    end)
  end)
  self.stderr:read_start(function(_, chunk)
    if chunk then
      self.stderr_text = (self.stderr_text .. chunk):sub(-8192)
    else
      close(self.stderr)
    end
  end)
  local hello_id, hello_error = self:request({ type = "hello", version = VERSION })
  if not hello_id then
    self.closing = true
    self:fail(hello_error)
    return nil, hello_error
  end
  self.hello_id = hello_id
  return self
end

return M
