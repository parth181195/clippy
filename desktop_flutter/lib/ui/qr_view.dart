import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

/// A QR tile (plan 5 Call 11): dark modules on white in every theme, so
/// cameras read it; ECC M (v0.4.2's level); a quiet zone of 2 modules; each
/// module a whole number of pixels, centred. [dim] fades the modules to 15%.
class QrView extends StatelessWidget {
  QrView(this.data, {super.key, this.size = 256, this.dim = false})
      : image = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium));
  final String data;
  final double size;
  final bool dim;
  final QrImage image;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(4)),
        child: CustomPaint(painter: _QrPainter(image, dim)),
      );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.qr, this.dim);
  final QrImage qr;
  final bool dim;

  @override
  void paint(Canvas canvas, Size size) {
    final n = qr.moduleCount;
    final px = (size.shortestSide / (n + 4)).floorToDouble();
    if (px < 1) return;
    final left = ((size.width - px * n) / 2).floorToDouble(), top = ((size.height - px * n) / 2).floorToDouble();
    final paint = Paint()..color = Color(dim ? 0x26000000 : 0xFF000000);
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        if (qr.isDark(r, c)) canvas.drawRect(Rect.fromLTWH(left + c * px, top + r * px, px, px), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.qr != qr || old.dim != dim;
}
