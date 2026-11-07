import '../capture/secret.dart';
import '../data/clip.dart';
import '../sync/delivery.dart';
import 'panel_callbacks.dart';
import 'panel_model.dart';

/// "Send to Pixel 8" with one phone paired, else "Send to phone" (the menu
/// then lists each); images and files add " · up to 10 MB" (P12-03 ~).
String sendLabel(PanelCallbacks on, [ClipSummary? c]) {
  final phones = on.phones?.call() ?? const [];
  final base = phones.length == 1 ? 'Send to ${phones.first.name}' : 'Send to phone';
  return c != null && (c.type == ContentType.image || c.type == ContentType.file) ? '$base · up to 10 MB' : base;
}

/// Sends one clip and says what happened (P11-19).
Future<void> sendToPhone(PanelModel m, PanelCallbacks on, int id, {String? deviceId}) async {
  final send = on.send;
  if (send == null) return;
  switch (await send(id, deviceId: deviceId)) {
    case Sent(:final phone):
      m.showToast('Sent to $phone');
    case Queued(:final phone):
      m.showToast('Queued for $phone · it’s offline');
    case Transferring(:final phone):
      m.showToast('Sending to $phone…');
    case Refused(:final message):
      message == 'No phone paired' && on.pair != null
          ? m.showToast(message, tone: ToastTone.warn, action: 'Pair', onAction: on.pair)
          : m.showToast(message, tone: ToastTone.warn);
  }
}

/// Multi-select's Send (P04-15): the chosen clips that may sync, then
/// "Sent 3 of 4 to Pixel 8".
Future<void> sendChosen(PanelModel m, PanelCallbacks on) async {
  final send = on.send;
  if (send == null) return;
  final ids = m.chosen;
  var sent = 0, queued = 0;
  String? phone;
  for (final id in ids) {
    final c = m.db.summaryOf(id);
    if (c == null || isMaskedClip(c)) continue;
    final r = await send(id);
    if (r case Sent(phone: final p) || Transferring(phone: final p)) {
      sent++;
      phone = p;
    } else if (r case Queued(phone: final p)) {
      queued++;
      phone = p;
    }
  }
  // What went and what waits are told apart (M5 review M6).
  if (phone == null) {
    m.showToast('Nothing chosen can go to your phone', tone: ToastTone.warn);
  } else if (sent == 0) {
    m.showToast('$queued of ${ids.length} will go when $phone connects');
  } else if (queued == 0) {
    m.showToast('Sent $sent of ${ids.length} to $phone');
  } else {
    m.showToast('Sent $sent of ${ids.length} to $phone · $queued will go when it connects');
  }
}

/// Spotlight's Phone row (X§3.3 S12): what's known, or null to hide it.
({String text, bool warn})? phoneRow(PanelCallbacks on, ClipSummary c, String Function(int ms) ago) {
  if ((on.phones?.call() ?? const []).isEmpty) return null;
  final d = on.delivery?.call(c.id) ?? (isMaskedClip(c) ? const NeverSyncs() : null);
  return switch (d) {
    null => null,
    Sending(:final phone) => (text: 'Sending to $phone…', warn: false),
    SentTo(:final phone, :final atMs) => (text: 'Sent to $phone · ${ago(atMs)}', warn: false),
    WaitingFor(:final phone) => (text: 'Not delivered · $phone offline · will retry', warn: true),
    NotDelivered(:final reason) => (text: 'Not delivered · $reason', warn: true),
    NeverSyncs() => (text: 'Never syncs · hidden clip', warn: false),
    TooBigToAutoSync() => (text: 'Not synced · over 4 KB · Ctrl Shift S sends it', warn: false),
  };
}
