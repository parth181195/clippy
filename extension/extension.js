// Clippy GNOME shell extension — v1.
// Adds a top-bar indicator that toggles the Clippy electron panel via D-Bus.

import GObject from 'gi://GObject';
import GLib from 'gi://GLib';
import St from 'gi://St';
import Gio from 'gi://Gio';
import Clutter from 'gi://Clutter';
import Meta from 'gi://Meta';

import Shell from 'gi://Shell';

import { Extension } from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';

import { listsMethod } from './introspect.js';

const CLIPPY_DBUS_NAME = 'io.clippy.App';
const CLIPPY_DBUS_PATH = '/io/clippy/App';
const CLIPPY_DBUS_IFACE = 'io.clippy.App';

// The extension exposes its OWN D-Bus service so the desktop can synthesize
// input from within gnome-shell — the Shell process has direct Wayland input
// access, so no RemoteDesktop portal prompt fires (which the ydotool /
// wtype fallbacks would otherwise trigger on every paste).
const SHELL_DBUS_NAME = 'io.clippy.Shell';
const SHELL_DBUS_PATH = '/io/clippy/Shell';
const SHELL_INTROSPECTION_XML = `
<node>
  <interface name="io.clippy.Shell">
    <method name="PasteChord">
      <arg type="b" direction="in" name="shifted"/>
    </method>
    <method name="PointerMonitor">
      <arg type="i" direction="out" name="x"/>
      <arg type="i" direction="out" name="y"/>
      <arg type="i" direction="out" name="width"/>
      <arg type="i" direction="out" name="height"/>
    </method>
  </interface>
</node>`;

const ClippyIndicator = GObject.registerClass(
class ClippyIndicator extends PanelMenu.Button {
  _init(extension) {
    super._init(0.0, 'Clippy');
    this._extension = extension;

    const icon = new St.Icon({
      gicon: Gio.icon_new_for_string(`${extension.path}/icons/clippy-symbolic.png`),
      style_class: 'system-status-icon',
    });
    this.add_child(icon);

    // Popup actions
    const togglePanel = new PopupMenu.PopupMenuItem('Toggle Clippy panel');
    togglePanel.connect('activate', () => this._dbusCall('TogglePanel'));
    this.menu.addMenuItem(togglePanel);

    const pasteLast = new PopupMenu.PopupMenuItem('Paste last clip');
    pasteLast.connect('activate', () => this._dbusCall('PasteLast'));
    this.menu.addMenuItem(pasteLast);

    const incognito = new PopupMenu.PopupMenuItem('Toggle incognito');
    incognito.connect('activate', () => this._dbusCall('ToggleIncognito'));
    this.menu.addMenuItem(incognito);

    // Clippy 0.5's screenshot. Hidden until the running app lists it, so an
    // older Clippy never shows an item that would do nothing.
    const shot = new PopupMenu.PopupMenuItem('Take screenshot…');
    shot.connect('activate', () => this._dbusCall('TakeScreenshot'));
    shot.visible = false;
    this._shotItem = shot;
    this.menu.addMenuItem(shot);
    this.menu.connect('open-state-changed', (_menu, open) => {
      if (open) this._checkScreenshot();
    });

    this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());

    const status = new PopupMenu.PopupMenuItem('Status: unknown', { reactive: false });
    this._statusItem = status;
    this.menu.addMenuItem(status);

    // Linux has no tray icon to quit from, so quitting lives here.
    this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
    const quit = new PopupMenu.PopupMenuItem('Quit Clippy');
    quit.connect('activate', () => this._dbusCall('Quit'));
    this._quitItem = quit;
    this.menu.addMenuItem(quit);

    // Click on the indicator itself (not the popup) → toggle panel directly.
    this.connect('button-press-event', (_actor, event) => {
      if (event.get_button() === Clutter.BUTTON_PRIMARY) {
        this._dbusCall('TogglePanel');
        return Clutter.EVENT_STOP;
      }
      return Clutter.EVENT_PROPAGATE;
    });

    // Periodically refresh status from D-Bus (best effort).
    this._statusTimer = setInterval(() => this._refreshStatus(), 5000);
    this._refreshStatus();
  }

  _dbusCall(method) {
    try {
      const bus = Gio.DBus.session;
      bus.call(
        CLIPPY_DBUS_NAME,
        CLIPPY_DBUS_PATH,
        CLIPPY_DBUS_IFACE,
        method,
        null,
        null,
        Gio.DBusCallFlags.NONE,
        -1,
        null,
        (b, res) => {
          try { b.call_finish(res); } catch (e) {
            log(`[clippy-ext] ${method} failed: ${e.message}`);
            // Not on the bus (crashed / never started): clicking the
            // indicator starts it; a fresh instance opens with the panel up.
            if (method === 'TogglePanel' && Gio.DBusError.get_remote_error(e) === 'org.freedesktop.DBus.Error.ServiceUnknown')
              Shell.AppSystem.get_default().lookup_app('clippy.desktop')?.activate();
          }
        }
      );
    } catch (e) {
      log(`[clippy-ext] D-Bus error: ${e.message}`);
    }
  }

  _checkScreenshot() {
    Gio.DBus.session.call(
      CLIPPY_DBUS_NAME, CLIPPY_DBUS_PATH, 'org.freedesktop.DBus.Introspectable', 'Introspect',
      null, new GLib.VariantType('(s)'), Gio.DBusCallFlags.NO_AUTO_START, 1000, null,
      (b, res) => {
        if (!this._shotItem) return;
        try {
          const [xml] = b.call_finish(res).deep_unpack();
          this._shotItem.visible = listsMethod(xml, CLIPPY_DBUS_IFACE, 'TakeScreenshot');
        } catch (_) {
          this._shotItem.visible = false;
        }
      }
    );
  }

  _refreshStatus() {
    const bus = Gio.DBus.session;
    bus.call(
      'org.freedesktop.DBus',
      '/org/freedesktop/DBus',
      'org.freedesktop.DBus',
      'NameHasOwner',
      new GLib.Variant('(s)', [CLIPPY_DBUS_NAME]),
      new GLib.VariantType('(b)'),
      Gio.DBusCallFlags.NONE,
      1000,
      null,
      (b, res) => {
        try {
          const [hasOwner] = b.call_finish(res).deep_unpack();
          this._statusItem.label.text = hasOwner ? 'Status: connected' : 'Status: Clippy not running';
          this._quitItem.setSensitive(hasOwner);
          if (hasOwner) this._checkScreenshot();
          else if (this._shotItem) this._shotItem.visible = false;
        } catch (e) {
          this._statusItem.label.text = 'Status: unavailable';
        }
      }
    );
  }

  destroy() {
    if (this._statusTimer) {
      clearInterval(this._statusTimer);
      this._statusTimer = null;
    }
    this._shotItem = null;
    super.destroy();
  }
});

