import 'dart:io';

import 'package:path/path.dart' as p;

import '../app/mem.dart' show logLine;
import '../panel/panel_model.dart';
import '../paste/paste_service.dart';
import 'codes_controller.dart';
import 'codes_service.dart';
import 'ente.dart';

/// `--codes-probe <dir>` (test only; tool/it/codes.sh): the release build's
/// own import and paste paths against the session's Secret Service. [dir]
/// holds ente-plain.txt, ente-encrypted.json and its password.txt. Logs
/// counts, never a secret or a code.
Future<void> runCodesProbe(String dir, {required CodesService codes, required CodesController view}) async {
  String read(String name) => File(p.join(dir, name)).readAsStringSync();
  logLine('[probe] keyring ${codes.storage.available ? codes.storage.backend : 'none'}');
  if (!codes.storage.available) return;
  final plain = parseEntePlain(read('ente-plain.txt'));
  logLine('[probe] imported ${codes.importAll(plain.items)} of ${plain.items.length}');
  try {
    final text = await decryptInIsolate(read('ente-encrypted.json'), read('password.txt').trim());
    logLine('[probe] decrypted ${parseEntePlain(text).items.length}');
  } on Object catch (e) {
    logLine('[probe] decrypt failed: ${e.runtimeType}');
  }
  // Enter on the first code, as in the Codes tab.
  view.model.setTab(PanelTab.codes);
  view.paste(PasteMode.normal);
  logLine('[probe] pasted');
}
