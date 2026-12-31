import 'dart:async';
import 'dart:math' show max;
import 'dart:ui' as ui show Gradient, Image;
import 'dart:ui'
    show FragmentProgram, FragmentShader, ImageFilter, PictureRecorder;

import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/domain/aurora_look.dart';

/// Loads the program of the light; tests replace it.
typedef AuroraLoader = Future<FragmentProgram> Function(String asset);

/// Moving northern lights over the whole box, or a plain gradient where the
/// program cannot be loaded. It moves only while [moving] is true, the app is
/// in the foreground and the phone is not set to less movement.
///
/// [AuroraSky.breath] is the faint form behind the head of a chat: clear
/// around the light, drawn small a few times a second and blurred, and still
/// as well while another page covers it.
class AuroraSky extends StatefulWidget {
  final AuroraLook look;
  final double power;
  final bool moving;

  const AuroraSky({
    super.key,
    required this.look,
    required this.power,
    this.moving = true,
  }) : breath = null,
       under = 0,
       edge = 0;

  const AuroraSky.breath({
    super.key,
    required this.look,
    required double strength,
    required this.under,
    required this.edge,
    this.moving = true,
  }) : breath = strength,
       power = 1;

  /// The densest the faint form gets; null for the whole sky.
  final double? breath;

  /// From [edge] down the faint form is never denser than this: the small
  /// texts which scroll there stay readable.
  final double under;

  /// The lower edge of the bar, from the top of the box.
  final double edge;

  /// The time between two pictures of the faint form.
  static const breathStep = Duration(milliseconds: 200);

  @visibleForTesting
  static AuroraLoader load = FragmentProgram.fromAsset;

  @visibleForTesting
  static void resetLoader() => load = FragmentProgram.fromAsset;

  /// The time the light is drawn for, in seconds; tests replace it. By the
  /// clock, so that two phones show the same moment.
  @visibleForTesting
  static double Function() clock = _wallClock;

  static double _wallClock() =>
      (DateTime.now().millisecondsSinceEpoch % 3600000) / 1000;

  @visibleForTesting
  static void resetClock() => clock = _wallClock;

  @override
  State<AuroraSky> createState() => _AuroraSkyState();
}

class _AuroraSkyState extends State<AuroraSky>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// The time of the still picture.
  static const _still = 40.0;

  /// A new picture is due after 1/30 s. A frame which is a little early
  /// counts, or 60 frames a second would give 20 pictures.
  static const _due = Duration(microseconds: 1000000 ~/ 30 - 4000);

  FragmentShader? _shader;
  Ticker? _ticker;

  /// Moves the faint form, which needs no frame in between.
  Timer? _timer;
  late final ValueNotifier<double> _time = ValueNotifier(AuroraSky.clock());

  /// When the picture last changed, since the ticker started.
  Duration? _changed;

  void _tick(Duration elapsed) {
    final changed = _changed;
    if (changed != null && elapsed - changed < _due) return;
    _changed = elapsed;
    _time.value = AuroraSky.clock();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    try {
      final program = await AuroraSky.load(
        widget.breath == null
            ? 'shaders/aurora.frag'
            : 'shaders/aurora_breath.frag',
      );
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (e) {
      debugPrint('The light cannot be drawn (${e.runtimeType})');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(AuroraSky old) {
    super.didUpdateWidget(old);
    _update();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _update();

  bool get _isStill => MediaQuery.disableAnimationsOf(context);

  void _update() {
    final state = WidgetsBinding.instance.lifecycleState;
    var run =
        widget.moving &&
        !_isStill &&
        (state == null || state == AppLifecycleState.resumed);
    if (widget.breath != null) {
      // Off under a page which covers this one.
      run = TickerMode.valuesOf(context).enabled && run;
      if (run) {
        _timer ??= Timer.periodic(
          AuroraSky.breathStep,
          (_) => _time.value = AuroraSky.clock(),
        );
      } else {
        _timer?.cancel();
        _timer = null;
      }
      return;
    }
    final ticker = _ticker ??= createTicker(_tick);
    if (run && !ticker.isActive) {
      _changed = null;
      ticker.start();
    }
    if (!run && ticker.isActive) ticker.stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.dispose();
    _timer?.cancel();
    _time.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    final breath = widget.breath;
    final time = _isStill ? const AlwaysStoppedAnimation(_still) : _time;
    if (breath != null) {
      return ExcludeSemantics(
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: shader == null
                ? _PlainBreath(widget.look, breath, widget.under, widget.edge)
                : _ShaderBreath(
                    shader,
                    widget.look,
                    breath,
                    widget.under,
                    widget.edge,
                    time,
                  ),
          ),
        ),
      );
    }
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: widget.power),
          duration: _isStill ? Duration.zero : const Duration(seconds: 2),
          curve: Curves.easeInOut,
          builder: (context, power, _) => CustomPaint(
            size: Size.infinite,
            painter: shader == null
                ? _PlainSky(widget.look, power)
                : _ShaderSky(shader, widget.look, power, time),
          ),
        ),
      ),
    );
  }
}

