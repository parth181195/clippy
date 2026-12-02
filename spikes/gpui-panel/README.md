# Spike: Clippy's bottom panel in GPUI

Question: can GPUI do the panel that brought down the Tauri version on 2026-05-27 (borderless,
transparent, always on top, no taskbar entry, anchored to the bottom, focus back to the previous
app), on Windows and on GNOME Wayland?

Stack: `gpui-kit` 0.12.0, which pins Zed's `gpui-pre` 0.3.15 (snapshot of zed@a36d485) and its
platform crates. `global-hotkey` 0.10 and `tray-icon` 0.27 on Windows. Rust 1.100.

## Run

```
cargo run --release
```

- Windows: Ctrl+Alt+V or a left click on the violet tray icon toggles the panel. ←/→ select,
  Enter or a double-click pastes into the app you came from, Esc hides. Tray menu → Quit.
- `CLIPPY_SPIKE_BG=transparent|blurred|mica|mica-alt|opaque` picks the window background.
- Linux: the panel opens at start; there is no hotkey or tray there yet (see below).

## Results

Windows 11 (build 26200), three monitors (2560×1440 primary, two 1920×1080), release build.

| Check | Windows | GNOME Wayland (VM) |
|---|---|---|
| Borderless, no title bar | ✅ `WindowKind::PopUp` → `WS_EX_TOOLWINDOW \| WS_EX_TOPMOST`, no frame | ✅ no server-side decorations offered by GNOME; GPUI draws none (⏳ confirm by eye) |
| No taskbar entry | ✅ (`WS_EX_TOOLWINDOW`) | ❌ not possible for a normal Wayland window → GNOME extension |
| Always on top | ✅ (`WS_EX_TOPMOST`) | ❌ not possible → GNOME extension |
| Transparent | ✅ Transparent, Blurred (acrylic) and Mica all work; see the note on gpui-kit's Root | ⏳ needs a look; no `ext_background_effect` (blur) on GNOME |
| Rounded corners | ✅ drawn by GPUI inside the transparent window | ⏳ needs a look |
| Full width at the bottom, on the monitor with the mouse | ✅ Win32 `SetWindowPos` on the HWND, work area above the taskbar | ❌ no positioning on Wayland, no layer-shell on GNOME → GNOME extension |
| **No hang under Mutter** (what killed Tauri) | — | ✅ ran 20 s and 90 s, configured by Mutter, frames committed, process idle and sleeping |
| Global hotkey | ✅ Ctrl+Alt+V, 55 ms from key to visible | — (Wayland: GNOME custom keybinding / extension, as today) |
| Tray icon toggle | ⏳ built, needs a manual click test | — (`tray-icon` needs a GTK loop; use StatusNotifier over D-Bus instead) |
| Esc hides, focus returns to the previous app | ✅ | — not wired up on Linux in the spike |
| Enter pastes into the previous app | ✅ tested into a text box: exact text arrived | — (extension / portal, as today) |
| Clicking another app hides it | ✅ | — |
| 240 cards, keyboard scrolling | ✅ 120 steps in ~1 s, stays responsive | ⏳ needs a look |
| Rapid toggling (30× at 120 ms) | ✅ no crash, no hang | — |
| Geist / Geist Mono from WOFF2 | ✅ loaded with `add_fonts` | ⏳ needs a look |
| Renderer | DirectX | Vulkan via lavapipe (software; VMware has no Vulkan). Real hardware would use the GPU |
| Start to ready | 0.96 s | — |
| Memory | ~78 MB hidden, ~87 MB shown | ~168 MB (software renderer) |
| Binary | 19.8 MB (release, not stripped) | 55 MB (release, not stripped) |

Linux build note: the VM lacks `libxkbcommon-x11-dev`. The spike was linked against a private
symlink (`-L` to a folder with `libxkbcommon-x11.so → libxkbcommon-x11.so.0`); installing the
`-dev` package is the proper fix.

## Findings

- **GPUI has no per-window show/hide/move.** On Windows the panel is shown, placed and hidden
  through its HWND (`raw-window-handle`). Don't call `Window::activate_window()` after placing it:
  GPUI's `activate()` re-applies its stored placement asynchronously and moves the window back.
- **`gpui_kit::open_window` mounts gpui-kit's Root**, whose component plugin paints the theme
  background over the whole window, so a transparent window looks white at the edges. The spike
  opens a plain GPUI window. With gpui-component in the real app, theme the Root background
  transparent.
- **`WindowOptions::focus` is ignored on Windows** (dead code there); focus is handled with Win32.
- **Hotkey and tray work alongside GPUI's message loop** on Windows: both crates' hidden windows
  get their messages from the loop GPUI already pumps; the app drains their channels on a 25 ms
  timer.
- **On Wayland, `WindowKind::PopUp` is a plain `xdg_toplevel`.** GNOME doesn't allow positioning,
  always-on-top or skipping the taskbar for normal windows, and doesn't support layer-shell
  (GPUI's `WindowKind::LayerShell` needs `zwlr_layer_shell_v1`). Placement there stays with the
  GNOME extension, as in the Electron version.
