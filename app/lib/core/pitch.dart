// Pitch shift math for the review screen ("tune the loop to your instrument").
// A shift = whole semitones (−12..+12) + fine cents (−100..+100).
import 'dart:math';

const int maxSemitones = 12;
const int maxCents = 100;

class PitchShift {
  final int semitones;
  final int cents;
  const PitchShift([this.semitones = 0, this.cents = 0]);
  static const zero = PitchShift();

  bool get isZero => totalCents == 0;
  int get totalCents => semitones * 100 + cents;

  /// Frequency ratio for ffmpeg's rubberband filter (pitch=…).
  double get ratio => pow(2, totalCents / 1200).toDouble();

  /// Semitones as a float for the rubberband CLI (-p …).
  double get semitonesFloat => totalCents / 100;

  PitchShift withSemitones(int st) =>
      PitchShift(st.clamp(-maxSemitones, maxSemitones), cents);
  PitchShift withCents(int ct) => PitchShift(semitones, ct.clamp(-maxCents, maxCents));

  static String _signed(int v, {bool unicodeMinus = true}) {
    if (v > 0) return '+$v';
    if (v < 0) return '${unicodeMinus ? '−' : '-'}${-v}';
    return unicodeMinus ? '0' : '+0';
  }

  /// UI label, e.g. "+1 st −23 ct"; "Original pitch" when zero.
  String get label {
    if (isZero) return 'Original pitch';
    return '${_signed(semitones)} st ${_signed(cents)} ct';
  }

  /// File name part, e.g. "_+0st-23ct" ("" when zero): sample_03_+0st-23ct.wav
  String get fileSuffix {
    if (isZero) return '';
    return '_${_signed(semitones, unicodeMinus: false)}st'
        '${_signed(cents, unicodeMinus: false)}ct';
  }

  @override
  bool operator ==(Object other) =>
      other is PitchShift && other.semitones == semitones && other.cents == cents;
  @override
  int get hashCode => Object.hash(semitones, cents);
  @override
  String toString() => 'PitchShift($semitones st, $cents ct)';
}

String _f(double v) => v.toStringAsFixed(6);

/// ffmpeg: pitch shift only (tempo unchanged), WAV 44.1 kHz 16-bit stereo.
List<String> pitchArgs(String input, String output, PitchShift p) => [
      '-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
      '-i', input,
      '-af', 'rubberband=pitch=${_f(p.ratio)}:pitchq=quality',
      '-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', output,
    ];

/// rubberband CLI: pitch shift only (tempo unchanged).
List<String> rubberbandPitchCliArgs(String input, String output, PitchShift p) =>
    ['-q', '-p', p.semitonesFloat.toStringAsFixed(4), input, output];