class _ShaderSky extends CustomPainter {
  final FragmentShader shader;
  final AuroraLook look;
  final double power;
  final ValueListenable<double> time;

  _ShaderSky(this.shader, this.look, this.power, this.time)
    : super(repaint: time);

  @override
  void paint(Canvas canvas, Size size) {
    _setUniforms(shader, size, look, time.value, power: power);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_ShaderSky old) =>
      old.shader != shader ||
      old.look != look ||
      old.power != power ||
      old.time != time;
}

void _setUniforms(
  FragmentShader shader,
  Size size,
  AuroraLook look,
  double time, {
  double? power,
  double? breath,
}) {
  final values = [
    size.width,
    size.height,
    time,
    ?power,
    ...look.palette.first,
    ...look.palette.second,
    ...look.palette.third,
    look.seedX,
    look.seedY,
    ?breath,
  ];
  for (final (index, value) in values.indexed) {
    shader.setFloat(index, value);
  }
}

/// Thins what was drawn before, down to [share] at the bar's lower [edge] and
/// below. It is there already a little above, so that nothing denser is
/// smeared over the edge when the small picture is scaled up. [edge] is on the
/// screen, [scale] the size of the picture against it.
Paint _thinning(double edge, double share, [double scale = 1]) => Paint()
  ..blendMode = BlendMode.dstIn
  ..shader = ui.Gradient.linear(
    Offset(0, max(0, edge - 48) * scale),
    Offset(0, max(1, edge - 8) * scale),
    [
      const Color(0xFF000000),
      Color.from(alpha: share, red: 0, green: 0, blue: 0),
    ],
  );

class _ShaderBreath extends CustomPainter {
  final FragmentShader shader;
  final AuroraLook look;
  final double strength;
  final double under;
  final double edge;
  final ValueListenable<double> time;

  _ShaderBreath(
    this.shader,
    this.look,
    this.strength,
    this.under,
    this.edge,
    this.time,
  ) : super(repaint: time);

  /// Drawn at this part of the size.
  static const _small = 0.25;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final width = (size.width * _small).ceil();
    final height = (size.height * _small).ceil();
    final small = Offset.zero & Size(width.toDouble(), height.toDouble());
    _setUniforms(shader, small.size, look, time.value, breath: strength);
    ui.Image picture(void Function(Canvas) draw) {
      final recorder = PictureRecorder();
      draw(Canvas(recorder));
      final drawn = recorder.endRecording();
      final image = drawn.toImageSync(width, height);
      drawn.dispose();
      return image;
    }

    final sharp = picture(
      (canvas) => canvas.drawRect(small, Paint()..shader = shader),
    );
    // Blurred and thinned while small: a frame only has to scale it up.
    final soft = picture((canvas) {
      canvas
        ..drawImage(
          sharp,
          Offset.zero,
          Paint()
            ..imageFilter = ImageFilter.blur(
              sigmaX: 10 * _small,
              sigmaY: 10 * _small,
              tileMode: TileMode.clamp,
            ),
        )
        ..drawRect(
          small,
          _thinning(edge, under / strength, height / size.height),
        );
    });
    canvas.drawImageRect(
      soft,
      small,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    sharp.dispose();
    soft.dispose();
  }

  @override
  bool shouldRepaint(_ShaderBreath old) =>
      old.shader != shader ||
      old.look != look ||
      old.strength != strength ||
      old.under != under ||
      old.edge != edge ||
      old.time != time;
}

class _PlainBreath extends CustomPainter {
  final AuroraLook look;
  final double strength;
  final double under;
  final double edge;

  _PlainBreath(this.look, this.strength, this.under, this.edge);

  @override
  void paint(Canvas canvas, Size size) {
    final c = look.palette.first;
    Color light(double alpha) =>
        Color.from(alpha: alpha, red: c[0], green: c[1], blue: c[2]);
    final box = Offset.zero & size;
    canvas
      ..saveLayer(box, Paint())
      ..drawRect(
        box,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [light(strength), light(strength * 0.6), light(0)],
          ).createShader(box),
      )
      ..drawRect(box, _thinning(edge, under / strength))
      ..restore();
  }

  @override
  bool shouldRepaint(_PlainBreath old) =>
      old.look != look ||
      old.strength != strength ||
      old.under != under ||
      old.edge != edge;
}

class _PlainSky extends CustomPainter {
  final AuroraLook look;
  final double power;

  _PlainSky(this.look, this.power);

  static const _ground = Color(0xFF07080F);

  @override
  void paint(Canvas canvas, Size size) {
    Color light(List<double> c) => Color.lerp(
      _ground,
      Color.from(alpha: 1, red: c[0], green: c[1], blue: c[2]),
      (power * 0.5).clamp(0, 1),
    )!;
    final box = Offset.zero & size;
    canvas.drawRect(
      box,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.35, 0.55],
          colors: [
            light(look.palette.second),
            light(look.palette.first),
            _ground,
          ],
        ).createShader(box),
    );
  }

  @override
  bool shouldRepaint(_PlainSky old) => old.look != look || old.power != power;
}
