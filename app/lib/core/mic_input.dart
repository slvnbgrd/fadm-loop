// "From the mic": pure helpers (input device model, pactl/arecord parsing,
// ffmpeg capture arguments, extract offsets). No I/O here, so it is unit-testable.
import 'dart:math';

/// "From the mic" makes ONE recording, then cuts extracts from it exactly like the
/// radio path (each extract is captureSeconds long, then slowed down x1.25..x3.25
/// to fill the 9 s kept). Its length is a setting (seconds).
const List<int> micLengthChoices = [30, 60, 120, 180, 300];
const int defaultMicSeconds = 60;

/// Shortest recording we can cut an extract from (captureSeconds + a little room).
const double micMinSeconds = 4.0;

/// Lead-in before the recording starts, to get the instrument ready.
const int micLeadInSeconds = 2;

/// Nearest allowed length (so a stale or hand-edited setting never breaks anything).
int sanitizeMicSeconds(int? s) =>
    micLengthChoices.contains(s) ? s! : defaultMicSeconds;

String micLengthLabel(int s) => s < 60 ? '$s s' : '${s ~/ 60} min';

/// "m:ss" countdown (rounded up, so it reaches 0:00 only when the recording ends).
String formatCountdown(double seconds) {
  final s = seconds <= 0 ? 0 : seconds.ceil();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Start offsets (s) of [count] extracts of [length] s inside a [duration] s recording:
/// random positions, spread out (not overlapping) when the recording is long enough,
/// otherwise simply random. The first and last [margin] s are avoided when possible.
List<double> micExtractOffsets(Random rnd, double duration, double length, int count,
    {double margin = 1.0}) {
  final lo = duration >= length + 2 * margin ? margin : 0.0;
  final hi = duration - length - (duration >= length + 2 * margin ? margin : 0.0);
  if (hi <= lo) return List.filled(count, 0.0);
  final out = <double>[];
  for (var i = 0; i < count; i++) {
    double best = lo + rnd.nextDouble() * (hi - lo);
    // Try to stay at least [length] away from the extracts already taken.
    for (var tries = 0; tries < 30; tries++) {
      final c = lo + rnd.nextDouble() * (hi - lo);
      final ok = out.every((o) => (o - c).abs() >= length);
      if (ok) {
        best = c;
        break;
      }
    }
    out.add(best);
  }
  return out;
}

/// An audio input the user can choose in Settings.
class InputDevice {
  /// Stable key stored in the settings. Empty = system default / built-in mic.
  /// Linux: `pulse:<source name>` or `alsa:hw:<card>,<dev>`.
  /// Android: `android:<AudioDeviceInfo type>:<product name>`.
  final String key;
  final String label;
  const InputDevice(this.key, this.label);
  @override
  String toString() => 'InputDevice($key, $label)';
}

/// Capture sources from `pactl list sources` (monitors of outputs excluded).
List<InputDevice> parsePactlSources(String text) {
  final out = <InputDevice>[];
  String? name;
  String? desc;
  void flush() {
    if (name != null && !name!.endsWith('.monitor')) {
      out.add(InputDevice('pulse:$name', (desc == null || desc!.isEmpty) ? name! : desc!));
    }
    name = null;
    desc = null;
  }

  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('Source #')) {
      flush();
    } else if (line.startsWith('Name:')) {
      name = line.substring(5).trim();
    } else if (line.startsWith('Description:')) {
      desc = line.substring(12).trim();
    }
  }
  flush();
  return out;
}

/// Capture cards from `arecord -l`.
List<InputDevice> parseArecordList(String text) {
  final re = RegExp(r'^card (\d+): (\S+) \[(.*?)\], device (\d+): (.*?) \[(.*?)\]');
  final out = <InputDevice>[];
  for (final line in text.split('\n')) {
    final m = re.firstMatch(line.trim());
    if (m == null) continue;
    final hw = 'hw:${m[1]},${m[4]}';
    out.add(InputDevice('alsa:$hw', '${m[3]} – ${m[6]} (ALSA $hw)'));
  }
  return out;
}

/// ffmpeg arguments to record [seconds] from [key] to a 44.1 kHz 16-bit WAV.
/// An empty key means the system default (PulseAudio / PipeWire).
///
/// With [interactive] ffmpeg keeps stdin, so the app can end the take early by
/// sending `q` (the WAV is then finalised properly).
List<String> micRecordArgs(String key, String output, double seconds,
    {bool alsaDefault = false, bool interactive = false}) {
  final String fmt;
  final String dev;
  if (key.startsWith('alsa:')) {
    fmt = 'alsa';
    dev = key.substring(5);
  } else if (key.startsWith('pulse:')) {
    fmt = 'pulse';
    dev = key.substring(6);
  } else if (alsaDefault) {
    fmt = 'alsa';
    dev = 'default';
  } else {
    fmt = 'pulse';
    dev = 'default';
  }
  return [
    '-hide_banner', if (!interactive) '-nostdin', '-y', '-loglevel', 'error',
    '-f', fmt, '-i', dev,
    '-t', seconds.toStringAsFixed(2),
    '-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', output,
  ];
}
