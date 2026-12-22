// The processing animation: a stylised 4-track cassette recorder (Porta 02 MKII
// style, no brand) with the FADM cassette running in its well.
//
// Everything that moves is a pure function of one clock (seconds), drawn by a
// single CustomPainter on top of two pre-rendered bitmaps:
//   assets/porta/deck.png      static deck (body, keys, knobs, faders, labels)
//   assets/porta/cassette.png  the cassette from the app icon
//   assets/porta/hub0|1.png    6-fold symmetric reel hubs (rotated live)
// The magnetic tape is a solid oxide-brown core (#5E3D25) drawn live along
// the traced belt (porta_data.dart), with faint darker/lighter brown streaks
// (never lighter than #704A2C) sliding at constant linear speed — variant A.
// The cassette bitmap already holds the darker belt edge. The counter counts
// up for as long as the screen is open, and the RECORD / input-1 LEDs breathe.
// A 4 s loop is seamless (texture harmonics are multiples of 13 around the belt).
//
// All geometry is in "design units" (540 x 696); FittedBox scales it uniformly,
// so nothing is ever stretched whatever the screen shape.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'porta_data.dart';

/// Pure animation maths (kept free of drawing code so it can be unit-tested).
class PortaMotion {
  PortaMotion._();

  static const double tickSeconds = portaLoopSeconds / 6; // one count per 30° of reel
  static const double hubRadPerSecond =
      portaHubDegPerLoop * math.pi / 180 / portaLoopSeconds;
  static const double beltPeriod = portaBeltLength / portaBeltMarks;
  static const double beltSpeed = portaBeltLoopMarks * beltPeriod / portaLoopSeconds;

  static double smooth(double x0, double x1, double x) {
    final k = ((x - x0) / (x1 - x0)).clamp(0.0, 1.0);
    return k * k * (3 - 2 * k);
  }

  /// Hub rotation, counter-clockwise on screen. The hub is 6-fold symmetric,
  /// so the angle is reduced modulo 60° (exact, and no precision loss).
  static double hubAngle(double t) =>
      -((hubRadPerSecond * t) % (math.pi / 3));

  /// Counter wheels (hundreds, tens, units): (digit shown, digit coming, progress 0..1).
  /// Starts at 000 and keeps counting; it only rolls over at 999 → 000.
  static List<({int from, int to, double progress})> counter(double t) {
    final k = (t / tickSeconds + 1e-9).floor();
    final since = t - k * tickSeconds;
    final prog = k > 0 ? smooth(0.0, 0.14, since) : 0.0;
    final cur = k % 1000;
    final prev = k > 0 ? (k - 1) % 1000 : cur;
    int digit(int n, int w) => (n ~/ (w == 0 ? 100 : w == 1 ? 10 : 1)) % 10;
    return [
      for (var w = 0; w < 3; w++)
        (
          from: digit(prev, w),
          to: digit(cur, w),
          progress: digit(prev, w) != digit(cur, w) ? prog : 0.0,
        ),
    ];
  }

  /// RECORD lamp: solid with a slight 0.5 Hz breath (2 cycles per loop). 0.44..1.
  static double recLed(double t) {
    final u = 0.5 + 0.5 * math.sin(2 * math.pi * 2 * t / portaLoopSeconds);
    return 0.72 + 0.28 * u;
  }

  /// Input-1 level LEDs top→bottom (+6, 0, −5, −10): -10 always, -5 often, 0 sometimes.
  static List<bool> meter(double t) {
    final u = t / portaLoopSeconds;
    final s = 0.55 +
        0.18 * math.sin(2 * math.pi * 2 * u) +
        0.10 * math.sin(2 * math.pi * 3 * u + 0.7);
    return [false, s > 0.72, s > 0.48, true];
  }

  /// Opacity of the glint band (0 outside its window) and its position 0..1.
  static ({double env, double pos}) glint(double t) {
    final u = (t % portaLoopSeconds) / portaLoopSeconds;
    if (u <= 0.12 || u >= 0.88) return (env: 0.0, pos: 0.0);
    final k = (u - 0.12) / 0.76;
    final s = math.sin(math.pi * k);
    return (env: s * s, pos: k);
  }

