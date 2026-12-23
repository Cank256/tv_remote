import 'package:material_ui/material_ui.dart';

import '../services/app_settings.dart';
import '../models.dart';
import 'remote_controls.dart';

/// A large outlined ring with arrow zones and an OK button in the middle.
class Dpad extends StatelessWidget {
  final void Function(String key)? onKey;
  final double size;

  const Dpad({super.key, this.onKey, this.size = 260});

  @override
  Widget build(BuildContext context) {
    final enabled = onKey != null;
    final ok = size * 0.38;

    void send(String key, {bool strong = false}) {
      strong ? Haptics.mediumImpact() : Haptics.selectionClick();
      onKey!(key);
    }

    // One tappable zone per direction: the ring is split by its diagonals.
    String? zoneAt(Offset p) {
      final c = Offset(size / 2, size / 2);
      final d = p - c;
      if (d.distance > size / 2 || d.distance < ok / 2) return null;
      if (d.dx.abs() > d.dy.abs()) return d.dx > 0 ? TvKey.right : TvKey.left;
      return d.dy > 0 ? TvKey.down : TvKey.up;
    }

    // Drawn only: taps go through to the ring's GestureDetector underneath
    // (otherwise the icons swallow taps right on the arrows).
    Widget chevron(IconData icon, Alignment align) => IgnorePointer(
          child: Align(
            alignment: align,
            child: Padding(
              padding: EdgeInsets.all(size * 0.08),
              child: Icon(icon, size: 40, color: RemoteColors.icon),
            ),
          ),
        );

    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: enabled
                ? (d) {
                    final key = zoneAt(d.localPosition);
                    if (key != null) send(key);
                  }
                : null,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: RemoteColors.background,
                border: Border.all(color: RemoteColors.line, width: 2.5),
              ),
            ),
          ),
          chevron(Icons.keyboard_arrow_up_rounded, Alignment.topCenter),
          chevron(Icons.keyboard_arrow_down_rounded, Alignment.bottomCenter),
          chevron(Icons.keyboard_arrow_left_rounded, Alignment.centerLeft),
          chevron(Icons.keyboard_arrow_right_rounded, Alignment.centerRight),
          Center(
            // A blue gradient rim around the OK button.
            child: Container(
              width: ok,
              height: ok,
              padding: const EdgeInsets.all(2.5),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: SweepGradient(colors: [
                  Color(0xFF2B313B),
                  Color(0xFF2AA7D8),
                  Color(0xFF3D5BFF),
                  Color(0xFF2B313B),
                ]),
              ),
              child: Material(
                color: RemoteColors.background,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: enabled ? () => send(TvKey.enter, strong: true) : null,
                  child: Center(
                    child: Text('OK',
                        style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w500,
                            color: RemoteColors.accent)),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
