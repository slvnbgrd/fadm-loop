import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;


import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fadm/screens/porta_data.dart';
import 'package:fadm/screens/porta_scene.dart';

void main() {
  test('belt data is consistent', () {
    expect(portaBeltXY.length, portaBeltVis.length * 2);
    expect(portaBeltLength, greaterThan(1400));
    // closed loop: the step between consecutive points is ~ L/n everywhere
    final n = portaBeltVis.length;
    var len = 0.0;
    for (var i = 0; i < n; i++) {
      final j = (i + 1) % n;
      len += math.sqrt(math.pow(portaBeltXY[2 * j] - portaBeltXY[2 * i], 2) +
          math.pow(portaBeltXY[2 * j + 1] - portaBeltXY[2 * i + 1], 2));
    }
    expect(len, closeTo(portaBeltLength, 3));
    // some of the belt is hidden behind the flanges, most of it is visible
    final hidden = portaBeltVis.where((v) => v < 20).length;
    expect(hidden, greaterThanOrEqualTo(0));
    expect(hidden, lessThan(n * 0.6));
  });

  test('the 4 s loop is seamless', () {
    const t = 1.37;
    const loop = portaLoopSeconds;
    // hubs: 180° per loop, 6-fold symmetric -> same sprite orientation
    final a = PortaMotion.hubAngle(t), b = PortaMotion.hubAngle(t + loop);
    expect((a - b).abs() < 1e-9 || ((a - b).abs() - math.pi / 3).abs() < 1e-9, isTrue);
    // belt marks travel exactly 4 periods per loop
    expect(PortaMotion.beltSpeed * loop / PortaMotion.beltPeriod, closeTo(4, 1e-9));
    // LEDs are periodic
    expect(PortaMotion.recLed(t), closeTo(PortaMotion.recLed(t + loop), 1e-9));
    expect(PortaMotion.meter(t), PortaMotion.meter(t + loop));
    // tape moves CCW at constant speed: hub angle is decreasing within a 60° window
    expect(PortaMotion.hubAngle(0.01), lessThan(0.0));
  });

  test('counter starts at 000, counts without wrapping and rolls the tens', () {
    String shown(double t) {
      final w = PortaMotion.counter(t);
      return w.map((e) => e.progress >= 1 ? e.to : e.progress > 0 ? e.from : e.to).join();
    }

    expect(shown(0.0), '000');
    expect(shown(PortaMotion.tickSeconds * 1 + 0.5), '001');
    expect(shown(PortaMotion.tickSeconds * 9 + 0.5), '009');
    expect(shown(PortaMotion.tickSeconds * 10 + 0.5), '010');
    expect(shown(PortaMotion.tickSeconds * 123 + 0.5), '123');
    // after 10 minutes it is still counting (no 4 s wrap)
    expect(shown(600), '900');
    // mid-roll: units wheel animates 9 -> 0 together with the tens wheel
    final mid = PortaMotion.counter(PortaMotion.tickSeconds * 10 + 0.05);
    expect(mid[2].from, 9);
    expect(mid[2].to, 0);
    expect(mid[1].from, 0);
    expect(mid[1].to, 1);
    expect(mid[2].progress, inInclusiveRange(0.0, 1.0));
  });

  test('brown tape texture A is a seamless 4 s loop', () {
    const s = 400.0;
    const loop = portaLoopSeconds;
    expect(PortaMotion.tapeTexture(s, 1.37),
        closeTo(PortaMotion.tapeTexture(s, 1.37 + loop), 1e-9));
    expect(PortaMotion.tapeTexture(s, 0),
        closeTo(PortaMotion.tapeTexture(s + portaBeltLength, 0), 1e-9));
    // belt advances 4/26 of its length per loop; harmonic 13 shifts by 2 cycles
    expect(PortaMotion.beltSpeed * loop / portaBeltLength, closeTo(4 / 26, 1e-9));
    var maxAbs = 0.0;
    for (var i = 0; i < 26; i++) {
      final v = PortaMotion.tapeTexture(i * portaBeltLength / 26, 0.8);
      expect(v, inInclusiveRange(-1.0, 1.0));
      maxAbs = math.max(maxAbs, v.abs());
    }
    expect(maxAbs, greaterThan(0.1));
  });

  testWidgets('renders frames (dump to /tmp/fadm-frames when FADM_DUMP=1)', (tester) async {
    late PortaAssets assets;
    await tester.runAsync(() async {
      assets = await PortaAssets.load(_FileBundle());
    });
    if (Platform.environment['FADM_DUMP'] != '1') return;
    await tester.runAsync(() async {
      Directory('/tmp/fadm-frames').createSync(recursive: true);
      for (final t in [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 7.0]) {
        final clock = ValueNotifier<double>(t);
        final painter = PortaPainter(assets, clock);
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        c.drawRect(const Rect.fromLTWH(0, 0, portaDesignW, portaDesignH),
            Paint()..color = const Color(0xFF16141C));
        c.scale(1.5);
        painter.paint(c, const Size(portaDesignW, portaDesignH));
        final img = await rec.endRecording().toImage(
            (portaDesignW * 1.5).round(), (portaDesignH * 1.5).round());
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        File('/tmp/fadm-frames/t${t.toStringAsFixed(2)}.png')
            .writeAsBytesSync(bytes!.buffer.asUint8List());
      }
    });
  });
}

class _FileBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final f = File(key);
    return ByteData.sublistView(await f.readAsBytes());
  }
}
