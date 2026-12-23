import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../services/app_settings.dart';

/// One colour theme for the remote screen (picked in Tools).
class RemotePalette {
  final String label;
  final Color background, sheet, line, fill;
  const RemotePalette(this.label, this.background, this.sheet, this.line, this.fill);
}

/// Colours for the remote screen. Background tones follow the theme and the
/// accent follows the accent colour chosen in Tools.
class RemoteColors {
  static const palettes = {
    'midnight': RemotePalette('Midnight', Color(0xFF10141B), Color(0xFF161B23),
        Color(0xFF2B313B), Color(0xFF1C222B)),
    'black': RemotePalette('Black', Color(0xFF000000), Color(0xFF0E0E10),
        Color(0xFF26262A), Color(0xFF151518)),
    'slate': RemotePalette('Slate', Color(0xFF1B2230), Color(0xFF222A3A),
        Color(0xFF36404F), Color(0xFF283142)),
  };

  static RemotePalette get _p =>
      palettes[AppSettings.instance.theme] ?? palettes['midnight']!;

  static Color get background => _p.background;
  static Color get sheet => _p.sheet;
  static Color get line => _p.line;
  static Color get fill => _p.fill;
  static Color get accent => Color(AppSettings.instance.accent);
  static const icon = Color(0xFFC9CED6);
  static const power = Color(0xFFE5483F);
}

/// Repeats [onFire] while the finger is held down: once on touch, then
/// every 150 ms after a short delay. Used for volume and channel keys.
class HoldToRepeat extends StatefulWidget {
  final VoidCallback? onFire;
  final Widget child;

  const HoldToRepeat({super.key, required this.onFire, required this.child});

  @override
  State<HoldToRepeat> createState() => _HoldToRepeatState();
}

class _HoldToRepeatState extends State<HoldToRepeat> {
  Timer? _delay;
  Timer? _repeat;

  void _fire() {
    Haptics.selectionClick();
    widget.onFire?.call();
  }

  void _start() {
    if (widget.onFire == null) return;
    _fire();
    _delay = Timer(const Duration(milliseconds: 450), () {
      _repeat = Timer.periodic(const Duration(milliseconds: 150), (_) => _fire());
    });
  }

  void _stop() {
    _delay?.cancel();
    _repeat?.cancel();
    _delay = _repeat = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTapDown: (_) => _start(),
        onTapUp: (_) => _stop(),
        onTapCancel: _stop,
        onTap: widget.onFire == null ? null : () {},
        child: widget.child,
      ),
    );
  }
}

/// An outlined round button.
class RoundKey extends StatelessWidget {
  final Widget child;
  final VoidCallback? onPressed;
  final double size;
  final String? tooltip;

