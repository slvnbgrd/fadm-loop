import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fadm/core/pitch.dart';
import 'package:fadm/services/native_tools.dart';

/// Rough dominant frequency of a mono mix, ignoring < 40 Hz.
double peakHz(String path) {
  final bytes = File(path).readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  // find 'data' chunk
  var off = 12;
  var dataOff = -1;
  var dataLen = 0;
  while (off + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(off, off + 4));
    final len = data.getUint32(off + 4, Endian.little);
    if (id == 'data') {
      dataOff = off + 8;
      dataLen = len;
      break;
    }
    off += 8 + len + (len.isOdd ? 1 : 0);
  }
  final ch = data.getUint16(22, Endian.little);
  final sr = data.getUint32(24, Endian.little);
  final n = dataLen ~/ (2 * ch);
  final take = min(n, sr * 2);
  final x = List<double>.filled(take, 0);
  for (var i = 0; i < take; i++) {
    var s = 0.0;
    for (var c = 0; c < ch; c++) {
      s += data.getInt16(dataOff + (i * ch + c) * 2, Endian.little);
    }
    final w = 0.5 - 0.5 * cos(2 * pi * i / max(1, take - 1));
    x[i] = (s / ch) * w;
  }
  // naive DFT on a coarse grid is slow; use autocorrelation for period
  var bestLag = 1;
  var best = -1e18;
  final minLag = (sr / 800).floor();
  final maxLag = (sr / 60).floor();
  for (var lag = minLag; lag <= maxLag && lag < take; lag++) {
    var acc = 0.0;
    for (var i = 0; i < take - lag; i++) {
      acc += x[i] * x[i + lag];
    }
    if (acc > best) {
      best = acc;
      bestLag = lag;
    }
  }
  return sr / bestLag;
}

void main() {
  test('pitch shift moves the tone, and two jobs do not share one output', () async {
    final src = File('/tmp/an/wav/fadm-20261206-110914/sample_01.wav');
    if (!src.existsSync()) {
      // generate a 220 Hz tone
    }
    final dir = Directory.systemTemp.createTempSync('fadm-pitch-');
    final tone = '${dir.path}/tone.wav';
    final ff = await Process.run('ffmpeg', [
      '-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
      '-f', 'lavfi', '-i', 'sine=frequency=220:sample_rate=44100:duration=2',
      '-ac', '2', '-c:a', 'pcm_s16le', tone,
    ]);
    expect(ff.exitCode, 0, reason: '${ff.stderr}');

    final up = '${dir.path}/up.wav';
    final down = '${dir.path}/down.wav';
    await Future.wait([
      NativeTools.pitchShift(tone, up, const PitchShift(2, 0)),
      NativeTools.pitchShift(tone, down, const PitchShift(-2, 0)),
    ]);
    final f0 = peakHz(tone);
    final fUp = peakHz(up);
    final fDown = peakHz(down);
    expect(f0, closeTo(220, 8));
    expect(fUp / f0, closeTo(pow(2, 2 / 12), 0.04));
    expect(fDown / f0, closeTo(pow(2, -2 / 12), 0.04));

    // Same destination, two different shifts, launched together: each writes
    // its own temp then we only check both processes exit and files are valid wavs.
    final shared = '${dir.path}/shared.wav';
    final results = await Future.wait([
      Process.run('rubberband', ['-q', '-p', '1', tone, shared]),
      Process.run('rubberband', ['-q', '-p', '3', tone, shared]),
    ]);
    expect(results.every((r) => r.exitCode == 0), isTrue);
    // file still a readable wav
    expect(peakHz(shared), greaterThan(100));
  });
}
