import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/settings.dart';
import 'package:clippy_desktop/shell/copy_feedback.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Settings settings;
  late List<String> spawned;
  late List<(String, String)> notes;
  late Set<String> missing;

  CopyFeedback feedback() => CopyFeedback(
        settings: () => settings,
        soundFile: '/opt/clippy/copy.ogg',
        spawn: (exe, args) async {
          spawned.add([exe, ...args].join(' '));
          return !missing.contains(exe);
        },
        notify: (title, body) async => notes.add((title, body)),
      );

  setUp(() {
    settings = const Settings();
    spawned = [];
    notes = [];
    missing = {};
  });

  test('the sound is the theme "message" event, by default (P10-01, P10-02)', () async {
    await feedback().captured(ContentType.text, 'hello');
    expect(spawned, ['canberra-gtk-play -i message']);
  });

  test('then paplay, then aplay, on the bundled sound', () async {
    missing = {'canberra-gtk-play', 'paplay'};
    await feedback().captured(ContentType.text, 'hello');
    expect(spawned, ['canberra-gtk-play -i message', 'paplay /opt/clippy/copy.ogg', 'aplay /opt/clippy/copy.ogg']);
  });

  test('sound off plays nothing; notifications are off by default', () async {
    settings = const Settings(soundOnCopy: false);
    await feedback().captured(ContentType.text, 'hello');
    expect(spawned, isEmpty);
    expect(notes, isEmpty);
  });

  test('notifications: a title per type, the first 140 characters, applied live (P10-03, P10-04)', () async {
    final f = feedback();
    settings = const Settings(soundOnCopy: false, notificationsOnCopy: true);
    await f.captured(ContentType.link, 'https://a.dev');
    await f.captured(ContentType.file, 'x' * 300);
    settings = const Settings(soundOnCopy: false, notificationsOnCopy: false);
    await f.captured(ContentType.text, 'later');
    expect(notes.map((n) => n.$1), ['Link captured', 'File path captured']);
    expect(notes.last.$2.length, 140);
  });

  test('every type has its title', () {
    expect([for (final t in ContentType.values) captureTitle(t)], [
      for (final t in ContentType.values)
        switch (t) {
          ContentType.text => 'Text captured',
          ContentType.link => 'Link captured',
          ContentType.code => 'Code captured',
          ContentType.color => 'Colour captured',
          ContentType.emoji => 'Emoji captured',
          ContentType.image => 'Image captured',
          ContentType.file => 'File path captured',
        }
    ]);
  });

  test('a pick plays the sound and never notifies', () async {
    settings = const Settings(notificationsOnCopy: true);
    await feedback().picked();
    expect((spawned.length, notes.length), (1, 0));
  });

  test("a secret's notification says Hidden, not the secret (final review, M3)", () async {
    settings = const Settings(soundOnCopy: false, notificationsOnCopy: true);
    await feedback().captured(ContentType.text, 'ghp_1a2B3c4D5e6F7g8H9i0JkLmNoPqRsTuVwXyZ');
    expect(notes.single, ('Text captured', 'Hidden'));
  });
}
