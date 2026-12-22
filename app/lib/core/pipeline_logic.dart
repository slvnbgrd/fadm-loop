// Pure (testable) logic of the loop generator, ported from the original
// bash script: random slow-down factor, beat parsing, loop cut selection
// and the FFmpeg / aubio command lines.
import 'dart:math';

/// Minimum number of bytes a 3 s capture must have (script: skip if < 8000).
const int minCaptureBytes = 8000;

/// Seconds of stream captured per sample.
const double captureSeconds = 3.0;

/// Seconds of the stretched audio that are kept before beat detection.
const double keepSeconds = 9.0;

/// Seconds of original radio recorded for comparison.
const int originalSeconds = 60;

/// Default slow-down range (same as the original script).
const double defaultStretchMin = 1.25;
const double defaultStretchMax = 3.25;

/// Allowed bounds and step for the Settings slider.
const double stretchBoundMin = 1.0;
const double stretchBoundMax = 4.0;
const double stretchStep = 0.05;

double _snapStretch(double v) {
  final s = (v / stretchStep).round() * stretchStep;
  return s.clamp(stretchBoundMin, stretchBoundMax).toDouble();
}

/// Snaps to 0.05, clamps to 1.0–4.0, and swaps the two values if min > max.
(double, double) clampStretchRange(double min, double max) {
  var a = _snapStretch(min);
  var b = _snapStretch(max);
  if (a > b) {
    final t = a;
    a = b;
    b = t;
  }
  // Avoid binary-float leftovers (1.2500000002).
  a = double.parse(a.toStringAsFixed(2));
  b = double.parse(b.toStringAsFixed(2));
  return (a, b);
}

String stretchRangeLabel(double min, double max) {
  final r = clampStretchRange(min, max);
  return 'x${r.$1.toStringAsFixed(2)} – x${r.$2.toStringAsFixed(2)}';
}

/// Slow-down factor drawn uniformly in [min, max). When min == max, returns min.
double randomStretchFactor(Random rnd,
    {double min = defaultStretchMin, double max = defaultStretchMax}) {
  final r = clampStretchRange(min, max);
  if (r.$2 <= r.$1) return r.$1;
  return r.$1 + rnd.nextDouble() * (r.$2 - r.$1);
}

/// Keeps [preferredUrl] only if that URL is still in [urls]; otherwise Random (null).
String? resolvedPreferredUrl(String? preferredUrl, Iterable<String> urls) {
  if (preferredUrl == null || preferredUrl.isEmpty) return null;
  return urls.contains(preferredUrl) ? preferredUrl : null;
}

/// Parses aubiotrack output: one beat time (seconds) per line.
List<double> parseBeats(String output) {
  final beats = <double>[];
  for (final line in output.split(RegExp(r'[\r\n]+'))) {
    final t = double.tryParse(line.trim());
    if (t != null && t >= 0) beats.add(t);
  }
  beats.sort();
  return beats;
}

class LoopCut {
  final double start;
  final double end;
  const LoopCut(this.start, this.end);
  double get duration => end - start;
  @override
  String toString() => 'LoopCut(${start.toStringAsFixed(3)} -> ${end.toStringAsFixed(3)})';
}

/// From the first beat to a randomly chosen later beat.
/// Only beats at least [minLength] (1 s) after the first beat are eligible
/// ends, and only beats inside the kept [total] seconds (9 s).
/// Returns null when no beat is eligible: the extract is then dropped
/// (approved rule), with no fallback to the whole 9 s.
LoopCut? chooseCut(List<double> beats, Random rnd,
    {double total = keepSeconds, double minLength = 1.0}) {
  final b = beats.where((t) => t < total).toList()..sort();
  if (b.length < 2) return null;
  final first = b.first;
  final later = b.skip(1).where((t) => t - first >= minLength).toList();
  if (later.isEmpty) return null;
  final end = later[rnd.nextInt(later.length)];
  return LoopCut(first, end);
}

String _f(double v) => v.toStringAsFixed(4);

/// Decode raw stream bytes, slow down by [factor] keeping pitch
/// (rubberband), keep first 9 s, output WAV 44.1 kHz 16-bit stereo.
List<String> stretchArgs(String input, String output, double factor,
    {bool useRubberband = true}) {
  final tempo = 1.0 / factor;
  final String stretch;
  if (useRubberband) {
    stretch = 'rubberband=tempo=${_f(tempo)}:pitchq=quality';
  } else {
    // atempo accepts 0.5..2.0 per instance; chain two for factors > 2.
    final t1 = tempo < 0.5 ? 0.5 : tempo;
    final t2 = tempo / t1;
    stretch = t2 < 0.999 ? 'atempo=${_f(t1)},atempo=${_f(t2)}' : 'atempo=${_f(t1)}';
  }
  return [
    '-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
    '-i', input,
    '-af', 'aresample=44100,$stretch,atrim=duration=${_f(keepSeconds)}',
    '-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', output,
  ];
}

/// Cut a loop between [cut.start] and [cut.end].
List<String> cutArgs(String input, String output, LoopCut cut) => [
      '-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
      '-i', input,
      '-af', 'atrim=start=${_f(cut.start)}:end=${_f(cut.end)},asetpts=PTS-STARTPTS',
      '-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', output,
    ];

/// Decode raw stream bytes to WAV 44.1 kHz 16-bit stereo (no time change).
/// Used on Linux before the rubberband CLI, like `sox temp.mp3 temp.wav`.
List<String> decodeToWavArgs(String input, String output) => [
      '-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
      '-i', input,
      '-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', output,
    ];

/// rubberband CLI arguments (original script: `rubberband -q -t <factor>`).
/// -t is the time ratio: [factor] times longer, pitch unchanged.
List<String> rubberbandCliArgs(String input, String output, double factor) =>
    ['-q', '-t', factor.toStringAsFixed(4), input, output];

/// Keep the first [seconds] seconds, WAV 44.1 kHz 16-bit stereo.
List<String> trimStartArgs(String input, String output, double seconds) => [
      '-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
      '-i', input,
      '-af', 'atrim=duration=${_f(seconds)}',
      '-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', output,
    ];

/// Decode the original recording to WAV 44.1 kHz 16-bit.
List<String> decodeArgs(String input, String output) => [
      '-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
      '-i', input, '-t', '$originalSeconds',
      '-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', output,
    ];

/// aubiotrack arguments (same tool as the script).
List<String> aubioArgs(String input) => ['-i', input];

/// fadm-YYYYMMDD-HHMMSS
String sessionFolderName(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'fadm-${t.year}${two(t.month)}${two(t.day)}-'
      '${two(t.hour)}${two(t.minute)}${two(t.second)}';
}

/// Label shown under the slider.
String samplesLabel(int n) {
  if (n <= 1) return 'I feel lucky';
  if (n >= 20) return 'I feel greedy';
  if (n <= 5) return 'A little curious';
  if (n <= 12) return 'In the mood';
  return 'Hungry for loops';
}
