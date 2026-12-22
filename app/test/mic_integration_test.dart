// End-to-end "From the mic" on Linux with a real (virtual) PulseAudio source:
// one recording that is stopped early, then extracts cut from it, stretched, beat-
// tracked and loop-cut. Needs ffmpeg, rubberband, aubiotrack and a PulseAudio
// server that has a source with a beat on it (see below).
//   PULSE_SERVER=unix:/tmp/fadm-pa/native FADM_MIC_IT=1 \
//     flutter test test/mic_integration_test.dart
import 'dart:async';
import 'dart:io';
import 'package:fadm/services/generator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _FakePaths(this.dir);
  final String dir;
  @override
  Future<String?> getTemporaryPath() async => dir;
}

void main() {
  final enabled = Platform.environment['FADM_MIC_IT'] == '1';
  test('mic: one recording (stopped early) -> N extracts -> loops', () async {
    final tmp = await Directory.systemTemp.createTemp('fadm_mic_it');
    PathProviderPlatform.instance = _FakePaths(tmp.path);
    final stop = Completer<void>();
    var recStarted = DateTime.now();
    var recSeconds = -1.0;
    final steps = <String>[];
    Timer(const Duration(seconds: 12), () => stop.complete()); // 12 s of a 60 s take
    final res = await Generator().runMic('', 3, 60, (c, t, s) => steps.add(s),
        stop: stop.future, onRecord: (on, len) {
      if (on) {
        recStarted = DateTime.now();
        expect(len, const Duration(seconds: 60));
      } else {
        recSeconds = DateTime.now().difference(recStarted).inMilliseconds / 1000;
      }
    });
    // ignore: avoid_print
    print('recorded ${recSeconds}s, samples=${res.samples.length}, warnings=${res.warnings}');
    expect(recSeconds, inInclusiveRange(10, 20), reason: 'Stop ended the 60 s take early');
    expect(res.isMic, isTrue);
    final orig = await res.original;
    expect(orig, isNotNull);
    final dur = await Process.run('ffprobe', [
      '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', orig!]);
    final d = double.parse('${dur.stdout}'.trim());
    expect(d, inInclusiveRange(7, 20), reason: 'ffmpeg+pulse loses ~1-2 s at start/stop');
    expect(res.samples, isNotEmpty);
    for (final s in res.samples) {
      final p = await Process.run('ffprobe', [
        '-v', 'error', '-show_entries', 'stream=sample_rate,channels,bits_per_sample',
        '-of', 'compact', s.path]);
      expect('${p.stdout}', contains('sample_rate=44100'));
      expect('${p.stdout}', contains('bits_per_sample=16'));
    }
    expect(steps, contains('Recording the source…'));
    await tmp.delete(recursive: true);
  }, skip: enabled ? false : 'set FADM_MIC_IT=1 (needs a PulseAudio source)', timeout: const Timeout(Duration(minutes: 3)));
}