  /// Faint brown-tape texture in [-1, 1] at arc-length [s] (cassette px) and
  /// time [t]. Harmonics 13, 26, 39, 52 of the belt length, so a 4 s loop
  /// (the belt advances 4/26 of its length) is seamless. Features travel
  /// toward decreasing s, same direction as the previous bright dashes.
  static double tapeTexture(double s, double t) {
    final p = (s + beltSpeed * t) / portaBeltLength;
    var tex = 0.0;
    // (harmonic, amplitude, phase in radians) — matches anim-preview variant A
    const harms = [
      (13.0, 0.55, 0.3),
      (26.0, 0.45, 2.1),
      (39.0, 0.30, 4.0),
      (52.0, 0.22, 1.1),
    ];
    for (final h in harms) {
      tex += h.$2 * math.sin(2 * math.pi * h.$1 * p + h.$3);
    }
    return tex.clamp(-1.0, 1.0);
  }
}

class PortaAssets {
  final ui.Image deck, cassette;
  final List<ui.Image> hubs;
  PortaAssets(this.deck, this.cassette, this.hubs);

  static Future<PortaAssets>? _cache;
  static Future<PortaAssets> load([AssetBundle? bundle]) =>
      _cache ??= _load(bundle ?? rootBundle).catchError((Object e) {
        _cache = null;
        throw e;
      });

  static Future<ui.Image> _img(AssetBundle b, String name) async {
    final data = await b.load('assets/porta/$name');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  static Future<PortaAssets> _load(AssetBundle b) async {
    final r = await Future.wait([
      _img(b, 'deck.png'),
      _img(b, 'cassette.png'),
      _img(b, 'hub0.png'),
      _img(b, 'hub1.png'),
    ]);
    return PortaAssets(r[0], r[1], [r[2], r[3]]);
  }
}

class PortaScene extends StatefulWidget {
  const PortaScene({super.key});
  @override
  State<PortaScene> createState() => _PortaSceneState();
}

class _PortaSceneState extends State<PortaScene> with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _clock = ValueNotifier<double>(0);
  late final Ticker _ticker;
  PortaPainter? _painter;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((d) => _clock.value = d.inMicroseconds / 1e6)..start();
    PortaAssets.load().then((a) {
      if (!mounted) return;
      setState(() {
        _painter = PortaPainter(a, _clock);
      });
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Processing animation',
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: portaDesignW,
              height: portaDesignH,
              child: _painter == null ? null : CustomPaint(painter: _painter),
            ),
          ),
        ),
      ),
    );
  }
}

class PortaPainter extends CustomPainter {
  PortaPainter(this.a, this.clock) : super(repaint: clock);
  final PortaAssets a;
  final ValueListenable<double> clock;

  // Oxide-brown magnetic tape (variant A). The core is thinner than the
  // cassette's own dark belt, which stays visible as a darker edge.
  static const _tapeCore = (94, 61, 37); // #5E3D25
  static const _tapeHi = (112, 74, 44); // #704A2C lightest streak
  static const _tapeLo = (72, 45, 27); // #482D1B darkest streak
  static const double _tapeHalfW = 2.3; // cassette-source px; belt ~4.6 px
  static const _cassScale = portaCassetteW / portaCassetteSrcW;
  static const _glintTheta = 24 * math.pi / 180;
  static const _glintSigma = 38.0;
  static final double _glintMax = portaCassetteSrcW * math.cos(_glintTheta) +
      portaCassetteSrcH * math.sin(_glintTheta);
  static final int _beltN = portaBeltVis.length;

  final Paint _med = Paint()..filterQuality = FilterQuality.medium;
  final Paint _hi = Paint()..filterQuality = FilterQuality.high;
  final Paint _tapeStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = _tapeHalfW * 2
    ..isAntiAlias = true;
  final Paint _fill = Paint()..isAntiAlias = true;
  final Paint _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..isAntiAlias = true;

