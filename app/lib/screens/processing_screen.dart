import 'dart:async';
import 'package:flutter/material.dart';
import '../core/local_music.dart';
import '../core/mic_input.dart';
import '../core/radios.dart';
import '../core/strings.dart';
import '../services/local_sources.dart';
import '../services/mic_recorder.dart';
import '../services/generator.dart';
import '../services/settings_store.dart';
import 'playback_screen.dart';
import 'porta_scene.dart';

class ProcessingScreen extends StatefulWidget {
  final SettingsStore settings;
  final Mood mood;
  final int count;
  const ProcessingScreen(
      {super.key, required this.settings, required this.mood, required this.count});
  @override
  State<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends State<ProcessingScreen> {
  final _gen = Generator();
  late RadioStation _radio;
  int _current = 0;
  String _step = 'Tuning in…';
  String? _error;
  bool _cancelled = false;
  final _tried = <String>{};
  String? _fallbackNotice;
  bool _usedPreferred = false;

  RadioStation? get _preferred => widget.settings.preferredRadio(widget.mood);

  RadioStation _pick({RadioStation? avoid}) {
    var all = widget.settings.allRadios(widget.mood);
    final preferred = _preferred;
    if (preferred != null &&
        _tried.isEmpty &&
        avoid == null &&
        !_tried.contains(preferred.url)) {
      _usedPreferred = true;
      return preferred;
    }
    final fresh = all
        .where((r) => !_tried.contains(r.url) && (avoid == null || r.url != avoid.url))
        .toList();
    if (fresh.isNotEmpty) return _gen.pickRadio(fresh);
    if (avoid != null && all.length > 1) {
      all = all.where((r) => r.url != avoid.url).toList();
    }
    return _gen.pickRadio(all);
  }

  bool get _isLocal => widget.mood.id == localMoodId;
  bool get _isMic => widget.mood.id == micMoodId;

  // "From the mic": the single recording in progress, and the Stop button's signal.
  bool _recording = false;
  Completer<void>? _stopRec;
  Duration _recLength = Duration.zero;
  int _recToken = 0;

  /// "From the mic": permission, then record each take and run the pipeline.
  Future<void> _runMic() async {
    try {
      setState(() => _step = 'Opening the input…');
      final perm = await MicRecorder.ensurePermission();
      if (!mounted || _cancelled) return;
      if (perm != MicPermission.granted) {
        setState(() => _error = perm == MicPermission.blocked
            ? 'Microphone access is blocked. Allow it for FADM Loop in the '
                'system settings (Apps > FADM Loop > Permissions), then try again.'
            : 'FADM Loop needs the microphone permission to record. '
                'Nothing is recorded until you allow it.');
        return;
      }
      _stopRec = Completer<void>();
      final res = await _gen.runMic(widget.settings.inputSource, widget.count,
          widget.settings.micSeconds, (c, t, step) {
        if (mounted) {
          setState(() {
            _current = c;
            _step = step;
          });
        }
      },
          cancelled: () => _cancelled,
          stop: _stopRec!.future,
          onRecord: (on, len) {
            if (!mounted) return;
            setState(() {
              _recording = on;
              _recLength = len;
              _recToken++;
            });
          },
          stretchMin: widget.settings.stretchMin,
          stretchMax: widget.settings.stretchMax);
      if (!mounted || _cancelled) return;
      if (res.samples.isEmpty) {
        await res.dir.delete(recursive: true).catchError((_) => res.dir);
        setState(() => _error = 'No sample could be made from the recording.\n'
            'Check the input source in Settings and the signal level '
            '(the recording needs a clear beat).\n${res.warnings.take(3).join('\n')}');
        return;
      }
      Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => PlaybackScreen(settings: widget.settings, session: res)));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  void initState() {
    super.initState();
    if (_isMic) {
      _radio = const RadioStation('From the mic', '');
      _runMic();
    } else if (_isLocal) {
      _radio = const RadioStation('Your music', '');
      _runLocal();
    } else {
      _radio = _pick();
      _run();
    }
  }

  /// "From the files": scan folders, then the same pipeline.
  Future<void> _runLocal() async {
    try {
      setState(() => _step = 'Looking through your music…');
      final warnings = <String>[];
      final tracks = await LocalSources.scan(widget.settings.localSources, warnings);
      if (!mounted || _cancelled) return;
      if (tracks.isEmpty) {
        setState(() => _error = 'No audio file found in your folders.\n'
            '${warnings.take(3).join('\n')}');
        return;
      }
      final res = await _gen.runLocal(tracks, widget.count, (c, t, step) {
        if (mounted) {
          setState(() {
            _current = c;
            _step = step;
          });
        }
      },
          cancelled: () => _cancelled,
          stretchMin: widget.settings.stretchMin,
          stretchMax: widget.settings.stretchMax);
      res.warnings.insertAll(0, warnings);
      if (!mounted || _cancelled) return;
      if (res.samples.isEmpty) {
        await res.original;
        await res.dir.delete(recursive: true).catchError((_) => res.dir);
        setState(() => _error = 'No sample could be made from your music.\n'
            '${res.warnings.take(3).join('\n')}');
        return;
      }
      Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => PlaybackScreen(settings: widget.settings, session: res)));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _retry() {
    if (_isMic) {
      setState(() {
        _error = null;
        _current = 0;
      });
      _runMic();
      return;
    }
    if (_isLocal) {
      setState(() {
        _error = null;
        _current = 0;
      });
      _runLocal();
      return;
    }
    final previous = _radio.name;
    setState(() {
      _error = null;
      _current = 0;
      _step = 'Tuning in…';
      _radio = _pick(avoid: _radio);
      if (_usedPreferred) {
        _fallbackNotice =
            '$previous didn’t work. Trying ${_radio.name} instead.';
        _step = _fallbackNotice!;
      }
    });
    _run();
  }

  Future<void> _run() async {
    try {
      final res = await _gen.run(_radio, widget.count, (c, t, step) {
        if (mounted) {
          setState(() {
            _current = c;
            // Keep the fallback notice visible; put the step under it.
            _step = _fallbackNotice == null ? step : _fallbackNotice!;
          });
        }
      },
          cancelled: () => _cancelled,
          stretchMin: widget.settings.stretchMin,
          stretchMax: widget.settings.stretchMax);
      if (!mounted || _cancelled) return;
      if (res.samples.isEmpty) {
        _tried.add(_radio.url);
        res.stopOriginal();
        await res.original;
        await res.dir.delete(recursive: true).catchError((_) => res.dir);
        final untried = widget.settings
            .allRadios(widget.mood)
            .where((r) => !_tried.contains(r.url));
        if (_tried.length < 3 && untried.isNotEmpty && mounted) {
          _retry();
          return;
        }
        setState(() => _error = 'No sample could be made from ${_radio.name}.\n'
            '${res.warnings.take(3).join('\n')}');
        return;
      }
      res.fallbackNotice = _fallbackNotice;
      Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => PlaybackScreen(settings: widget.settings, session: res)));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        _cancelled = true;
        final s = _stopRec;
        if (s != null && !s.isCompleted) s.complete(); // end a running recording now
      },
      child: Scaffold(
        appBar: AppBar(title: Text('${widget.mood.emoji}  ${widget.mood.label}')),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: Column(children: [
              Text(_isMic ? '🎙️  Live from your input' : _isLocal ? '📂  Your music' : 'On air: ${_radio.name}',
                  textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
              if (_fallbackNotice != null) ...[
                const SizedBox(height: 8),
                Text(_fallbackNotice!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.tertiary)),
              ],
              const SizedBox(height: 12),
              if (_error == null) ...[
                // The recorder scales uniformly into whatever room is left.
                const Expanded(child: Center(child: PortaScene())),
                const SizedBox(height: 12),
                Text(
                    _isMic && _recording
                        ? micRecordingHeadline
                        : 'Sample ${_current.clamp(1, widget.count)}/${widget.count}',
                    style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(_fallbackNotice == null ? _step : 'Working with ${_radio.name}…',
                    style: theme.textTheme.bodyLarge, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                if (_recording) ...[
                  RecIndicator(key: ValueKey(_recToken), length: _recLength),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      final s = _stopRec;
                      if (s != null && !s.isCompleted) s.complete();
                    },
                    icon: const Icon(Icons.stop),
                    label: const Text(micStopLabel),
                  ),
                ] else
                LinearProgressIndicator(
                    value: widget.count == 0
                        ? null
                        : (_current - 0.5).clamp(0, widget.count) / widget.count),
              ] else
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(_isMic ? Icons.mic_off : _isLocal ? Icons.folder_off : Icons.radio, size: 64),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 20),
                        FilledButton(
                            onPressed: _retry,
                            child: Text(_isLocal || _isMic ? 'Try again' : 'Try another radio')),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}


/// Recording indicator for "From the mic": blinking red REC dot and a
/// countdown of the take.
class RecIndicator extends StatefulWidget {
  final Duration length;
  const RecIndicator({super.key, required this.length});
  @override
  State<RecIndicator> createState() => _RecIndicatorState();
}

class _RecIndicatorState extends State<RecIndicator> {
  final _start = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = DateTime.now().difference(_start);
    final total = widget.length.inMilliseconds;
    final left = ((total - elapsed.inMilliseconds) / 1000).clamp(0, total / 1000);
    final blink = (elapsed.inMilliseconds ~/ 400).isEven;
    const red = Color(0xFFE43A32);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
              shape: BoxShape.circle, color: blink ? red : red.withValues(alpha: 0.25)),
        ),
        const SizedBox(width: 10),
        Text('REC  ${total >= 60000 ? formatCountdown(left.toDouble()) : '${left.toStringAsFixed(1)} s'}',
            style: const TextStyle(
                color: red,
                fontWeight: FontWeight.bold,
                fontSize: 18,
                fontFeatures: [FontFeature.tabularFigures()])),
      ]),
      const SizedBox(height: 8),
      LinearProgressIndicator(
          color: red,
          value: total == 0 ? null : (elapsed.inMilliseconds / total).clamp(0.0, 1.0)),
    ]);
  }
}
