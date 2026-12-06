local T = MiniTest.new_set()

T["missing worker does not affect lazy startup or leave picker windows"] = function()
  local original_notify = vim.notify
  local messages = {}
  vim.notify = function(message, level)
    messages[#messages + 1] = { message, level }
  end
  local kiri = require("kiri")
  local ok, err = xpcall(function()
    kiri.setup({ bin = vim.fn.tempname(), prewarm = false })
    vim.wait(50, function()
      return #messages > 0
    end, 5)
    MiniTest.expect.equality(#messages, 0)

    local windows = vim.api.nvim_list_wins()
    vim.cmd.runtime("plugin/kiri.lua")
    vim.cmd.KiriResume()
    MiniTest.expect.equality(vim.api.nvim_list_wins(), windows)
    MiniTest.expect.equality(#messages, 1)
    MiniTest.expect.equality(messages[1][2], vim.log.levels.ERROR)
    assert(messages[1][1]:find("could not start kiri", 1, true), messages[1][1])
    messages = {}
    vim.cmd.KiriFiles()
    MiniTest.expect.equality(vim.api.nvim_list_wins(), windows)
    MiniTest.expect.equality(#messages, 1)
    MiniTest.expect.equality(messages[1][2], vim.log.levels.ERROR)
    assert(messages[1][1]:find("could not start kiri", 1, true), messages[1][1])

    local calls = {}
    local function chosen(item, index)
      calls[#calls + 1] = { item = item, index = index }
    end
    messages = {}
    kiri.select({}, {}, chosen)
    assert(vim.wait(1000, function()
      return #calls == 1
    end, 5))
    MiniTest.expect.equality(calls[1], {})
    MiniTest.expect.equality(#messages, 0)
    kiri.select({ "item" }, {}, chosen)
    assert(vim.wait(1000, function()
      return #calls == 2
    end, 5))
    MiniTest.expect.equality(calls[2], {})
    MiniTest.expect.equality(#messages, 1)
    MiniTest.expect.equality(vim.api.nvim_list_wins(), windows)

    messages = {}
    kiri.setup({ prewarm = true })
    assert(
      vim.wait(1000, function()
        return #messages > 0
      end, 5),
      "prewarm did not start worker"
    )
    MiniTest.expect.equality(messages[1][2], vim.log.levels.ERROR)
  end, debug.traceback)
  kiri.shutdown()
  vim.notify = original_notify
  if not ok then
    error(err)
  end
end

return T