  static final Map<int, TextPainter> _digits = {};
  static TextPainter _digit(int d) => _digits.putIfAbsent(d, () {
        final tp = TextPainter(
          text: TextSpan(
            text: '$d',
            style: const TextStyle(
                fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFE8E8EA), height: 1.0),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        return tp;
      });

  List<ui.Shader>? _shades;
  List<ui.Shader> get _shadeShaders => _shades ??= [
        for (final c in portaCounterCells)
          ui.Gradient.linear(
            Offset(0, c[1]),
            Offset(0, c[1] + c[3]),
            [
              for (var i = 0; i <= 20; i++)
                Color.fromRGBO(0, 0, 0, math.pow((i - 10).abs() / 10, 2.2) * 200 / 255)
            ],
            [for (var i = 0; i <= 20; i++) i / 20],
          )
      ];

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value;
    canvas.drawImageRect(
      a.deck,
      Rect.fromLTWH(0, 0, a.deck.width.toDouble(), a.deck.height.toDouble()),
      const Rect.fromLTWH(0, 0, portaDesignW, portaDesignH),
      _med,
    );
    _counter(canvas, t);
    _cassette(canvas, t);
    _leds(canvas, t);
    _counterShade(canvas);
  }

  void _counter(Canvas canvas, double t) {
    final w = PortaMotion.counter(t);
    for (var i = 0; i < 3; i++) {
      final c = portaCounterCells[i];
      final rect = Rect.fromLTWH(c[0], c[1], c[2], c[3]);
      canvas.save();
      canvas.clipRect(rect);
      final off = w[i].progress * c[3];
      void draw(int d, double dy) {
        final tp = _digit(d);
        tp.paint(canvas, Offset(c[0] + (c[2] - tp.width) / 2, c[1] + (c[3] - tp.height) / 2 + dy));
      }

      draw(w[i].from, -off);
      if (w[i].from != w[i].to) draw(w[i].to, c[3] - off);
      canvas.restore();
    }
  }

  void _counterShade(Canvas canvas) {
    final shaders = _shadeShaders;
    for (var i = 0; i < 3; i++) {
      final c = portaCounterCells[i];
      _fill.shader = shaders[i];
      canvas.drawRect(Rect.fromLTWH(c[0], c[1], c[2], c[3]), _fill);
    }
    _fill.shader = null;
  }

  void _cassette(Canvas canvas, double t) {
    canvas.save();
    canvas.translate(portaCassetteX, portaCassetteY);
    canvas.scale(_cassScale);
    const src = Rect.fromLTWH(0, 0, portaCassetteSrcW, portaCassetteSrcH);
    // One layer so the glint can be restricted to the shell (srcATop).
    canvas.saveLayer(src.inflate(2), Paint());
    canvas.drawImageRect(
        a.cassette,
        Rect.fromLTWH(0, 0, a.cassette.width.toDouble(), a.cassette.height.toDouble()),
        src,
        _med);
    // reel hubs, counter-clockwise like the tape
    final ang = PortaMotion.hubAngle(t);
    for (var i = 0; i < 2; i++) {
      final h = portaHubs[i];
      final img = a.hubs[i];
      canvas.save();
      canvas.translate(h[0] + h[2], h[1] + h[3]);
      canvas.rotate(ang);
      canvas.drawImageRect(
          img,
          Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          Rect.fromLTWH(-h[2], -h[3], h[4], h[4]),
          _hi);
      canvas.restore();
    }
    _glint(canvas, t);
    _tape(canvas, t);
    canvas.restore(); // layer
    canvas.restore();
  }

