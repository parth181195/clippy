import dbus from 'dbus-next';

/**
 * Rewrite a D-Bus address so dbus-next connects with Node's `net` instead of
 * the optional `usocket` native addon. usocket allocates Buffers outside V8's
 * sandbox, which Electron ≥ 21 treats as fatal ("ArrayBuffer backing stores
 * must be allocated inside the sandbox address space") — the main process
 * aborts on first connect whenever usocket happens to be built for Electron's
 * ABI. We never pass file descriptors over D-Bus, which is all usocket adds.
 *
 *   unix:path=/run/user/1000/bus  → unix:socket=/run/user/1000/bus
 *   unix:abstract=/tmp/dbus-XYZ   → unix:socket=\0/tmp/dbus-XYZ  (Linux abstract socket)
 */
export function netOnlyAddress(address: string | undefined): string | undefined {
  if (!address) return address;
  return address
    .split(';')
    .map((part) => {
      const m = /^unix:(.*)$/.exec(part.trim());
      if (!m) return part;
      const kv = Object.fromEntries(m[1].split(',').map((p) => { const i = p.indexOf('='); return [p.slice(0, i), p.slice(i + 1)]; }));
      if (kv.path) return `unix:socket=${kv.path}`;
      if (kv.abstract) return `unix:socket=\0${kv.abstract}`;
      return part;
    })
    .join(';');
}

let shared: ReturnType<typeof dbus.sessionBus> | null = null;

/** The session bus, connected without usocket. One shared connection per process. */
export function sessionBus(): ReturnType<typeof dbus.sessionBus> {
  shared ??= dbus.sessionBus({ busAddress: netOnlyAddress(process.env.DBUS_SESSION_BUS_ADDRESS) ?? 'unix:socket=/run/user/' + process.getuid?.() + '/bus' });
  return shared;
}