// Pushes the currently-focused app id to Clippy via D-Bus on every focus change.
// This is the Wayland-friendly source-app capture path (xdotool can't see
// Wayland windows). Best-effort: dropped silently if Clippy isn't running.
class FocusedAppPusher {
  constructor() {
    const tracker = Shell.WindowTracker.get_default();
    this._tracker = tracker;
    this._lastAppId = '';
    this._focusHandler = tracker.connect('notify::focus-app', () => this._onFocusChanged());
    this._onFocusChanged();
  }

  _onFocusChanged() {
    const app = this._tracker.focus_app;
    const id = app ? (app.get_id() || '').replace(/\.desktop$/, '') : '';
    if (id === this._lastAppId) return;
    this._lastAppId = id;
    Gio.DBus.session.call(
      CLIPPY_DBUS_NAME, CLIPPY_DBUS_PATH, CLIPPY_DBUS_IFACE,
      'SetFocusedApp',
      new GLib.Variant('(s)', [id]),
      null, Gio.DBusCallFlags.NONE, 1000, null,
      (b, res) => { try { b.call_finish(res); } catch (_) {} }
    );
  }

  destroy() {
    if (this._focusHandler && this._tracker) {
      this._tracker.disconnect(this._focusHandler);
      this._focusHandler = null;
    }
  }
}

// Tells Clippy when the clipboard owner changes, so it only fetches image data
// on a real change — Chromium's X11 clipboard leaks memory on every image read,
// which rules out reading images on each poll tick. Best-effort like above.
class ClipboardWatcher {
  constructor() {
    this._selection = global.display.get_selection();
    this._handler = this._selection.connect('owner-changed', (_sel, type) => {
      if (type !== Meta.SelectionType.SELECTION_CLIPBOARD) return;
      Gio.DBus.session.call(
        CLIPPY_DBUS_NAME, CLIPPY_DBUS_PATH, CLIPPY_DBUS_IFACE,
        'ClipboardChanged',
        null, null, Gio.DBusCallFlags.NONE, 1000, null,
        (b, res) => { try { b.call_finish(res); } catch (_) {} }
      );
    });
  }

  destroy() {
    if (this._handler && this._selection) {
      this._selection.disconnect(this._handler);
      this._handler = null;
    }
  }
}