  void _glint(Canvas canvas, double t) {
    final g = PortaMotion.glint(t);
    if (g.env <= 0.001) return;
    final centre = _glintMax * (-0.1 + 1.2 * g.pos);
    const n = 9;
    final colors = <Color>[];
    final stops = <double>[];
    for (var i = 0; i < n; i++) {
      final x = -3.0 + 6.0 * i / (n - 1);
      colors.add(Color.fromRGBO(255, 255, 255, 0.06 * g.env * math.exp(-0.5 * x * x)));
      stops.add(i / (n - 1));
    }
    canvas.save();
    canvas.rotate(_glintTheta);
    final p = Paint()
      ..blendMode = BlendMode.srcATop
      ..shader = ui.Gradient.linear(
          Offset(centre - 3 * _glintSigma, 0), Offset(centre + 3 * _glintSigma, 0), colors, stops);
    canvas.drawRect(
        Rect.fromLTRB(centre - 3 * _glintSigma, -1200, centre + 3 * _glintSigma, 1200), p);
    canvas.restore();
  }

  /// Solid oxide-brown belt with faint moving streaks (variant A).
  void _tape(Canvas canvas, double t) {
    final ds = portaBeltLength / _beltN;
    int mix(int a, int b, double k) => (a + (b - a) * k).round();
    for (var i = 0; i < _beltN; i++) {
      final ib = (i + 1) % _beltN;
      final va = portaBeltVis[i], vb = portaBeltVis[ib];
      if (va == 0 && vb == 0) continue;
      final alpha = ((va + vb) / 510.0 * 1.15).clamp(0.0, 1.0);
      if (alpha < 0.02) continue;
      final tex = PortaMotion.tapeTexture((i + 0.5) * ds, t);
      final hi = tex >= 0;
      final k = hi ? tex : -tex;
      final dst = hi ? _tapeHi : _tapeLo;
      final r = mix(_tapeCore.$1, dst.$1, k);
      final g = mix(_tapeCore.$2, dst.$2, k);
      final b = mix(_tapeCore.$3, dst.$3, k);
      _tapeStroke.color = Color.fromRGBO(r, g, b, alpha);
      canvas.drawLine(
        Offset(portaBeltXY[2 * i], portaBeltXY[2 * i + 1]),
        Offset(portaBeltXY[2 * ib], portaBeltXY[2 * ib + 1]),
        _tapeStroke,
      );
    }
  }

  void _leds(Canvas canvas, double t) {
    // RECORD lamp
    final inten = PortaMotion.recLed(t);
    const base = (0x5a, 0x16, 0x12), hot = (0xf0, 0x3a, 0x32);
    int mix(int a, int b) => (a + (b - a) * inten).round();
    _fill.color = Color.fromARGB(255, mix(base.$1, hot.$1), mix(base.$2, hot.$2), mix(base.$3, hot.$3));
    canvas.drawCircle(const Offset(portaRecLedX, portaRecLedY), 3.4, _fill);
    _stroke
      ..color = const Color.fromARGB(120, 0, 0, 0)
      ..strokeWidth = 0.7;
    canvas.drawCircle(const Offset(portaRecLedX, portaRecLedY), 3.4, _stroke);
    _stroke
      ..color = Color.fromARGB((90 * inten).round(), 0xf0, 0x3a, 0x32)
      ..strokeWidth = 1.4;
    canvas.drawCircle(const Offset(portaRecLedX, portaRecLedY), 5.6, _stroke);
    // input 1 level LEDs (the static deck has them all off)
    const on = [
      Color(0xFFE43A32),
      Color(0xFFE43A32),
      Color(0xFFE0C23A),
      Color(0xFF6AC44A),
    ];
    final lit = PortaMotion.meter(t);
    _stroke
      ..color = const Color(0xFF1A222A)
      ..strokeWidth = 0.6;
    for (var i = 0; i < 4; i++) {
      if (!lit[i]) continue;
      final c = Offset(portaMeterX, portaMeterY + i * 11);
      _fill.color = on[i];
      canvas.drawCircle(c, 3.1, _fill);
      canvas.drawCircle(c, 3.1, _stroke);
    }
  }

  @override
  bool shouldRepaint(covariant PortaPainter old) => old.a != a || old.clock != clock;
}
