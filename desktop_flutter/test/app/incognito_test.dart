import 'package:clippy_desktop/app/incognito.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // testWidgets runs on a fake clock, so the auto-off timer can be advanced.
  testWidgets('off at start; on, then off by itself after the duration (P06-03, P06-04)', (t) async {
    var start = DateTime(2026, 11, 7, 10);
    var elapsed = Duration.zero;
    final i = Incognito(autoOff: () => const Duration(minutes: 5), now: () => start.add(elapsed));
    expect((i.on, i.remaining), (false, null));
    var heard = 0;
    i.addListener(() => heard++);
    i.toggle();
    expect(i.on, true);
    elapsed = const Duration(seconds: 48);
    expect(i.remaining, const Duration(minutes: 4, seconds: 12));
    await t.pump(const Duration(minutes: 5));
    expect((i.on, i.remaining, heard), (false, null, 2));
  });

  testWidgets('the duration is read each time it turns on (live, plan 3 Call 1)', (t) async {
    var minutes = 5;
    final i = Incognito(autoOff: () => Duration(minutes: minutes));
    i.toggle();
    i.toggle();
    minutes = 1;
    i.toggle();
    await t.pump(const Duration(minutes: 1, seconds: 1));
    expect(i.on, false);
  });

  testWidgets('resume turns it off and cancels the timer', (t) async {
    final i = Incognito(autoOff: () => const Duration(minutes: 5));
    i.toggle();
    await t.pump(const Duration(minutes: 3));
    i.resume();
    expect(i.on, false);
    i.toggle(); // a second session, due off at 8 min
    await t.pump(const Duration(minutes: 2, seconds: 30));
    expect(i.on, true); // the first timer (5 min) didn't end the second session
    i.resume();
  });

  test('m:ss', () {
    expect(countdown(const Duration(minutes: 4, seconds: 12)), '4:12');
    expect(countdown(const Duration(seconds: 5)), '0:05');
    expect(countdown(const Duration(minutes: 60)), '60:00');
  });
}
