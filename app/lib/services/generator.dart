// Orchestrates one session: record the 60 s original in parallel, then for
// each sample: capture 3 s -> stretch (rubberband) -> keep 9 s -> beats
// (aubiotrack) -> cut first beat .. random beat.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:path_provider/path_provider.dart';
import '../core/pipeline_logic.dart';
import '../core/radios.dart';
import '../core/local_music.dart';
import '../core/mic_input.dart';
import '../core/strings.dart';
import 'local_sources.dart';
import 'mic_recorder.dart';
import 'native_tools.dart';
import 'stream_capture.dart';

class Sample {
  final int index;
  final String path;
  final double factor;
  final LoopCut cut;
  final int beatCount;
  /// Track name for the "From the files" style (null for radios).
  final String? origin;
  Sample(this.index, this.path, this.factor, this.cut, this.beatCount, {this.origin});
  String get label =>
      'x${factor.toStringAsFixed(2)} slower  •  ${cut.duration.toStringAsFixed(1)} s loop';
}

class SessionResult {
  final Directory dir;
  final RadioStation radio;
  final List<Sample> samples;
  /// Completes when the 60 s original is recorded and decoded (null on failure).
  final Future<String?> original;
  final List<String> warnings;
  final Completer<void> _stopOriginal;
  /// Set when the user's chosen radio failed and another one of the style was used.
  String? fallbackNotice;
  /// "From the mic": the original is the whole recording (any length).
  bool isMic = false;
  SessionResult(this.dir, this.radio, this.samples, this.original, this.warnings,
      this._stopOriginal, {this.fallbackNotice});

  /// Stops the 60 s recording early (used by Discard, so nobody waits).
  void stopOriginal() {
    if (!_stopOriginal.isCompleted) _stopOriginal.complete();
  }
}

typedef Progress = void Function(int current, int total, String step);

class Generator {
  final Random rnd;
  Generator([Random? rnd]) : rnd = rnd ?? Random();

  RadioStation pickRadio(List<RadioStation> radios) => radios[rnd.nextInt(radios.length)];

  Future<SessionResult> run(RadioStation radio, int count, Progress onProgress,
      {bool Function()? cancelled,
      double stretchMin = defaultStretchMin,
      double stretchMax = defaultStretchMax}) async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/${sessionFolderName(DateTime.now())}');
    await dir.create(recursive: true);
    final warnings = <String>[];
    final backend = await NativeTools.stretchBackend();
    if (backend == StretchBackend.atempo) {
      warnings.add('rubberband not available, used atempo');
    }

    // Original recording, in parallel (like `sox ... trim 0 60 &`).
    final origRaw = File('${dir.path}/original.raw');
    final stopOriginal = Completer<void>();
    final originalFuture = captureStream(radio.url, origRaw,
            const Duration(seconds: originalSeconds), stop: stopOriginal.future)
        .catchError((Object e) {
      warnings.add('original: $e');
      return 0;
    });

    final samples = <Sample>[];
    var failedCaptures = 0;
    for (var i = 1; i <= count; i++) {
      if (cancelled?.call() ?? false) break;
      // Radio unreachable from the start: give up early so another radio is tried.
      if (samples.isEmpty && failedCaptures >= 2) break;
      onProgress(i, count, recordingSourceStep);
      final raw = File('${dir.path}/cap_$i.raw');
      int bytes;
      try {
        bytes = await captureStream(radio.url, raw,
            Duration(milliseconds: (captureSeconds * 1000).round()));
      } catch (e) {
        warnings.add('sample $i: $e');
        failedCaptures++;
        continue;
      }
      if (bytes < minCaptureBytes) {
        warnings.add('sample $i skipped (only $bytes bytes)');
        failedCaptures++;
        continue;
      }
      try {
        final sample = await _processCapture(raw.path, dir.path, i, count, samples.length + 1,
            backend, stretchMin, stretchMax, warnings, onProgress);
        if (sample != null) samples.add(sample);
      } finally {
        if (await raw.exists()) await raw.delete();
      }
    }

    Future<String?> finishOriginal() async {
      String? originalPath;
      final origBytes = await originalFuture;
      if (origBytes >= minCaptureBytes) {
        try {
          originalPath = '${dir.path}/original.wav';
          await NativeTools.ffmpeg(decodeArgs(origRaw.path, originalPath));
        } catch (e) {
          warnings.add('original decode failed: $e');
          originalPath = null;
        }
      }
      if (await origRaw.exists()) await origRaw.delete();
      return originalPath;
    }

