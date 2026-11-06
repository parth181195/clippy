import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/sync/pairing_payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final v = jsonDecode(File('test/sync/fixtures/vectors.json').readAsStringSync()) as Map<String, Object?>;
  Uint8List b(String k) => base64.decode(v[k] as String);

  test("the QR's JSON and the short code equal Electron's", () {
    final p = PairingPayload(
        deviceId: 'clippy-desktop-0123456789abcdef',
        name: 'studio',
        host: '192.168.1.42',
        psk: b('psk'),
        pubkey: b('public_key'),
        ts: 1735000000000,
        qrId: '00112233445566778899aabbccddeeff');
    expect(p.encode(), v['pairing_json']);
    final code = shortCode(b('psk'));
    expect(code, v['short_code']);
    expect((code.replaceAll('-', '').length, code.split('-').length), (52, 13));
  });

  const route = 'Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\t\tMTU\tWindow\tIRTT\n'
      'docker0\t000011AC\t00000000\t0001\t0\t0\t0\t0000FFFF\t0\t0\t0\n'
      'wlp2s0\t00000000\t0101A8C0\t0003\t0\t0\t600\t00000000\t0\t0\t0\n'
      'enp3s0\t00000000\t0100A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0\n'
      'wlp2s0\t0001A8C0\t00000000\t0001\t0\t0\t600\t00FFFFFF\t0\t0\t0\n';

  test('the default route: destination 0, up, lowest metric', () {
    expect(defaultRouteInterface(route), 'enp3s0');
    expect(defaultRouteInterface(route.replaceAll('enp3s0\t00000000\t0100A8C0\t0003', 'enp3s0\t00000000\t0100A8C0\t0002')),
        'wlp2s0'); // enp3s0's route is down
    expect(defaultRouteInterface('Iface\tDestination\n'), isNull);
  });

  test('the LAN address skips Docker, libvirt and VPNs (Review Focus 3)', () {
    const ifs = [
      (iface: 'lo', address: '127.0.0.1'),
      (iface: 'docker0', address: '172.17.0.1'),
      (iface: 'virbr0', address: '192.168.122.1'),
      (iface: 'wlp2s0', address: '192.168.1.42'),
      (iface: 'tun0', address: '10.8.0.2'),
    ];
    expect(pickLanAddress(ifs, defaultIface: 'wlp2s0'), '192.168.1.42');
    expect(pickLanAddress(ifs), '192.168.1.42'); // no route: the first private, real one
    expect(pickLanAddress(ifs, defaultIface: 'tun0'), '192.168.1.42'); // a full-tunnel VPN
    expect(pickLanAddress(const [(iface: 'lo', address: '127.0.0.1')]), isNull);
    expect(pickLanAddress(const [(iface: 'eth0', address: '203.0.113.5')]), '203.0.113.5');
  });
}
