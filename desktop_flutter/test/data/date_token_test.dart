import 'package:clippy_desktop/data/clip.dart';
import 'package:flutter_test/flutter_test.dart';

/// Plan 8 Call 4: the date token's ranges, from local midnight.
void main() {
  final now = DateTime(2026, 11, 7, 0, 20); // just past midnight

  test('Today starts at local midnight and has no end', () {
    final (from, to) = DateToken.today.range(now);
    expect((from, to), (DateTime(2026, 11, 7), null));
  });

  test('Yesterday is the whole previous day, across midnight', () {
    final (from, to) = DateToken.yesterday.range(now);
    expect((from, to), (DateTime(2026, 11, 6), DateTime(2026, 11, 7)));
  });

  test('Last 7 days and Last 30 days count today as one of them', () {
    expect(DateToken.week.range(now), (DateTime(2026, 11, 1), null));
    expect(DateToken.month.range(now), (DateTime(2026, 10, 9), null));
  });

  test('labels read as the menu and the chip show them', () {
    expect([for (final d in DateToken.values) d.label], ['Today', 'Yesterday', 'Last 7 days', 'Last 30 days']);
  });

  test('the query carries the range in ms', () {
    final q = ClipQuery(date: DateToken.yesterday, now: now);
    expect(q.sinceMs, DateTime(2026, 11, 6).millisecondsSinceEpoch);
    expect(q.untilMs, DateTime(2026, 11, 7).millisecondsSinceEpoch);
    expect(const ClipQuery().sinceMs, isNull);
  });
}