    return SessionResult(dir, radio, samples, finishOriginal(), warnings, stopOriginal);
  }

  /// Stretch -> keep 9 s -> beats -> cut, for one captured extract.
  /// Returns null when the extract is dropped (loop rule) or fails.
  Future<Sample?> _processCapture(String raw, String dir, int i, int count, int index,
      StretchBackend backend, double stretchMin, double stretchMax, List<String> warnings,
      Progress onProgress, {String? origin}) async {
    final stretched = '$dir/stretched_$i.wav';
    try {
      final factor = randomStretchFactor(rnd, min: stretchMin, max: stretchMax);
      onProgress(i, count, 'Slowing down x${factor.toStringAsFixed(2)}…');
      await NativeTools.stretch(raw, stretched, factor, backend);
      onProgress(i, count, 'Finding the beat…');
      final beats = parseBeats(await NativeTools.aubiotrack(aubioArgs(stretched)));
      final cut = chooseCut(beats, rnd);
      if (cut == null) {
        warnings.add('sample $i dropped: no beat at least 1 s after the first beat');
        return null;
      }
      final out = '$dir/sample_${i.toString().padLeft(2, '0')}.wav';
      await NativeTools.ffmpeg(cutArgs(stretched, out, cut));
      return Sample(index, out, factor, cut, beats.length, origin: origin);
    } catch (e) {
      warnings.add('sample $i failed: $e');
      return null;
    } finally {
      try {
        final f = File(stretched);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  /// "From the files": samples from the user's own tracks (and http
  /// streams found in playlists). Same pipeline as the radios; the 60 s
  /// original is an excerpt of the first track used.
  Future<SessionResult> runLocal(List<Track> tracks, int count, Progress onProgress,
      {bool Function()? cancelled,
      double stretchMin = defaultStretchMin,
      double stretchMax = defaultStretchMax}) async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/${sessionFolderName(DateTime.now())}');
    await dir.create(recursive: true);
    final cache = Directory('${dir.path}/tracks');
    await cache.create();
    final warnings = <String>[];
    final backend = await NativeTools.stretchBackend();
    if (backend == StretchBackend.atempo) {
      warnings.add('rubberband not available, used atempo');
    }
    final local = <String, String>{}; // track ref -> readable path
    Track? firstTrack;
    String? firstPath;
    double firstOffset = 0;
    final samples = <Sample>[];
    var failures = 0;
    for (var i = 1; i <= count; i++) {
      if (cancelled?.call() ?? false) break;
      if (samples.isEmpty && failures >= 6) break;
      final t = tracks[rnd.nextInt(tracks.length)];
      final raw = '${dir.path}/cap_$i.wav';
      try {
        if (t.isUrl) {
          onProgress(i, count, recordingSourceStep);
          final rawStream = File('${dir.path}/cap_$i.raw');
          final bytes = await captureStream(t.ref, rawStream,
              Duration(milliseconds: (captureSeconds * 1000).round()));
          if (bytes < minCaptureBytes) {
            warnings.add('sample $i skipped: ${t.name} (only $bytes bytes)');
            failures++;
            if (await rawStream.exists()) await rawStream.delete();
            continue;
          }
          await rawStream.rename(raw);
          firstTrack ??= t;
        } else {
          onProgress(i, count, recordingSourceStep);
          final path = local[t.ref] ??=
              await LocalSources.localPath(t, cache.path, local.length + 1);
          final dur = await NativeTools.probeDuration(path);
          final offset = randomOffset(rnd, dur, captureSeconds);
          await NativeTools.ffmpeg(extractArgs(path, raw, offset, captureSeconds));
          if (firstTrack == null) {
            firstTrack = t;
            firstPath = path;
            // Original: 60 s around the first extract, inside the track.
            final d = dur ?? 0;
            firstOffset = d > originalSeconds
                ? (offset - 10).clamp(0, d - originalSeconds).toDouble()
                : 0;
          }
        }
        final s = await _processCapture(raw, dir.path, i, count, samples.length + 1,
            backend, stretchMin, stretchMax, warnings, onProgress, origin: t.name);
        if (s != null) {
          samples.add(s);
        } else {
          failures++;
        }
      } catch (e) {
        warnings.add('sample $i (${t.name}) failed: $e');
        failures++;
      } finally {
        final f = File(raw);
        if (await f.exists()) await f.delete();
      }
    }

    final stop = Completer<void>();
    Future<String?> original() async {
      final out = '${dir.path}/original.wav';
      try {
        if (firstTrack == null) return null;
        if (firstPath != null) {
          await NativeTools.ffmpeg(
              extractArgs(firstPath, out, firstOffset, originalSeconds.toDouble()));
          return out;
        }
        // First source was a stream: record 60 s like for the radios.
        final rawOrig = File('${dir.path}/original.raw');
        final bytes = await captureStream(firstTrack.ref, rawOrig,
            const Duration(seconds: originalSeconds), stop: stop.future);
        if (bytes < minCaptureBytes) return null;
        await NativeTools.ffmpeg(decodeArgs(rawOrig.path, out));
        await rawOrig.delete();
        return out;
      } catch (e) {
        warnings.add('original failed: $e');
        return null;
      } finally {
        // Copies of Android tracks are not needed any more.
        try {
          await cache.delete(recursive: true);
        } catch (_) {}
      }
    }

    final name = firstTrack == null ? 'Your music' : 'Your music (${firstTrack.name})';
    return SessionResult(dir, RadioStation(name, ''), samples, original(), warnings, stop);
  }

  /// "From the mic": ONE recording of up to [seconds] from the chosen input
  /// ([stop] ends it early), then the radio path: [count] extracts of
  /// captureSeconds at random positions of that recording, each slowed down,
  /// cut to 9 s, beat-tracked and loop-cut. The recording itself is the
  /// "original" (kept as original.wav).
  /// [onRecord] tells the UI when the recording starts (with its length) and ends.
  Future<SessionResult> runMic(String inputSource, int count, int seconds,
      Progress onProgress,
      {bool Function()? cancelled,
      Future<void>? stop,
      void Function(bool recording, Duration length)? onRecord,
      double stretchMin = defaultStretchMin,
      double stretchMax = defaultStretchMax}) async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/${sessionFolderName(DateTime.now())}');
    await dir.create(recursive: true);
    final warnings = <String>[];
    final backend = await NativeTools.stretchBackend();
    if (backend == StretchBackend.atempo) {
      warnings.add('rubberband not available, used atempo');
    }
    final stopCompleter = Completer<void>();
    SessionResult result(List<Sample> samples, String? original) {
      final res = SessionResult(dir, const RadioStation('From the mic', ''), samples,
          Future.value(original), warnings, stopCompleter);
      res.isMic = true;
      return res;
    }

    // 1. Lead-in, then the single recording.
    onProgress(1, count, micGetReadyStep);
    await Future<void>.delayed(const Duration(seconds: micLeadInSeconds));
    if (cancelled?.call() ?? false) return result([], null);
    final take = '${dir.path}/original.wav';
    onProgress(1, count, recordingSourceStep);
    onRecord?.call(true, Duration(seconds: seconds));
    try {
      final note = await MicRecorder.record(inputSource, take, seconds.toDouble(), stop: stop);
      if (note != null) warnings.add(note);
    } catch (e) {
      warnings.add('recording failed: $e');
    } finally {
      onRecord?.call(false, Duration.zero);
    }
    if (cancelled?.call() ?? false) return result([], null);
    final dur = await NativeTools.probeDuration(take);
    if (dur == null || dur < micMinSeconds) {
      warnings.add('the recording is too short (${(dur ?? 0).toStringAsFixed(1)} s)');
      return result([], null);
    }

    // 2. Cut extracts at random positions, then the usual pipeline.
    final offsets = micExtractOffsets(rnd, dur, captureSeconds, count);
    final samples = <Sample>[];
    var failures = 0;
    for (var i = 1; i <= count; i++) {
      if (cancelled?.call() ?? false) break;
      if (samples.isEmpty && failures >= 6) break;
      final raw = '${dir.path}/cap_$i.wav';
      try {
        onProgress(i, count, 'Cutting a sample…');
        await NativeTools.ffmpeg(extractArgs(take, raw, offsets[i - 1], captureSeconds));
        final s = await _processCapture(raw, dir.path, i, count, samples.length + 1,
            backend, stretchMin, stretchMax, warnings, onProgress, origin: 'Microphone');
        if (s != null) {
          samples.add(s);
        } else {
          failures++;
        }
      } catch (e) {
        warnings.add('sample $i failed: $e');
        failures++;
      } finally {
        final f = File(raw);
        if (await f.exists()) await f.delete();
      }
    }
    return result(samples, take);
  }
}
