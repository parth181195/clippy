import dbus from 'dbus-next';
import { sessionBus } from './session-bus';
import { monitorRectFromReply, type Rect } from '../../panel-geometry';

/** Long enough for gnome-shell to answer; short enough not to delay the hotkey noticeably. */
const TIMEOUT_MS = 150;

/**
 * Geometry of the monitor under the pointer, from the Clippy GNOME extension
 * (`io.clippy.Shell.PointerMonitor`). Clippy runs under XWayland, where
 * `screen.getCursorScreenPoint()` goes stale while the pointer is over Wayland
 * windows; gnome-shell always knows. Rejects when the extension isn't running
 * (ServiceUnknown), is an older build without the method (UnknownMethod), or
 * doesn't answer within `timeoutMs`; the caller then falls back.
 */
export async function pointerMonitor(timeoutMs = TIMEOUT_MS): Promise<Rect> {
  let timer: NodeJS.Timeout | undefined;
  try {
    const call = sessionBus().call(new dbus.Message({
      destination: 'io.clippy.Shell',
      path: '/io/clippy/Shell',
      interface: 'io.clippy.Shell',
      member: 'PointerMonitor',
    }));
    const timeout = new Promise<never>((_, reject) => {
      timer = setTimeout(() => reject(new Error(`timeout ${timeoutMs}ms`)), timeoutMs);
    });
    const reply = await Promise.race([call, timeout]);
    const rect = monitorRectFromReply(reply?.signature, reply?.body);
    if (!rect) throw new Error(`bad reply ${reply?.signature}`);
    return rect;
  } finally {
    clearTimeout(timer);
  }
}
