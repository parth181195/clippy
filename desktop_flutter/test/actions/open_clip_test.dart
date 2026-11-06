import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clippy_desktop/actions/open_clip.dart';
import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  final opened = <String>[];
  Future<String?> run(String cmd, List<String> args, Duration _) async {
    opened.add('$cmd ${args.join(' ')}');
    return null;
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-open-');
    db = ClippyDb.open('${tmp.path}/c.db');
    opened.clear();
  });
  tearDown(() {
    db.close();
    tmp.deleteSync(recursive: true);
  });

  ClipSummary add(ContentType type, List<int> bytes, String mime, String preview) {
    final id = db.insertClip(type: type, content: Uint8List.fromList(bytes), mime: mime, preview: preview, nowMs: 1).id;
    return db.summaryOf(id)!;
  }

  test('an image is written as <id>.png in a 700 directory and opened (Call 15)', () async {
    final c = add(ContentType.image, [137, 80, 78, 71], 'image/png', 'Image 2×2');
    expect(await openClip(db, c, runtimeDir: tmp.path, run: run), isTrue);
    final path = '${tmp.path}/clippy/open/${c.id}.png';
    expect(File(path).readAsBytesSync(), [137, 80, 78, 71]);
    expect(Directory('${tmp.path}/clippy/open').statSync().modeString(), 'rwx------');
    expect(opened, ['xdg-open $path']);
  });

  test("a file keeps its name's extension", () async {
    final c = add(ContentType.file, [1, 2, 3], 'application/pdf', 'boarding-pass.pdf');
    await openClip(db, c, runtimeDir: tmp.path, run: run);
    expect(opened.single, endsWith('/clippy/open/${c.id}.pdf'));
  });

  test('a link opens its URL', () async {
    final c = add(ContentType.link, utf8.encode('https://react.dev'), 'text/plain', 'https://react.dev');
    expect(await openClip(db, c, runtimeDir: tmp.path, run: run), isTrue);
    expect(opened, ['xdg-open https://react.dev']);
  });

  test('text does nothing', () async {
    final c = add(ContentType.text, utf8.encode('words'), 'text/plain', 'words');
    expect(await openClip(db, c, runtimeDir: tmp.path, run: run), isFalse);
    expect(opened, isEmpty);
  });

  test('emptyOpenDir clears what earlier runs left', () async {
    final c = add(ContentType.image, [1], 'image/png', 'Image');
    await openClip(db, c, runtimeDir: tmp.path, run: run);
    emptyOpenDir(tmp.path);
    expect(Directory('${tmp.path}/clippy/open').listSync(), isEmpty);
  });
}
