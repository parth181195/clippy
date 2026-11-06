import 'dart:convert';
import 'dart:typed_data';

/// The QR's JSON (P11-02), in v0.4.2's key order.
class PairingPayload {
  const PairingPayload(
      {required this.deviceId,
      required this.name,
      required this.host,
      required this.psk,
      required this.pubkey,
      required this.ts,
      required this.qrId,
      this.port = 43117});
  final String deviceId, name, host, qrId;
  final int port, ts;
  final Uint8List psk, pubkey;

  String encode() => jsonEncode({
        'v': 1,
        'device_id': deviceId,
        'name': name,
        'host': host,
        'port': port,
        'psk': base64.encode(psk),
        'pubkey': base64.encode(pubkey),
        'ts': ts,
        'qr_id': qrId,
      });
}

/// The PSK in lower-case base32, no padding, in groups of 4 (P11-04), as
/// v0.4.2's payloadToShortCode.
String shortCode(Uint8List psk) {
  const alpha = 'abcdefghijklmnopqrstuvwxyz234567';
  final out = StringBuffer();
  var bits = 0, value = 0;
  for (final b in psk) {
    value = ((value << 8) | b) & 0xffff;
    bits += 8;
    while (bits >= 5) {
      out.write(alpha[(value >> (bits - 5)) & 0x1f]);
      bits -= 5;
    }
  }
  if (bits > 0) out.write(alpha[(value << (5 - bits)) & 0x1f]);
  final s = out.toString();
  return [for (var i = 0; i < s.length; i += 4) s.substring(i, i + 4 > s.length ? s.length : i + 4)].join('-');
}

/// Interfaces that aren't the LAN a phone is on: containers, VMs, VPNs.
final _virtual = RegExp(r'^(docker|br-|veth|virbr|vnet|tun|tap|wg|tailscale|zt|lxc|lxd|podman|cni|flannel)');

bool _isVirtual(String iface) => _virtual.hasMatch(iface);

/// The default route's interface from /proc/net/route: destination
/// 00000000, up, lowest metric.
String? defaultRouteInterface(String procNetRoute) {
  String? best;
  int? bestMetric;
  for (final line in procNetRoute.split('\n').skip(1)) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length < 7 || f[1] != '00000000') continue;
    final flags = int.tryParse(f[3], radix: 16) ?? 0, metric = int.tryParse(f[6]) ?? 0;
    if (flags & 1 == 0) continue;
    if (bestMetric == null || metric < bestMetric) {
      best = f[0];
      bestMetric = metric;
    }
  }
  return best;
}

bool _private(String ip) =>
    ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2[0-9]|3[01])\.').hasMatch(ip);

/// The address a phone on the same Wi-Fi reaches (P11-02 ~): the default
/// route's interface, unless it's virtual (a VPN); else the first private
/// address on a real interface; else any real one. Null with only loopback.
String? pickLanAddress(List<({String iface, String address})> ipv4, {String? defaultIface}) {
  final real = [for (final a in ipv4) if (!a.address.startsWith('127.') && !_isVirtual(a.iface)) a];
  if (defaultIface != null && !_isVirtual(defaultIface)) {
    for (final a in real) {
      if (a.iface == defaultIface) return a.address;
    }
  }
  for (final a in real) {
    if (_private(a.address)) return a.address;
  }
  return real.isEmpty ? null : real.first.address;
}
