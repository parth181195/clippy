import 'package:clippy_desktop/actions/dash_guard.dart';
import 'package:flutter_test/flutter_test.dart';

/// Plan 8 Call 3: a clip starting with "-" would reach a command as an
/// option, so the first run asks, and a second within 10 s goes ahead.
void main() {
  var clock = DateTime(2026, 11, 7, 20);
  DashGuard guard() => DashGuard(now: () => clock);

  test('a clip not starting with - always runs', () {
    final g = guard();
    expect(g.allows(1, 1, 'notes - with a dash inside'), isTrue);
    expect(g.allows(1, 1, 'https://example.com/-x'), isTrue);
  });

  test('" -rf" asks once, then runs on the second try within 10 s', () {
    final g = guard();
    expect(g.allows(1, 7, ' -rf'), isFalse);
    clock = clock.add(const Duration(seconds: 9));
    expect(g.allows(1, 7, ' -rf'), isTrue);
    expect(g.allows(1, 7, ' -rf'), isFalse, reason: 'each go-ahead is used once');
  });

  test('after 10 s it asks again', () {
    final g = guard();
    expect(g.allows(1, 7, '--help'), isFalse);
    clock = clock.add(const Duration(seconds: 11));
    expect(g.allows(1, 7, '--help'), isFalse);
    expect(g.allows(1, 7, '--help'), isTrue);
  });

  test('another clip or another action asks for itself; "again" means the one just asked about', () {
    final g = guard();
    expect(g.allows(1, 7, '-x'), isFalse);
    expect(g.allows(2, 7, '-x'), isFalse);
    expect(g.allows(1, 8, '-x'), isFalse);
    expect(g.allows(1, 7, '-x'), isFalse, reason: 'the toast showing is about action 8');
    expect(g.allows(1, 7, '-x'), isTrue);
  });

  test('the question names the action', () {
    expect(dashQuestion('Shout it'), '“Shout it” would take this clip as an option. Run it again to go ahead.');
  });
}
