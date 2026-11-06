import 'package:clippy_desktop/capture/secret.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('masked: tokens and keys (plan 3 Call 4)', () {
    for (final s in [
      'ghp_1a2B3c4D5e6F7g8H9i0JkLmNoPqRsTuVwXyZ',
      'github_pat_11ABCDEFG0123456789_abcdefghijklmnopqrstuvwxyz',
      'glpat-xYz12_AbC34-dEf56gHi78',
      'sk-proj-AbCdEf1234567890GhIjKlMnOpQr',
      'sk_live_51HxYzAbCdEfGhIjKlMn',
      'xoxb-1234567890-0987654321-AbCdEfGhIjKl',
      'AKIAIOSFODNN7EXAMPLE',
      'AIzaSyA1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q',
      'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U',
      '-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAA\n-----END OPENSSH PRIVATE KEY-----',
      'x9#Kq2!mP7vL@4nB',
      '  Zr8qLk2mN5pW7xV3cT9yB4  ',
      '-----BEGIN PGP PRIVATE KEY BLOCK-----\nlQOYBF\n-----END PGP PRIVATE KEY BLOCK-----',
      'ya29.${'a0AfH6SMBx' * 16}',
      'pypi-${'AgEIcHlwaS5vcmc' * 10}',
      'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY', // an AWS secret key
    ]) {
      expect(looksSecret(s), true, reason: s);
    }
  });

  test('not masked: everyday things (Review Focus 4)', () {
    for (final s in [
      '550e8400-e29b-41d4-a716-446655440000', // a UUID
      'c5f9d0c2895b6eb070c805ff7773407d6fece93b', // a git SHA
      'https://github.com/parth181195/clippy?tab=readme-ov-file#install',
      '/home/parth/Pictures/Screenshots/Screenshot_20261106.png',
      '~/WebstormProjects/ext/clippy/desktop_flutter',
      'parthrock181195@gmail.com',
      'v1.2.30-beta.4+build.567',
      'MyClass.someMethodName2',
      'Meet at the north entrance, 7:15',
      'Supercalifragilistic',
      'flutter_test/flutter_test.dart',
      'short1A!',
      'origin/feat-v0.4-design',
      'lib/Panel2/Model3.dart',
      'IMG_20261106_123456.jpg',
      'Screenshot_20261106_143522.png',
      'ghcr.io/user/app:v1.2.3',
      '@types/node@20.11.5',
      'ip-172-31-45-120.ec2.internal',
      'fe80::1ff:fe23:4567:890a',
      '',
    ]) {
      expect(looksSecret(s), false, reason: s);
    }
  });
}