  const RoundKey({
    super.key,
    required this.child,
    required this.onPressed,
    this.size = 56,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final button = Opacity(
      opacity: onPressed == null ? 0.4 : 1,
      child: SizedBox(
        width: size,
        height: size,
        child: Material(
          color: RemoteColors.background,
          shape: CircleBorder(side: BorderSide(color: RemoteColors.line, width: 2)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed == null
                ? null
                : () {
                    Haptics.lightImpact();
                    onPressed!();
                  },
            child: Center(
              child: IconTheme(
                data: const IconThemeData(color: RemoteColors.icon, size: 26),
                child: DefaultTextStyle(
                  style: const TextStyle(
                      color: RemoteColors.icon, fontSize: 13, letterSpacing: 1),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// A tall outlined pill with up and down halves, for volume and channel.
/// Holding either half repeats the key.
class PillRocker extends StatelessWidget {
  final Widget upIcon;
  final Widget middle;
  final Widget downIcon;
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final double width;
  final double height;

  const PillRocker({
    super.key,
    required this.upIcon,
    required this.middle,
    required this.downIcon,
    required this.onUp,
    required this.onDown,
    this.width = 60,
    this.height = 184,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(width / 2);
    return Opacity(
      opacity: onUp == null ? 0.4 : 1,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: RemoteColors.line, width: 2),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: IconTheme(
            data: const IconThemeData(color: RemoteColors.icon, size: 30),
            child: Column(children: [
              Expanded(child: HoldToRepeat(onFire: onUp, child: Center(child: upIcon))),
              DefaultTextStyle(
                style: const TextStyle(color: RemoteColors.icon, fontSize: 15),
                child: middle,
              ),
              Expanded(child: HoldToRepeat(onFire: onDown, child: Center(child: downIcon))),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Switch between the touchpad and the D-pad.
class ModeToggle extends StatelessWidget {
  final bool touchpad;
  final ValueChanged<bool> onChanged;

  const ModeToggle({super.key, required this.touchpad, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Widget half(bool isTouchpad, IconData icon, String tip) {
      final selected = touchpad == isTouchpad;
      return Tooltip(
        message: tip,
        child: GestureDetector(
          onTap: () {
            Haptics.selectionClick();
            onChanged(isTouchpad);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? RemoteColors.accent : Colors.transparent,
            ),
            child: Icon(icon,
                size: 26, color: selected ? Colors.white : const Color(0xFF6B7380)),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: RemoteColors.fill,
        borderRadius: BorderRadius.circular(32),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        half(true, Icons.dock_rounded, 'Touchpad'),
        const SizedBox(width: 8),
        half(false, Icons.control_camera_rounded, 'Direction pad'),
      ]),
    );
  }
}

/// Swipe to move (one arrow key per [step] pixels of drag), tap for OK.
/// The arrows at the edges can be tapped too.
class TouchPad extends StatefulWidget {
  final void Function(String key)? onKey;
  final double step;

  const TouchPad({super.key, required this.onKey, this.step = 44});

  @override
  State<TouchPad> createState() => _TouchPadState();
}

class _TouchPadState extends State<TouchPad> {
  Offset _drag = Offset.zero;

  void _send(String key) {
    Haptics.selectionClick();
    widget.onKey?.call(key);
  }

  void _onPan(DragUpdateDetails d) {
    _drag += d.delta;
    final dx = _drag.dx, dy = _drag.dy;
    if (dx.abs() < widget.step && dy.abs() < widget.step) return;
    if (dx.abs() > dy.abs()) {
      _send(dx > 0 ? TvKey.right : TvKey.left);
    } else {
      _send(dy > 0 ? TvKey.down : TvKey.up);
    }
    _drag = Offset.zero;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onKey != null;
    Widget edge(IconData icon, String key, Alignment align) => Align(
          alignment: align,
          child: IconButton(
            iconSize: 40,
            color: const Color(0xFF8A919C),
            onPressed: enabled ? () => _send(key) : null,
            icon: Icon(icon),
          ),
        );

    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                Haptics.mediumImpact();
                widget.onKey!(TvKey.enter);
              }
            : null,
        onPanStart: enabled ? (_) => _drag = Offset.zero : null,
        onPanUpdate: enabled ? _onPan : null,
        child: Container(
          decoration: BoxDecoration(
            color: RemoteColors.background,
            borderRadius: BorderRadius.circular(48),
            border: Border.all(color: RemoteColors.line, width: 2),
          ),
          padding: const EdgeInsets.all(4),
          child: Stack(children: [
            edge(Icons.keyboard_arrow_up_rounded, TvKey.up, Alignment.topCenter),
            edge(Icons.keyboard_arrow_down_rounded, TvKey.down, Alignment.bottomCenter),
            edge(Icons.keyboard_arrow_left_rounded, TvKey.left, Alignment.centerLeft),
            edge(Icons.keyboard_arrow_right_rounded, TvKey.right, Alignment.centerRight),
            const Center(
              child: Text('Swipe to move · tap for OK',
                  style: TextStyle(color: Color(0xFF4A515C), fontSize: 13)),
            ),
          ]),
        ),
      ),
    );
  }
}
