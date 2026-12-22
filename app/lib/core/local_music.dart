// "From the files": samples from the user's own music folders.
// Pure, testable helpers (no I/O here).
import 'dart:math';

/// Mood id of the local-music style.
const String localMoodId = 'local';

/// Audio file extensions scanned in folders (lower case, no dot).
const Set<String> audioExtensions = {
  'flac', 'mp3', 'wav', 'aiff', 'aif', 'aifc', 'ogg', 'oga', 'opus',
  'm4a', 'aac', 'mp4', 'wma', 'mka', 'w64',
};

String extensionOf(String name) {
  final slash = name.lastIndexOf('/');
  final base = slash >= 0 ? name.substring(slash + 1) : name;
  final dot = base.lastIndexOf('.');
  if (dot <= 0) return '';
  return base.substring(dot + 1).toLowerCase();
}

bool isAudioFile(String name) => audioExtensions.contains(extensionOf(name));

/// True for files inside FADM's own output folders (Music/FADM/fadm-YYYYMMDD-HHMMSS/),
/// so saved loops are not sampled again.
bool isFadmOutput(String path) =>
    RegExp(r'(^|/)FADM/fadm-\d{8}-\d{6}/').hasMatch(path.replaceAll('\\', '/'));

bool isStreamUrl(String s) {
  final l = s.toLowerCase();
  return l.startsWith('http://') || l.startsWith('https://');
}

/// Parses "Duration: 00:03:21.45" from `ffmpeg -i` output. Null if unknown.
double? parseFfmpegDuration(String stderr) {
  final m = RegExp(r'Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)').firstMatch(stderr);
  if (m == null) return null;
  return int.parse(m.group(1)!) * 3600 +
      int.parse(m.group(2)!) * 60 +
      double.parse(m.group(3)!);
}

/// Random start offset for a [length]-second extract of a [duration]-second
/// track, avoiding the first and last [margin] seconds when possible.
double randomOffset(Random rnd, double? duration, double length, {double margin = 5}) {
  if (duration == null || duration <= length) return 0;
  if (duration >= length + 2 * margin) {
    return margin + rnd.nextDouble() * (duration - length - 2 * margin);
  }
  return rnd.nextDouble() * (duration - length);
}

String _f(double v) => v.toStringAsFixed(3);

/// Extract [length] s from [offset] of a local file, WAV 44.1 kHz 16-bit stereo
/// (-vn ignores cover art).
List<String> extractArgs(String input, String output, double offset, double length) => [
      '-hide_banner', '-nostdin', '-y', '-loglevel', 'error',
      '-ss', _f(offset), '-i', input, '-t', _f(length), '-vn',
      '-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', output,
    ];
