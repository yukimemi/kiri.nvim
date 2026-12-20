<p align="center"><img src="assets/logo.svg" alt="kiri.nvim — Cut through the noise." width="360"></p>

# kiri.nvim (霧)

> Cut through the noise.

An asynchronous, progressive Neovim frontend for the [kiri](https://github.com/yukimemi/kiri) native search engine. One lazily-started Rust worker per Neovim instance serves file, live grep and custom-item pickers over versioned MessagePack stdio. Windows, Linux and macOS share the same matcher, sorter, configuration and selection history as the terminal CLI.

![kiri.nvim demo](vhs/demo.gif)

The demo shows file filtering, match highlighting, navigation, romaji-to-Japanese
search with Migemo, and custom item selection.

Regenerate it with `bash vhs/regen.sh` (Docker required; use WSL on Windows),
or run the **Regenerate demo GIF** workflow. No credentials are needed to record the demo.

## Installation

### rvpm (recommended)

Add this to your [rvpm](https://github.com/yukimemi/rvpm) `config.toml` and run
`rvpm sync`:

```toml
[[plugins]]
url = "yukimemi/kiri.nvim"
build = "cargo install kiri-cli --locked"
```

`build` installs the `kiri` worker from crates.io; Cargo and a Rust toolchain
are required. Make sure Cargo's `bin` directory is on Neovim's `PATH`. If the
plugin is already installed, run `rvpm sync --rebuild kiri.nvim` to run the
hook without waiting for a plugin update. Omit `build` if you manage `kiri`
separately.

To use the prebuilt release on x64 Windows without a Rust toolchain there,
replace the `build` line with this template conditional (`is_windows()` needs
rvpm 3.55.0 or later). The Windows `build_lua` hook uses `curl.exe` and
`tar.exe` and installs into `%USERPROFILE%\.local\bin`; add that directory to
Neovim's `PATH`. Linux and macOS still use Cargo.

```toml
{% if is_windows() %}
build_lua = '''
local bin = vim.fs.joinpath(vim.env.USERPROFILE, ".local", "bin")
local exe = vim.fs.joinpath(bin, "kiri.exe")
local tmp = vim.fn.tempname()
local zip = tmp .. ".zip"
local url = "https://github.com/yukimemi/kiri/releases/latest/download/kiri-x86_64-pc-windows-msvc.zip"
local function run(args)
  local result = vim.system(args, { text = true }):wait()
  assert(result.code == 0, result.stderr)
end
vim.fn.mkdir(bin, "p")
vim.fn.mkdir(tmp, "p")
run({ "curl.exe", "-fsSL", url, "-o", zip })
run({ "tar.exe", "-xf", zip, "-C", tmp, "kiri.exe" })
-- A running kiri.exe cannot be overwritten, but it can be renamed.
for _, old in ipairs(vim.fn.glob(exe .. ".*.old", false, true)) do
  vim.fn.delete(old)
end
if vim.uv.fs_stat(exe) then
  assert(os.rename(exe, ("%s.%d.old"):format(exe, vim.uv.hrtime())))
end
assert(vim.uv.fs_copyfile(vim.fs.joinpath(tmp, "kiri.exe"), exe))
vim.fn.delete(zip)
vim.fn.delete(tmp, "rf")
'''
{% else %}
build = "cargo install kiri-cli --locked"
{% endif %}
```

### Other plugin managers

Install `kiri` from the [release downloads](https://github.com/yukimemi/kiri/releases/latest)
or run `cargo install kiri-cli --locked`. Put the executable on Neovim's
`PATH` or set `bin` to its absolute path in `setup()`. The worker must speak
protocol version 2; older workers fail with `incompatible kiri protocol version`.

Then add the plugin to Neovim's runtimepath. For example, with
[lazy.nvim](https://github.com/folke/lazy.nvim):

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
  initial_mode = "insert", -- or "normal"
  ui_select = false, -- opt in to replacing vim.ui.select
  width = 0.9, -- fraction of editor width, or fixed columns
  height = 0.9, -- fraction of editor height, or fixed rows
  -- config = "/path/to/config.toml",
})

require("kiri").files({ cwd = vim.fn.getcwd(), matcher = "fuzzy_migemo" })
```

Run `:KiriFiles` or `:KiriFiles {directory}`. The worker is not started by default until the first picker and remains alive until Neovim exits.

Pickers start in Insert mode by default. Set `initial_mode = "normal"` in `setup()` or in any picker's options to start in Normal mode instead.

`width` and `height` size the entire picker, including the prompt, borders
and preview when present. Values from `0` to `1` are fractions of the
available editor area (excluding the command line); values greater than
`1` are fixed column or row counts. Sizes are clamped to fit the editor, and
the picker remains centered and updates on resize. The default is 90% width
and 90% height, with no fixed row cap. Override either dimension for an
individual picker, for example `require("kiri").files({ height = 30 })`.

| Key | Insert mode | Normal mode |
| --- | --- | --- |
| `<Esc>` | Enter Normal mode | Close picker |
| `<C-c>` | Close picker | Close picker |
| `j` / `k` | Type characters | Navigate down / up |
| `gg` / `G` | Type characters | Jump to first / last result |
| `<C-f>` / `<C-b>` | Default Insert mode behavior | Move one results page down / up |
| `<C-d>` / `<C-u>` | Scroll preview down / up | Move half a results page down / up |
| `i` / `a` | Type characters | Enter Insert mode |
| `q` | Type character | Close picker |
| `<C-n>` / `<C-p>` or arrows | Navigate | Navigate |
| `<CR>` | Select | Select |

A new picker selects the first result until you explicitly navigate.
After navigation, it follows the selected candidate as results are reranked.
Live grep starts over on each query because its hits belong to that search.

### Resume

Run `:KiriResume` or map a key to reopen the last picker:

```lua
vim.keymap.set("n", "<leader>fr", function()
  require("kiri").resume()
end, { desc = "Resume picker" })
```

Files, grep and custom item pickers can be resumed after dismissal or selection.
The search directory, query, search options, preview preference and selected
item are restored when available. Results are searched again, so filesystem
changes are reflected.

With a worker supporting shared resume, file and grep searches are saved in
kiri's history database and can be resumed across Neovim restarts or from
the terminal with `kiri resume`. A search saved by the CLI can also be resumed
with `:KiriResume`. Older protocol v2 workers, or workers with
`[history] resume = false` or `enabled = false`, resume within the current
Neovim session only.

Configured sources and custom item pickers resume within Neovim only. If
the last picker in this instance was one of those, it takes precedence over
the shared search. `vim.ui.select` requests are one-shot and do not replace
the last resumable picker.

### Live grep

```lua
require("kiri").grep({ cwd = vim.fn.getcwd(), query = "TODO", matcher = "fuzzy_migemo" })
```

Run `:KiriGrep` or `:KiriGrep {directory}`. File contents are searched as you type; every hit is a line shown as `path:line: text` with the matched text highlighted. `<CR>` opens the file at the hit's line and column. With `matcher = "regex"` the query is a regular expression, with a Migemo matcher (`migemo`, `fuzzy_migemo`, `exact_migemo`) romaji such as `giji` also finds Japanese text such as 議事録, and with `fuzzy` or `exact` it is a literal substring. Smart case applies unless `case_sensitive` is set. Grep ignores hidden files and respects ignore files like the files picker (`hidden`, `respect_ignore`), stops after `limit` hits, and selections are never recorded in history. Matcher, case and result limit can also be set per picker in the engine configuration (`[pickers.grep]`).

Options: `cwd`, `query`, `matcher`, `case_sensitive`, `limit`, `hidden`, `respect_ignore`, `preview`, `title`, `initial_mode`, `width`, `height`.

### Preview

Pickers with file or buffer targets show a floating preview to the right of
the list. A target with a line number is centered and highlighted; other
targets are previewed from the top. Disk previews are requested asynchronously
from the worker after a short pause (about 30 ms). A reply that arrives after
the selection changed or the picker closed is discarded. Binary and unreadable
files show a placeholder; `…` marks content past the preview.

| Key (in the prompt) | Action |
| --- | --- |
| `<M-p>` | Toggle the preview |
| `<C-d>` / `<C-u>` (Insert mode only) | Scroll the preview down / up |

The preview is on by default. Disable it globally with `setup({ preview = false })` or per picker with `preview = false`. It is hidden automatically while the editor is narrower than 100 columns or the requested picker width is too small for both panes, and returns when there is enough space. Plain custom items without a target do not have a preview.

Custom items preserve their identity, even with duplicate labels:

```lua
require("kiri").pick({ "red", "green", { text = "blue", value = 3 } }, function(item)
  print(vim.inspect(item))
end, { sort = "alphabetical" })
```

Matcher, sorter, file discovery and history settings are shared with kiri through teravars. See the [engine configuration](https://github.com/yukimemi/kiri#configuration). Per-picker options override the shared settings. The plugin and engine can be upgraded independently as long as their protocol versions match.

With kiri 0.11.0 or newer, the plugin also renders the worker's styled label parts. Configure them in the same `[pickers.<name>.display_parts]` tables as in the terminal picker. The `accent` and `muted` styles use the `KiriLabelAccent` and `KiriLabelMuted` highlight groups, which default to `Special` and `Comment`. Override those groups in your colorscheme if desired. Search matches take precedence over the label colors, and older workers still display plain labels.

### `vim.ui.select`

Enable Kiri for Neovim's built-in selection UI (including LSP code actions and
plugins using `vim.ui.select`):

```lua
require("kiri").setup({ ui_select = true })
```

Or use `require("kiri").select(items, opts, on_choice)` directly without
replacing the global function. The picker honors `opts.prompt` and
`opts.format_item`, also accepts `width` and `height`, returns the original item and its one-based index, and
calls `on_choice(nil, nil)` when dismissed. Empty lists are cancelled without
starting a worker. Use `setup({ ui_select = false })` to restore the previous
selection UI.

### Built-in sources

| Command | Lua | Candidates |
| --- | --- | --- |
| `:KiriGitFiles [directory]` | `require("kiri").git_files({ cwd = "." })` | Tracked files in the containing Git repository |
| `:KiriBuffers` | `require("kiri").buffers()` | Listed buffers, including unnamed buffers |
| `:KiriDiagnostics` | `require("kiri").diagnostics()` | Diagnostics from all buffers by default |

Git files requires `git` on `PATH` and a `kiri` worker with Git discovery
support. It reads the index of the containing repository, so a path deleted
from the working tree can still appear and will report that it cannot be
opened. Git file searches resume within Neovim only.

To limit diagnostics to the current buffer, pass `{ bufnr = 0 }`. Pass
`{ severity = vim.diagnostic.severity.ERROR }` to show only errors. Entries
preview and jump to the diagnostic location. Modified buffers are previewed
from memory, not from disk.

### Shared named sources

Define a source in the Kiri configuration to use it from both the terminal
and Neovim. For example, to read paths from a line-delimited list:

```toml
[sources.notes]
kind = "path_list"
file = "notes.list"

[pickers.notes.sorter]
empty_query_order = "alphabetical:asc"
```

Use `kiri pick notes` in a terminal, `:KiriPick notes [directory]` in Neovim,
or `require("kiri").source("notes", { cwd = "/path/to/project" })` in Lua.
The directory defaults to Neovim's current working directory. Search, sort
and label settings come from `[pickers.notes]`; Lua can override the usual
per-picker search and window options. A `command` source uses `argv` and
prints one JSON object per line, with a `path`, `text`, or both. Only a
`path` makes the entry previewable and opens the file on `<CR>`. With a
text-only entry, `<CR>` reports that there is no file target.

To handle selections yourself, pass an `on_select(value, match)` callback
in the Lua options for a configured source. `value` is the resolved
file path for entries with a `path`, or the original text for plain entries.
The match also contains the displayed label (`match.text`) and, for file
entries, `match.path`. A callback replaces opening the file, but does not
disable file preview.

Configured sources need a worker that supports named sources. `files`,
`grep` and `git_files` also work with `:KiriPick` and `source()` and have
the same behavior and worker requirements as their dedicated APIs. `stdin`
is only available in the terminal CLI.

### Custom items

Collect candidates however you like: a Neovim API, another plugin, or a
one-shot command run with `vim.system`. Pass the resulting list to `pick()`:

```lua
require("kiri").pick({
  { text = "Project notes", target = { path = "notes.md" } },
  { text = "Current edit", target = { bufnr = 0, line = 15, column = 3 } },
}, { title = "Places", empty_query_sort = "index:asc" })
```

`text` is the searchable label. A target has either a `path` (relative to
the working directory at invocation, or absolute) or a `bufnr` (`0` captures
the current buffer). `line` and `column` are optional and 1-based; the
column counts bytes. Without a callback, each item needs a target and
`<CR>` opens it. Pass
`pick(items, on_select, opts)` to replace that action; `on_select` still
receives the original item, including extra fields, even if labels repeat.
With a custom callback, recognized targets can still be previewed; other
`target` values are treated as application metadata.

Custom file targets use the native worker's file preview. If the preview
says `items cannot be previewed`, update the `kiri` executable to a build
that supports file preview for custom items. Buffer previews do not need
that worker change. Custom pickers resume within Neovim only; resuming
restores the original list, not a fresh call to its source.

## Development

```sh
stylua --check .
```

For the standalone Neovim tests, clone mini.nvim into `deps/mini.nvim` and run:

```sh
nvim -u NONE -l scripts/run_tests.lua tests/test_startup.lua
nvim -u NONE -l scripts/run_tests.lua tests/test_layout.lua
nvim -u NONE -l scripts/run_tests.lua tests/test_preview.lua
nvim -u NONE -l scripts/run_tests.lua tests/test_named_sources.lua
```

For the end-to-end smoke test, first build the Rust worker in the separate `kiri` repository, then put its executable on PATH or set `KIRI_BIN` to its absolute path:

```sh
nvim --headless -u NONE --cmd "set rtp+=." -l tests/smoke.lua
```

The latter exercises real IPC, query revisions, custom item identity, Unicode
file selection, live grep, preview, built-in sources, and worker shutdown.
To exercise a Git index larger than a protocol frame:

```sh
nvim --headless -u NONE --cmd "set rtp+=." -l tests/git_files_smoke.lua
```

To exercise a configured source with a worker that supports named sources:

```sh
nvim --headless -u NONE --cmd "set rtp+=." -l tests/named_sources_smoke.lua
```

To exercise shared resume with a worker that supports it, also run:

```sh
nvim --headless -u NONE --cmd "set rtp+=." -l tests/resume_smoke.lua
```
