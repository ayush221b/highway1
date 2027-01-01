import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/contracts.dart';
import '../core/features.dart';
import '../game/journey.dart';
import 'download.dart';
import 'model.dart';
import 'settings.dart';

export 'model.dart';
export 'settings.dart';
export 'store.dart';

part 'keys.dart';
part 'menus.dart';
part 'journey.dart';
part 'scenic.dart';
part 'preferences.dart';
part 'driving.dart';
part 'photo.dart';
part 'opening.dart';
part 'atlas.dart';
part 'trips.dart';
part 'speed.dart';

/// Who made the game, on the opening title, the start menu and the credits.
const builtBy = 'Built by Ayush Shekhar';

/// Opaque text surfaces keep the scene out of the contrast calculation.
abstract final class Coast {
  static const sign = Color(0xff006249);
  static const ink = Color(0xff10282e);
  static const muted = Color(0xff435c60);
  static const white = Colors.white;
  static const mist = Color(0xffe3efeb);
  static const faded = Color(0xffc2e1d4);
  static const line = Color(0xffc5d6d2);
  static const yellow = Color(0xffffce56);
}

TextStyle _type(
  double size, {
  Color color = Coast.ink,
  FontWeight weight = FontWeight.w600,
}) => TextStyle(
  fontFamily: 'Overpass',
  fontSize: size,
  height: 1.18,
  fontWeight: weight,
  color: color,
  fontFeatures: const [FontFeature.tabularFigures()],
);

bool _compact(BuildContext context) => MediaQuery.sizeOf(context).height < 560;

/// [hover] is for the buttons over the road, which the keyboard reaches by
/// their own keys. Everywhere else pointing at a button selects it.
ButtonStyle _button({
  bool dark = false,
  Color? fill,
  double size = 18,
  EdgeInsetsGeometry? padding,
  bool hover = false,
}) {
  final foreground = dark ? Coast.white : Coast.ink;
  return TextButton.styleFrom(
    padding: padding ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    minimumSize: const Size(46, 46),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    overlayColor: Colors.transparent,
    textStyle: _type(size, color: foreground),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    animationDuration: Duration.zero,
  ).copyWith(
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? (dark ? Coast.faded : Coast.muted)
          : states.contains(WidgetState.focused)
          ? Coast.ink
          : foreground,
    ),
    backgroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? Coast.yellow
          : states.contains(WidgetState.pressed) ||
                hover && states.contains(WidgetState.hovered)
          ? (dark ? Coast.ink : Coast.mist)
          : fill,
    ),
  );
}

/// Put last in a full-screen Stack over the game's scene.
class GameUi extends StatelessWidget {
  const GameUi({super.key, required this.model});
  final GameUiModel model;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Coast.sign,
          primary: Coast.sign,
          surface: Coast.white,
          onSurface: Coast.ink,
        ),
        fontFamily: 'Overpass',
        splashFactory: NoSplash.splashFactory,
        scrollbarTheme: const ScrollbarThemeData(
          thumbColor: WidgetStatePropertyAll(Coast.muted),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: _Keys(
          model: model,
          child: _Select(model, (m) => m.screen, (screen) {
            // The film, full atlas, and travel scene fill the whole screen.
            final inside =
                screen != UiScreen.opening &&
                screen != UiScreen.atlas &&
                screen != UiScreen.travel;
            return SafeArea(
              left: inside,
              top: inside,
              right: inside,
              bottom: inside,
              child: KeyedSubtree(
                key: ValueKey(screen),
                child: switch (screen) {
                  UiScreen.opening => _Opening(model),
                  // Space is the handbrake, so it must never press a button.
                  UiScreen.driving => ExcludeFocus(child: _Driving(model)),
                  UiScreen.photo => _Photo(model),
                  UiScreen.atlas => _AtlasScreen(model),
                  UiScreen.travel => _TravelScene(model),
                  _ => _Menus(model),
                },
              ),
            );
          }),
        ),
      ),
    );
  }
}

/// Compare plain values (or records of them) before scheduling a build.
class _Select<T> extends StatefulWidget {
  const _Select(this.model, this.read, this.builder);
  final GameUiModel model;
  final T Function(GameUiModel) read;
  final Widget Function(T) builder;

  @override
  State<_Select<T>> createState() => _SelectState<T>();
}

class _SelectState<T> extends State<_Select<T>> {
  late T _value;
  @override
  void initState() {
    super.initState();
    widget.model.addListener(_check);
    _value = widget.read(widget.model);
  }

  @override
  void didUpdateWidget(_Select<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      oldWidget.model.removeListener(_check);
      widget.model.addListener(_check);
    }
    _value = widget.read(widget.model);
  }

  void _check() {
    final value = widget.read(widget.model);
    if (_value != value) setState(() => _value = value);
  }

  @override
  Widget build(BuildContext context) => widget.builder(_value);

  @override
  void dispose() {
    widget.model.removeListener(_check);
    super.dispose();
  }
}

class _Shield extends StatelessWidget {
  const _Shield(this.size);
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: const _ShieldPainter(),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'CALIFORNIA',
              textScaler: TextScaler.noScaling,
              style: _type(
                size * .134,
                color: Coast.white,
                weight: FontWeight.w700,
              ),
            ),
            Text(
              '1',
              textScaler: TextScaler.noScaling,
              style: _type(
                size * .63,
                color: Coast.white,
                weight: FontWeight.w700,
              ).copyWith(height: .97),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ShieldPainter extends CustomPainter {
  const _ShieldPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    final shield = Path()
      ..moveTo(18, 3)
      ..lineTo(82, 3)
      ..quadraticBezierTo(90, 3, 92, 12)
      ..lineTo(97, 43)
      ..cubicTo(101, 66, 75, 85, 54, 96)
      ..quadraticBezierTo(50, 98, 46, 96)
      ..cubicTo(25, 85, -1, 66, 3, 43)
      ..lineTo(8, 12)
      ..quadraticBezierTo(10, 3, 18, 3)
      ..close();
    canvas.drawPath(shield, Paint()..color = Coast.sign);
    canvas.drawPath(
      shield,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = Coast.white,
    );
  }

  @override
  bool shouldRepaint(_ShieldPainter oldDelegate) => false;
}
