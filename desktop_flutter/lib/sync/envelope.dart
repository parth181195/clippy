import 'dart:convert';
import 'dart:math';

/// The wire's constants (plan 5's table).
const syncPort = 43117,
    inlineLimit = 4096,
    chunkSize = 32768,
    maxFileSize = 10485760,
    helloSkewMs = 300000,
    pairingTtlMs = 60000;

/// `{type, id, ts, plugin, payload, from?}` (P11-23), in v0.4.2's key order.
/// The desktop never sends `from`; phones stamp it on everything.
class Envelope {
  Envelope(this.plugin, this.type, this.payload, {String? id, int? ts, this.from})
      : id = id ?? uuid4(),
        ts = ts ?? DateTime.now().millisecondsSinceEpoch;

  final String type, id, plugin;
  final int ts;
  final Map<String, Object?> payload;
  final ({String deviceId, String name})? from;

  String encode() => jsonEncode({
        'type': type,
        'id': id,
        'ts': ts,
        'plugin': plugin,
        'payload': payload,
        if (from case final f?) 'from': {'device_id': f.deviceId, 'name': f.name},
      });

  /// Null when it isn't an envelope. `ts` may be any JSON number.
  static Envelope? decode(String json) {
    try {
      final m = jsonDecode(json);
      if (m is! Map<String, Object?>) return null;
      final (type, id, plugin, ts, payload) = (m['type'], m['id'], m['plugin'], m['ts'], m['payload']);
      if (type is! String || id is! String || plugin is! String || ts is! num || !ts.isFinite) return null;
      if (payload is! Map<String, Object?>) return null;
      final from = m['from'];
      return Envelope(plugin, type, payload,
          id: id,
          ts: ts.toInt(),
          from: from is Map && from['device_id'] is String
              ? (deviceId: from['device_id'] as String, name: from['name'] is String ? from['name'] as String : '')
              : null);
    } on FormatException {
      return null;
    }
  }
}

final _rnd = Random.secure();

/// A version 4 UUID, as v0.4.2's protocol.ts.
String uuid4() {
  final b = List<int>.generate(16, (_) => _rnd.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}
