import 'package:material_ui/material_ui.dart';

import '../models.dart';

/// Logo marks for the best-known apps, drawn in code (no image files).
/// Returns null for other apps, which then show their name.
Widget? appLogo(TvApp app, {double size = 40}) {
  final name = app.name.toLowerCase();
  if (name.contains('netflix')) return _NetflixLogo(size: size);
  if (name.contains('youtube') && !name.contains('kids')) return _YouTubeLogo(size: size);
  if (name.contains('prime video') || name.contains('amazon')) {
    return _PrimeVideoLogo(size: size);
  }
  return null;
}

/// The red "N" ribbon.
class _NetflixLogo extends StatelessWidget {
  final double size;
  const _NetflixLogo({required this.size});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(size * 0.56, size), painter: _NetflixPainter());
}

class _NetflixPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height, bar = w * 0.32;
    final dark = Paint()..color = const Color(0xFFB1060F);
    final bright = Paint()..color = const Color(0xFFE50914);
    // Side bars (darker).
    canvas.drawRect(Rect.fromLTWH(0, 0, bar, h), dark);
    canvas.drawRect(Rect.fromLTWH(w - bar, 0, bar, h), dark);
    // Diagonal ribbon on top, with a soft shadow.
    final diagonal = Path()
      ..moveTo(0, 0)
      ..lineTo(bar, 0)
      ..lineTo(w, h)
      ..lineTo(w - bar, h)
      ..close();
    canvas.drawShadow(diagonal, Colors.black, 3, false);
    canvas.drawPath(diagonal, bright);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Red rounded "play button".
class _YouTubeLogo extends StatelessWidget {
  final double size;
  const _YouTubeLogo({required this.size});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(size * 1.3, size * 0.92), painter: _YouTubePainter());
}

class _YouTubePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final r = RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(s.height * 0.28));
    canvas.drawRRect(r, Paint()..color = const Color(0xFFFF0000));
    final cx = s.width / 2, cy = s.height / 2, t = s.height * 0.22;
    final play = Path()
      ..moveTo(cx - t * 0.8, cy - t)
      ..lineTo(cx + t * 1.1, cy)
      ..lineTo(cx - t * 0.8, cy + t)
      ..close();
    canvas.drawPath(play, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// "prime video" wordmark with the blue smile arrow.
class _PrimeVideoLogo extends StatelessWidget {
  final double size;
  const _PrimeVideoLogo({required this.size});

  @override
  Widget build(BuildContext context) {
    final f = size / 40;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text('prime',
          style: TextStyle(
              color: Colors.white,
              fontSize: 17 * f,
              height: 1,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3)),
      CustomPaint(size: Size(40 * f, 7 * f), painter: _SmilePainter()),
      Text('video',
          style: TextStyle(
              color: const Color(0xFF00A8E1),
              fontSize: 11 * f,
              height: 1.1,
              fontWeight: FontWeight.w700)),
    ]);
  }
}

class _SmilePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final blue = Paint()
      ..color = const Color(0xFF00A8E1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = s.height * 0.32
      ..strokeCap = StrokeCap.round;
    final smile = Path()
      ..moveTo(s.width * 0.05, s.height * 0.15)
      ..quadraticBezierTo(s.width * 0.45, s.height * 0.95, s.width * 0.85, s.height * 0.2);
    canvas.drawPath(smile, blue);
    // Arrow head at the right end.
    final head = Path()
      ..moveTo(s.width * 0.72, s.height * 0.05)
      ..lineTo(s.width * 0.95, s.height * 0.05)
      ..lineTo(s.width * 0.9, s.height * 0.6);
    canvas.drawPath(head, blue);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
