<p align="center"><img src="assets/logo.svg" alt="kiri.nvim — Cut through the noise." width="360"></p>

# kiri.nvim (霧)

> Cut through the noise.

An asynchronous, progressive Neovim frontend for the [kiri](https://github.com/yukimemi/kiri) native search engine. One lazily-started Rust worker per Neovim instance serves file and custom-item pickers over versioned MessagePack stdio. Windows, Linux and macOS share the same matcher, sorter, configuration and selection history as the terminal CLI.

![kiri.nvim demo](vhs/demo.gif)

The demo shows file filtering, match highlighting, navigation, romaji-to-Japanese
search with Migemo, and custom item selection.

Regenerate it with `bash vhs/regen.sh` (Docker required; use WSL on Windows),
or run the **Regenerate demo GIF** workflow. No credentials are needed to record the demo.

## Installation

Install the `kiri` executable separately. From a local checkout of the Rust repository:

```sh
cargo install --path crates/kiri-cli --locked
```

Add `kiri.nvim` to Neovim's runtimepath with your plugin manager. For example, with lazy.nvim:

```lua
{
  "yukimemi/kiri.nvim",
  opts = {},
  keys = {
    { "<leader>ff", function() require("kiri").files() end, desc = "Find files" },
  },
}
```

For a local checkout, use your plugin manager's `dir` option or append the plugin directory to `runtimepath`.

## Usage

```lua
require("kiri").setup({
  bin = "kiri", -- executable on PATH, or an absolute path
  prewarm = false,
  -- config = "/path/to/config.toml",
})

require("kiri").files({ cwd = vim.fn.getcwd(), matcher = "fuzzy_migemo" })
```

Run `:KiriFiles` or `:KiriFiles {directory}`. Use `<C-n>` / `<C-p>` or arrow keys to navigate, `<CR>` to select, and `<Esc>` to cancel. The worker is not started by default until the first picker and remains alive until Neovim exits.

Custom items preserve their identity, even with duplicate labels:

```lua
require("kiri").pick({ "red", "green", { text = "blue", value = 3 } }, function(item)
  print(vim.inspect(item))
end, { sort = "alphabetical" })
```

Matcher, sorter, file discovery and history settings are shared with kiri through teravars. See the [engine configuration](https://github.com/yukimemi/kiri#configuration). Per-picker options override the shared settings. The plugin and engine can be upgraded independently as long as their protocol versions match.

## Development

```sh
stylua --check .
```

For the standalone Neovim tests, clone mini.nvim into `deps/mini.nvim` and run:

```sh
nvim -u NONE -l scripts/run_tests.lua tests/test_startup.lua
```

For the end-to-end smoke test, first build the Rust worker in the separate `kiri` repository, then put its executable on PATH or set `KIRI_BIN` to its absolute path:

```sh
nvim --headless -u NONE --cmd "set rtp+=." -l tests/smoke.lua
```

The latter exercises real IPC, query revisions, custom item identity, Unicode file selection and worker shutdown; it does not require a Rust checkout on the plugin runtimepath.
