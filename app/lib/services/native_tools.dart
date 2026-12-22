// Runs the audio tools used by the pipeline.
//
// Android: the bundled native tools (FFmpeg with librubberband, aubiotrack)
// ship inside the APK as lib*.so executables in the native library directory,
// which Android allows to execute. Saving uses MediaStore through a Kotlin
// MethodChannel.
//
// Linux desktop: the system tools installed by apt are used, like the
// original bash script: `ffmpeg`, `rubberband` (rubberband-cli) and
// `aubiotrack` (aubio-tools). Saving copies files to ~/Music/FADM/.
import 'dart:io';
import 'package:flutter/services.dart';
import '../core/local_music.dart';
import '../core/pipeline_logic.dart';
import '../core/pitch.dart';

/// Which tool slows the audio down (pitch kept).
enum StretchBackend { ffmpegRubberband, rubberbandCli, atempo }

class NativeTools {
  static const _channel = MethodChannel('fadm/native');
  static String? _libDir;

  static bool get isLinux => Platform.isLinux;

  static Future<String> libDir() async =>
      _libDir ??= await _channel.invokeMethod<String>('nativeLibDir') ?? '';

  /// Looks for [name] in PATH. Returns null if not found.
  static String? findInPath(String name) {
    final path = Platform.environment['PATH'] ?? '/usr/local/bin:/usr/bin:/bin';
    for (final dir in path.split(':')) {
      if (dir.isEmpty) continue;
      final f = File('$dir/$name');
      if (f.existsSync()) return f.path;
    }
    return null;
  }

  static Future<String> ffmpegPath() async {
    if (isLinux) return findInPath('ffmpeg') ?? 'ffmpeg';
    return '${await libDir()}/libffmpeg.so';
  }

  static Future<String> aubioPath() async {
    if (isLinux) return findInPath('aubiotrack') ?? 'aubiotrack';
    return '${await libDir()}/libaubiotrack.so';
  }

  static String? rubberbandCliPath() => isLinux ? findInPath('rubberband') : null;

  static Future<ProcessResult> ffmpeg(List<String> args) async {
    final r = await Process.run(await ffmpegPath(), args);
    if (r.exitCode != 0) {
      throw ProcessException('ffmpeg', args, '${r.stderr}', r.exitCode);
    }
    return r;
  }

  static Future<String> aubiotrack(List<String> args) async {
    final r = await Process.run(await aubioPath(), args);
    if (r.exitCode != 0) {
      throw ProcessException('aubiotrack', args, '${r.stderr}', r.exitCode);
    }
    return '${r.stdout}';
  }

  static Future<bool>? _ffmpegRb;
  /// True when the ffmpeg build has the rubberband filter.
  static Future<bool> hasFfmpegRubberband() => _ffmpegRb ??= () async {
        try {
          final r = await Process.run(await ffmpegPath(), ['-hide_banner', '-filters']);
          return '${r.stdout}'.contains('rubberband');
        } catch (_) {
          return false;
        }
      }();

  /// Linux: rubberband CLI first (same as the script), then ffmpeg's
  /// rubberband filter, then atempo. Android: ffmpeg rubberband filter, else
  /// atempo (unchanged behaviour).
  static Future<StretchBackend> stretchBackend() async {
    if (isLinux && rubberbandCliPath() != null) return StretchBackend.rubberbandCli;
    if (await hasFfmpegRubberband()) return StretchBackend.ffmpegRubberband;
    return StretchBackend.atempo;
  }

  /// Names of required tools that are missing (Linux only; empty on Android).
  static List<String> missingTools() {
    if (!isLinux) return [];
    return [
      if (findInPath('ffmpeg') == null) 'ffmpeg',
      if (findInPath('aubiotrack') == null) 'aubiotrack (aubio-tools)',
    ];
  }

