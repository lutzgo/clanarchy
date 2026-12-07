# Cheat Sheet

Quick reference for the miralda/jens desktop (Umbriel + foot + nushell).

## Where is the help?

| Layer | Key |
|-------|-----|
| This sheet, anywhere | `Mod+/` (a scratchpad; `/` searches, `q` hides) |
| Umbriel | `Mod+Alt+/`: every Umbriel shortcut, searchable |
| Noctalia | `Mod+Alt+Space`: every panel by name; the table below |
| zellij | `Alt+/`: its live keybindings, searchable |
| Neovim | `Space`, then wait: which-key |
| Yazi | `~` (or `F1`) |
| foot, nushell | the tables below |

Keybind layers — each level uses a different modifier to avoid conflicts:

| Layer | Modifier | Unlock |
|-------|----------|--------|
| **Umbriel** (WM) | `Mod` (Super) | Always active |
| **Zellij** (mux) | `Alt` | Autolock (auto); `Alt+G` lock/unlock; `Alt+Z` disable autolock |
| **Neovim** (govim) | `Space` leader, `Ctrl+H/J/K/L` splits | Normal mode |
| **Nushell** | Emacs keys | Always active |

---

## Reading output

| Command | Use for |
|---------|---------|
| `bat file.nix` | View file with syntax highlighting and built-in paging |
| `command \| bat` | Pipe output through bat (syntax detect + paging) |
| `command \| less` | Classic scrollable pager (q to quit) |
| `command \| explore` | Nushell native interactive table browser |

`bat` auto-pages when output exceeds the terminal. `explore` is best for nushell tables (supports horizontal scrolling).

---

## Umbriel window management (`Mod`) — keyboard flavour

miralda and jens. The mouse flavour (biene) uses Super for the launcher,
Alt+Tab, Super+Up/Down and title bars; the full lists are in
`modules/desktop/umbriel-hm.nix`.

### Navigation

| Key | Action |
|-----|--------|
| `Mod+H/L` (or arrows) | Focus column left/right |
| `Mod+J/K` | Next/previous workspace |
| `Mod+Shift+H/L` | Move column left/right |
| `Mod+Shift+J/K` | Move window to next/previous workspace |
| `Mod+Ctrl+H/J/K/L` | Focus monitor left/down/up/right |
| `Mod+Ctrl+Shift+H/J/K/L` | Move column to monitor |
| `Mod+1-9` | Switch workspace |
| `Mod+Shift+1-9` | Move window to workspace |
| `Mod+Tab` | Overview |

### Launch

| Key | Action |
|-----|--------|
| `Mod+Return` | Terminal (foot) |
| `Mod+Shift+Return` | A new floating terminal |
| `Mod+I` / `Mod+N` / `Mod+/` | Scratchpad: terminal / Neovim (bigger) / this sheet (toggle; keeps its state) |
| `Mod+S` / `Mod+Shift+S` / `Mod+Ctrl+S` | General scratchpad: show-hide / move the window in / put it back |
| `Mod+Space` | App launcher (Noctalia) |
| `Mod+F` | Yazi (file manager) |
| `Mod+C` | Clipboard (Noctalia) |
| `Mod+P` | KeePassXC |
| `Mod+O` | On-screen keyboard (jens) |

### Touchscreen (jens, birte, ernst)

