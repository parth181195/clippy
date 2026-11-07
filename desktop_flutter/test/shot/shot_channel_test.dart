import 'dart:typed_data';

import 'package:clippy_desktop/shot/shot_channel.dart';
import 'package:clippy_desktop/shot/stroke.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('clippy/shot');
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final args = call.arguments as Map;
      if ((args['png'] as Uint8List).isEmpty) throw PlatformException(code: 'too-large');
      return call.method == 'preview'
          ? {'png': Uint8List.fromList([1]), 'width': 2560, 'height': 1440}
          : {'png': Uint8List.fromList([2]), 'thumb': Uint8List.fromList([3]), 'width': 2560, 'height': 1440, 'sha256': 'ab'};
    });
  });

  test('render sends each stroke as {tool, argb, width, points: Float32List} in image pixels', () async {
    final r = await ShotChannel().render(Uint8List.fromList([9]), [
      ShotStroke(tool: ShotTool.highlighter, colour: shotColours[1], width: 47.9, points: Float32List.fromList([1, 2, 3, 4])),
    ]);
    final s = ((calls.single.arguments as Map)['strokes'] as List).single as Map;
    expect((s['tool'], s['argb'], s['width']), (1, 0xFFFFD60A, 47.9));
    expect(s['points'], isA<Float32List>());
    expect((r.width, r.height, r.sha256), (2560, 1440, 'ab'));
    expect(r.thumb, [3]);
  });

  test('a preview decodes; too large says so', () async {
    final p = await ShotChannel().preview(Uint8List.fromList([9]), maxWidth: 1176, maxHeight: 662);
    expect((p.width, p.height, (calls.single.arguments as Map)['maxWidth']), (2560, 1440, 1176));
    await expectLater(ShotChannel().render(Uint8List(0), const []),
        throwsA(isA<ShotError>().having((e) => e.message, 'message', 'This screenshot is too large to edit')));
  });
}
