// Real end-to-end test of the Dart stream capture + the exact FFmpeg/aubio
// command lines, using the arm64 Android binaries through qemu on the box.
// Run with: FADM_IT=1 flutter test test/pipeline_integration_test.dart
import 'dart:io';
import 'dart:math';
import 'package:fadm/core/pipeline_logic.dart';
import 'package:fadm/core/radios.dart';
import 'package:fadm/services/stream_capture.dart';
import 'package:flutter_test/flutter_test.dart';

// Override with FADM_NATIVE_LIB; default is relative to app/ (flutter test cwd).
final lib = Platform.environment['FADM_NATIVE_LIB'] ?? '../native/jniLibs/arm64-v8a';

Future<ProcessResult> run(String tool, List<String> args) =>
    Process.run('qemu-aarch64-static', ['$lib/$tool', ...args]);

void main() {
  final enabled = Platform.environment['FADM_IT'] == '1';
  final urls = (Platform.environment['FADM_URLS'] ?? '')
      .split(',')
      .where((s) => s.isNotEmpty)
      .toList();
  final targets = urls.isNotEmpty
      ? urls
      : [moodById('drone').radios.first.url, moodById('jazz').radios.first.url];

  for (final url in targets) {
    test('pipeline on $url', () async {
      final dir = await Directory.systemTemp.createTemp('fadm_it');
      final rnd = Random();
      final raw = File('${dir.path}/cap.raw');
      final bytes = await captureStream(url, raw, const Duration(seconds: 3));
      expect(bytes, greaterThanOrEqualTo(minCaptureBytes));
      final factor = randomStretchFactor(rnd);
      final stretched = '${dir.path}/stretched.wav';
      var r = await run('libffmpeg.so', stretchArgs(raw.path, stretched, factor));
      expect(r.exitCode, 0, reason: '${r.stderr}');
      r = await run('libaubiotrack.so', aubioArgs(stretched));
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final beats = parseBeats('${r.stdout}');
      final cut = chooseCut(beats, rnd);
      if (cut == null) {
        // ignore: avoid_print
        print('$url: extract dropped (no beat >= 1 s after the first beat)');
        await dir.delete(recursive: true);
        return;
      }
      final out = '${dir.path}/sample.wav';
      r = await run('libffmpeg.so', cutArgs(stretched, out, cut));
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final probe = await Process.run('ffprobe', [
        '-v', 'error', '-show_entries',
        'stream=sample_rate,channels,bits_per_sample:format=duration',
        '-of', 'compact', out
      ]);
      // ignore: avoid_print
      print('$url bytes=$bytes factor=${factor.toStringAsFixed(2)} '
          'beats=${beats.length} $cut\n${probe.stdout}');
      expect('${probe.stdout}', contains('sample_rate=44100'));
      expect('${probe.stdout}', contains('bits_per_sample=16'));
      await dir.delete(recursive: true);
    }, skip: !enabled, timeout: const Timeout(Duration(minutes: 2)));
  }
}
