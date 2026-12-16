local api = vim.api
local M = {}

local function buffer_label(bufnr)
  local name = api.nvim_buf_get_name(bufnr)
  if name == "" then
    return ("[No Name] #%d"):format(bufnr)
  end
  return vim.fn.fnamemodify(name, ":.")
end

function M.buffers()
  local candidates = {}
  for _, bufnr in ipairs(api.nvim_list_bufs()) do
    if vim.fn.buflisted(bufnr) == 1 then
      candidates[#candidates + 1] = { text = buffer_label(bufnr), target = { bufnr = bufnr } }
    end
  end
  return candidates
end

function M.diagnostics(opts)
  opts = opts or {}
  local bufnr = opts.bufnr
  if bufnr == 0 then
    bufnr = api.nvim_get_current_buf()
  end
  local candidates, labels = {}, {}
  for _, diagnostic in ipairs(vim.diagnostic.get(bufnr, { severity = opts.severity })) do
    local buf = diagnostic.bufnr
    if api.nvim_buf_is_valid(buf) then
      local label = labels[buf]
      if not label then
        label = buffer_label(buf)
        labels[buf] = label
      end
      local line, column = diagnostic.lnum + 1, diagnostic.col + 1
      candidates[#candidates + 1] = {
        text = ("%s:%d:%d: %s: %s"):format(
          label,
          line,
          column,
          vim.diagnostic.severity[diagnostic.severity],
          diagnostic.message
        ),
        target = { bufnr = buf, line = line, column = column },
      }
    end
  end
  return candidates
end

return M