A lone window takes the full width; opening a second makes both half
(keyboard flavour and the mouse flavour's workspace 9).

| Swipe | Action |
|-------|--------|
| 1 finger up from the bottom edge | Launcher (jens) / dock (birte, ernst) |
| 2 fingers up from the bottom edge | On-screen keyboard |
| 1 finger down from the top edge | Control center |
| 1 finger in from the right / left edge | Next / previous workspace |
| 3 fingers left / right | Next / previous column |
| 3 fingers up | Overview |

### Window management

| Key | Action |
|-----|--------|
| `Mod+Q` | Close window |
| `Mod+V` | Toggle floating |
| `Mod+M` | Maximize column |
| `Mod+F11` | Fullscreen |
| `Mod+R` | Cycle column width presets |
| `Mod+[` / `Mod+]` | Consume window into the column left/right |
| `Mod+W` | Tab the column |
| `Mod+-` / `Mod+=` | Shrink/grow column width |
| `Mod+Shift+-` / `Mod+Shift+=` | Shrink/grow window height |

### Noctalia (`Mod+Alt`)

Every panel, by keyboard. `Escape` closes one; inside a panel, arrows/Tab/Enter.

| Key | Opens |
|-----|-------|
| `Mod+Alt+Space` | **All panels**: type a name, `Enter` (plugin panels too) |
| `Mod+Alt+C` / `N` / `A` / `W` / `B` | Control center: home / notifications / audio / network / bluetooth |
| `Mod+Alt+K` / `M` / `Y` | Control center: calendar / media / system |
| `Mod+Alt+T` / `G` / `Escape` | Tray drawer / wallpaper / session menu |
| `Mod+Alt+S` | Screen toolkit (OCR, colour, QR, record) |
| `Mod+Alt+Q` / `Shift+Q` | QR code / QR share |
| `Mod+Alt+U` / `O` | Disks (udiskie) / OBS controls |
| `Mod+Alt+I` / `E` | Mimir chat / OpenCode |
| `Mod+Alt+/` | Keybind cheatsheet |
| `Mod+Alt+R` / `Shift+R` | Cursor themes / cursor effects |
| `Mod+Alt+H` / `D` / `X` | Umbriel shaders / displays / companion |
| `Mod+Alt+Tab` | Workspace stack navigator |
| `Mod+Alt+Return` | Run the latest notification's action |

Toggles (`Mod+Alt+Shift+…`): `N` do-not-disturb · `W` Wi-Fi · `B` Bluetooth ·
`C` caffeine · `L` night light · `P` power profile · `H` hide/show the bar.

### Media / brightness (Noctalia OSD)

| Key | Action |
|-----|--------|
| `XF86AudioRaiseVolume/Lower/Mute` | Volume up/down/mute |
| `XF86AudioPlay/Next/Prev` | Media play-pause/next/prev |
| `XF86MonBrightnessUp/Down` | Brightness up/down |

### Session

| Key | Action |
|-----|--------|
| `Mod+Shift+E` | Quit Umbriel |
| `Mod+Shift+Escape` | Let the focused app have every shortcut (and back) |

The config reloads on save; `umbriel config validate` checks it.

---

## Zellij multiplexer (`Alt`)

Starts in **locked mode**: keys pass through to the program. The **autolock** plugin locks while nvim, yazi, fzf, git, zoxide, lazyjj, lazygit, btm, less, man or atuin run, and unlocks when they exit.

**Moving between panes works in locked mode too**, so with nvim or yazi
open in one pane: `Alt+H/J/K/L` focus pane, `Alt+Tab` next pane, `Alt+1-9`
tab, `Alt+I` a floating pane, `Alt+/` the key list. Everything else (new/close pane, scroll, launch) needs normal mode:
`Alt+G`. The **zjstatus** bar shows mode (colored pill), session name, tabs (bubble style), and time.

### Mode switching

| Key | From | Action |
|-----|------|--------|
| `Alt+G` | Normal | Disable autolock + switch to locked (manual passthrough) |
| `Alt+G` | Locked | Re-enable autolock + switch to normal |
| `Alt+Z` | Locked | Disable autolock + switch to normal (stay unlocked regardless of triggers) |

### Normal mode (after `Alt+G`)

#### Pane management

| Key | Action |
|-----|--------|
| `Alt+H/J/K/L` | Focus pane left/down/up/right |
| `Alt+N` | New pane (right) |
| `Alt+Shift+N` | New pane (down) |
| `Alt+X` | Close pane |
| `Alt+Shift+Z` | Toggle pane fullscreen |
| `Alt+Tab` | Focus next pane |
| `Alt+T` | New terminal pane |

#### Tabs

| Key | Action |
|-----|--------|
| `Alt+1-9` | Go to tab 1-9 |
| `Alt+R` | Rename tab |

#### Launch

| Key | Action |
|-----|--------|
| `Alt+E` | Open Neovim in new pane |
| `Alt+F` | Open Yazi in new pane |

#### Scroll / search / copy

| Key | Action |
|-----|--------|
| `Alt+S` | Enter scroll mode |

In scroll mode:

| Key | Action |
|-----|--------|
| `j` / `k` | Scroll down/up |
| `d` / `u` | Half-page down/up |
| `/` | Start search |
| `e` | Edit scrollback in Neovim (select + `Space y` to copy) |
| `Esc` | Back to normal mode |

In search mode (after `/` + type + `Enter`):

| Key | Action |
|-----|--------|
| `n` / `p` | Next/previous match |
| `j` / `k` | Scroll down/up |
| `Esc` | Back to scroll mode |

#### Session

| Key | Action |
|-----|--------|
| `Alt+D` | Detach session |

---

## Neovim (govim, `Space` leader)

| Key | Action |
|-----|--------|
| `Ctrl+H/J/K/L` | Focus split left/down/up/right |
| `Space ff` / `fg` / `fb` | Find files / grep project / open buffers |
| `Space /` | Global search |
| `Space w` / `q` / `wq` | Save / quit / save and quit |
| `Space y` / `p` | Yank to system clipboard / paste keeping the yank |
| `Space -` / `cw` | Yazi float at this file / at nvim's cwd |
| `Space e` | Oil (edit the directory as a buffer) |
| `Space gl` | lazygit in a float |

---

## Yazi file manager

| Key | Action |
|-----|--------|
| `e` | Open in Neovim |
| `s` | Open terminal here |
| `g` | Open Lazyjj (jj TUI) |
| `A` | Select all |

---

## Terminal line editing (nushell / reedline)

Nushell uses Emacs-mode keybindings by default.

### Cursor movement

| Key | Action |
|-----|--------|
| `Ctrl+A` | Start of line |
| `Ctrl+E` | End of line |
| `Ctrl+F` | Forward one character |
| `Ctrl+B` | Back one character |
| `Alt+F` | Forward one word |
| `Alt+B` | Back one word |

### Editing

| Key | Action |
|-----|--------|
| `Ctrl+K` | Delete to end of line |
| `Ctrl+U` | Delete to start of line |
| `Ctrl+W` | Delete word backward |
| `Alt+D` | Delete word forward |
| `Ctrl+D` | Delete character forward (or exit if empty) |
| `Ctrl+Y` | Yank (paste last deleted text) |
| `Ctrl+T` | Transpose characters |

### History

| Key | Action |
|-----|--------|
| `Ctrl+R` | Reverse search history |
| `Ctrl+P` / `Up` | Previous history entry |
| `Ctrl+N` / `Down` | Next history entry |

---

## Foot terminal

| Key | Action |
|-----|--------|
| `Ctrl+Shift+C` | Copy to clipboard |
| `Ctrl+Shift+V` | Paste from clipboard |
| `Ctrl++` / `Ctrl+=` | Increase font size |
| `Ctrl+-` | Decrease font size |
| `Ctrl+0` | Reset font size |
| `Shift+PgUp/PgDn` | Scroll back/forward |
| `Ctrl+Shift+R` | Search scrollback |
| `Ctrl+Shift+O` | Open URL hints |

---

## Unicode input

| Method | How |
|--------|-----|
| Foot / GTK apps | `Ctrl+Shift+U`, type hex codepoint, `Enter` |
| Script injection | `wtype -k 'U2714'` |

Common symbols: ✓ `2713` · ✔ `2714` · ✅ `2705` · ☑ `2611`

---

## Repo work: jj, check, deploy

See [AGENTS.md](AGENTS.md) (the loop, the traps, deploying) and
[docs/guides/jj-workflow.md](docs/guides/jj-workflow.md) (every jj command,
recovery with `jj undo` / `jj op restore`). `lazyjj` is `g` in Yazi.