  /// Decode the captured stream, slow it down by [factor] keeping the pitch,
  /// keep the first 9 s, output WAV 44.1 kHz 16-bit stereo.
  static Future<void> stretch(String input, String output, double factor,
      StretchBackend backend) async {
    if (backend != StretchBackend.rubberbandCli) {
      await ffmpeg(stretchArgs(input, output, factor,
          useRubberband: backend == StretchBackend.ffmpegRubberband));
      return;
    }
    // rubberband CLI: decode to WAV first, stretch, then keep the first 9 s.
    final decoded = '$output.decode.wav';
    final stretched = '$output.rb.wav';
    try {
      await ffmpeg(decodeToWavArgs(input, decoded));
      final args = rubberbandCliArgs(decoded, stretched, factor);
      final r = await Process.run(rubberbandCliPath()!, args);
      if (r.exitCode != 0) {
        throw ProcessException('rubberband', args, '${r.stderr}', r.exitCode);
      }
      await ffmpeg(trimStartArgs(stretched, output, keepSeconds));
    } finally {
      for (final p in [decoded, stretched]) {
        try {
          final f = File(p);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  /// Track duration in seconds from `ffmpeg -i` (no ffprobe on Android).
  static Future<double?> probeDuration(String path) async {
    try {
      final r = await Process.run(await ffmpegPath(), ['-hide_banner', '-nostdin', '-i', path]);
      return parseFfmpegDuration('${r.stderr}');
    } catch (_) {
      return null;
    }
  }

  /// Pitch-shifts [input] (tempo unchanged) into [output], WAV 44.1 kHz 16-bit.
  /// Linux: rubberband CLI (-p semitones) when installed, else ffmpeg's
  /// rubberband filter. Android: ffmpeg rubberband filter (pitch=ratio).
  static Future<void> pitchShift(String input, String output, PitchShift p) async {
    final cli = rubberbandCliPath();
    if (cli == null) {
      await ffmpeg(pitchArgs(input, output, p));
      return;
    }
    final tmp = '$output.rb.wav';
    try {
      final args = rubberbandPitchCliArgs(input, tmp, p);
      final r = await Process.run(cli, args);
      if (r.exitCode != 0) {
        throw ProcessException('rubberband', args, '${r.stderr}', r.exitCode);
      }
      await ffmpeg(decodeToWavArgs(tmp, output));
    } finally {
      try {
        final f = File(tmp);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  /// Copies [src] into Music/FADM/[folder]/[name].
  /// Android: MediaStore on Android 10+, app Music folder on 7-9.
  /// Linux: ~/Music/FADM/[folder]/[name] (XDG_MUSIC_DIR if set).
  /// Returns a human readable location.
  static Future<String> saveToMusic(String src, String folder, String name) async {
    if (isLinux) {
      final dir = Directory('${await linuxMusicDir()}/FADM/$folder');
      await dir.create(recursive: true);
      final dst = '${dir.path}/$name';
      await File(src).copy(dst);
      return dst;
    }
    return await _channel.invokeMethod<String>(
            'saveToMusic', {'src': src, 'folder': folder, 'name': name}) ??
        '';
  }

  /// Linux music folder: $XDG_MUSIC_DIR, else user-dirs.dirs, else ~/Music.
  static Future<String> linuxMusicDir() async {
    final env = Platform.environment;
    final xdg = env['XDG_MUSIC_DIR'];
    if (xdg != null && xdg.trim().isNotEmpty) return _expandHome(xdg.trim());
    final home = env['HOME'] ?? '';
    final configHome = (env['XDG_CONFIG_HOME']?.isNotEmpty ?? false)
        ? env['XDG_CONFIG_HOME']!
        : '$home/.config';
    try {
      final f = File('$configHome/user-dirs.dirs');
      if (await f.exists()) {
        final m = RegExp(r'^\s*XDG_MUSIC_DIR\s*=\s*"?([^"\n]*)"?\s*$', multiLine: true)
            .firstMatch(await f.readAsString());
        final v = m?.group(1)?.trim();
        if (v != null && v.isNotEmpty) return _expandHome(v);
      }
    } catch (_) {}
    return '$home/Music';
  }

  static String _expandHome(String p) {
    final home = Platform.environment['HOME'] ?? '';
    if (p == r'$HOME' || p == '~') return home;
    if (p.startsWith(r'$HOME/')) return home + p.substring(5);
    if (p.startsWith('~/')) return home + p.substring(1);
    return p;
  }
}
