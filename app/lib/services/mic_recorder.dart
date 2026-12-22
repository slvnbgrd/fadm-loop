// Records a take from the microphone / line in.
//
// Linux: ffmpeg (-f pulse / -f alsa); sources listed with `pactl` (PulseAudio
// or PipeWire) or `arecord -l`. If neither tool exists, only the system
// default is offered. Android: AudioRecord through the Kotlin channel, with
// the RECORD_AUDIO runtime permission and AudioManager input devices.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import '../core/mic_input.dart';
import '../core/strings.dart';
import 'native_tools.dart';

enum MicPermission { granted, denied, blocked }

class MicRecorder {
  static const _channel = MethodChannel('fadm/native');

  static String get defaultLabel =>
      Platform.isAndroid ? androidDefaultInputLabel : linuxDefaultInputLabel;

  /// Inputs the user can pick, without the default entry.
  static Future<List<InputDevice>> listDevices() async {
    try {
      if (Platform.isAndroid) {
        final l = await _channel.invokeListMethod<Map>('listInputDevices') ?? [];
        return [
          for (final m in l)
            if ('${m['kind']}' != 'builtin')
              InputDevice('android:${m['type']}:${m['name']}', '${m['name']} (${m['kind']})'),
        ];
      }
      final pactl = NativeTools.findInPath('pactl');
      if (pactl != null) {
        final r = await Process.run(pactl, ['list', 'sources']);
        if (r.exitCode == 0) {
          final l = parsePactlSources('${r.stdout}');
          if (l.isNotEmpty) return l;
        }
      }
      final arecord = NativeTools.findInPath('arecord');
      if (arecord != null) {
        final r = await Process.run(arecord, ['-l']);
        if (r.exitCode == 0) return parseArecordList('${r.stdout}');
      }
    } catch (_) {}
    return [];
  }

  /// Android: asks for RECORD_AUDIO when needed (only called for the mic
  /// source). Linux: always granted.
  static Future<MicPermission> ensurePermission() async {
    if (!Platform.isAndroid) return MicPermission.granted;
    final r = await _channel.invokeMethod<String>('micPermission');
    switch (r) {
      case 'granted':
        return MicPermission.granted;
      case 'blocked':
        return MicPermission.blocked;
      default:
        return MicPermission.denied;
    }
  }

  static Future<void> openAppSettings() async {
    if (Platform.isAndroid) await _channel.invokeMethod('openAppSettings');
  }

  /// Records up to [seconds] to a WAV at [out] from the saved input [key]
  /// ('' = default). [stop] ends the take early (the audio so far is kept).
  /// Returns a note when it had to fall back (else null).
  static Future<String?> record(String key, String out, double seconds,
      {Future<void>? stop}) async {
    if (Platform.isAndroid) {
      String? note;
      int? id;
      if (key.isNotEmpty) {
        final l = await _channel.invokeListMethod<Map>('listInputDevices') ?? [];
        for (final m in l) {
          if ('android:${m['type']}:${m['name']}' == key) id = m['id'] as int;
        }
        if (id == null) note = 'The chosen input is gone, used the built-in microphone.';
      }
      stop?.then((_) => _channel.invokeMethod('stopMic').catchError((_) => null));
      await _channel.invokeMethod('recordMic', {'dest': out, 'seconds': seconds, 'deviceId': id});
      return note;
    }
    final ffmpeg = await NativeTools.ffmpegPath();
    var stopped = false;
    stop?.then((_) => stopped = true);

    /// One ffmpeg take. 'q' on stdin makes it finish the file cleanly.
    Future<({int code, String err})> run(List<String> a) async {
      final p = await Process.start(ffmpeg, a);
      final err = p.stderr.transform(utf8.decoder).join();
      p.stdout.drain<void>();
      var sentQ = false;
      stop?.then((_) {
        sentQ = true;
        try {
          p.stdin.write('q');
          p.stdin.flush();
        } catch (_) {}
      });
      if (stopped && !sentQ) {
        try {
          p.stdin.write('q');
        } catch (_) {}
      }
      final code = await p.exitCode
          .timeout(Duration(seconds: seconds.ceil() + 15), onTimeout: () {
        p.kill(ProcessSignal.sigint);
        return p.exitCode.timeout(const Duration(seconds: 5), onTimeout: () {
          p.kill();
          return -1;
        });
      });
      return (code: code, err: await err);
    }

    Future<bool> usable() async {
      final f = File(out);
      return await f.exists() && await f.length() > 44;
    }

    String? note;
    var r = await run(micRecordArgs(key, out, seconds, interactive: true));
    var ok = r.code == 0 || (stopped && await usable());
    if (!ok && key.isNotEmpty) {
      // Chosen source disappeared: default device.
      final r2 = await run(micRecordArgs('', out, seconds, interactive: true));
      if (r2.code == 0 || (stopped && await usable())) {
        r = r2;
        ok = true;
        note = 'The chosen input is gone, used the system default.';
      }
    }
    if (!ok && key.isEmpty) {
      final r3 = await run(micRecordArgs('', out, seconds, alsaDefault: true, interactive: true));
      if (r3.code == 0 || (stopped && await usable())) {
        r = r3;
        ok = true;
      }
    }
    if (!ok) {
      throw ProcessException('ffmpeg', ['record'], r.err.trim(), r.code);
    }
    return note;
  }
}