// Tells Clippy while the screen is being cast, remote-controlled or recorded
// (the same Mutter controller that drives GNOME's own sharing indicator), so
// 2FA codes can be masked automatically. Best-effort like the pushers above.
class ScreenShareWatcher {
  constructor() {
    this._handles = new Set();
    this._controller = global.backend.get_remote_access_controller?.() ?? null;
    this._newId = this._controller?.connect('new-handle', (_c, handle) => {
      this._handles.add(handle);
      handle.connect('stopped', () => { this._handles.delete(handle); this._push(); });
      this._push();
    }) ?? 0;
    this._push();
  }

  _push() {
    Gio.DBus.session.call(
      CLIPPY_DBUS_NAME, CLIPPY_DBUS_PATH, CLIPPY_DBUS_IFACE,
      'SetScreenSharing',
      new GLib.Variant('(b)', [this._handles.size > 0]),
      null, Gio.DBusCallFlags.NONE, 1000, null,
      (b, res) => { try { b.call_finish(res); } catch (_) {} }
    );
  }

  destroy() {
    if (this._newId && this._controller) this._controller.disconnect(this._newId);
    this._newId = 0;
    this._handles.clear();
  }
}

// D-Bus service the desktop calls to synthesize Ctrl+V (or Ctrl+Shift+V) from
// inside gnome-shell. Uses Clutter's virtual input device — Wayland-native,
// no portal prompt. The desktop writes the target text to the system
// clipboard first, then invokes PasteChord to deliver the paste keystroke.
class ClippyShellService {
  constructor() {
    this._exported = null;
    this._nameId = 0;
    try {
      this._exported = Gio.DBusExportedObject.wrapJSObject(SHELL_INTROSPECTION_XML, this);
      this._exported.export(Gio.DBus.session, SHELL_DBUS_PATH);
      this._nameId = Gio.bus_own_name(
        Gio.BusType.SESSION,
        SHELL_DBUS_NAME,
        Gio.BusNameOwnerFlags.NONE,
        null,
        null,
        null,
      );
      log('[clippy-ext] shell-svc exported at io.clippy.Shell');
    } catch (e) {
      log(`[clippy-ext] shell-svc setup failed: ${e.message}`);
    }
  }

  PasteChord(shifted) {
    try {
      const backend = Clutter.get_default_backend();
      const seat = backend.get_default_seat();
      const kbd = seat.create_virtual_device(Clutter.InputDeviceType.KEYBOARD_DEVICE);
      const t = () => Clutter.CURRENT_TIME;
      kbd.notify_keyval(t(), Clutter.KEY_Control_L, Clutter.KeyState.PRESSED);
      if (shifted) kbd.notify_keyval(t(), Clutter.KEY_Shift_L, Clutter.KeyState.PRESSED);
      kbd.notify_keyval(t(), Clutter.KEY_v, Clutter.KeyState.PRESSED);
      kbd.notify_keyval(t(), Clutter.KEY_v, Clutter.KeyState.RELEASED);
      if (shifted) kbd.notify_keyval(t(), Clutter.KEY_Shift_L, Clutter.KeyState.RELEASED);
      kbd.notify_keyval(t(), Clutter.KEY_Control_L, Clutter.KeyState.RELEASED);
    } catch (e) {
      log(`[clippy-ext] PasteChord failed: ${e.message}`);
    }
  }

  // Geometry of the monitor under the pointer, so Clippy opens its panel there.
  // Clippy runs under XWayland, whose cursor position goes stale while the
  // pointer is over Wayland windows; the Shell always knows where it is.
  // Throwing returns a D-Bus error, and Clippy falls back to its own guess.
  PointerMonitor() {
    const index = global.display.get_current_monitor();
    if (index < 0) throw new Error('no monitor under the pointer');
    const r = global.display.get_monitor_geometry(index);
    return [r.x, r.y, r.width, r.height];
  }

  destroy() {
    if (this._nameId) {
      Gio.bus_unown_name(this._nameId);
      this._nameId = 0;
    }
    if (this._exported) {
      try { this._exported.unexport(); } catch (_) {}
      this._exported = null;
    }
  }
}

export default class ClippyExtension extends Extension {
  enable() {
    this._indicator = new ClippyIndicator(this);
    Main.panel.addToStatusArea(this.uuid, this._indicator);
    this._focusPusher = new FocusedAppPusher();
    this._clipboardWatcher = new ClipboardWatcher();
    this._shareWatcher = new ScreenShareWatcher();
    this._shellSvc = new ClippyShellService();
  }

  disable() {
    this._shellSvc?.destroy();
    this._shellSvc = null;
    this._clipboardWatcher?.destroy();
    this._clipboardWatcher = null;
    this._shareWatcher?.destroy();
    this._shareWatcher = null;
    this._focusPusher?.destroy();
    this._focusPusher = null;
    this._indicator?.destroy();
    this._indicator = null;
  }
}
