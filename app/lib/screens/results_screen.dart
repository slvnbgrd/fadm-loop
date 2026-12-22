import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import '../core/strings.dart';
import 'package:just_audio/just_audio.dart';
import '../core/pitch.dart';
import '../services/generator.dart';
import '../services/native_tools.dart';
import '../services/settings_store.dart';
import 'pitch_control.dart';

/// Pick the samples to keep, optionally re-pitch them to jam along; Save copies
/// them (pitch applied) to Music/FADM/fadm-YYYYMMDD-HHMMSS, everything else is
/// deleted.
class ResultsScreen extends StatefulWidget {
  final SettingsStore settings;
  final SessionResult session;
  const ResultsScreen({super.key, required this.settings, required this.session});
  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen> {
  final _player = AudioPlayer();
  late final List<bool> _keep = List.filled(widget.session.samples.length, true);
  late final List<PitchShift> _pitch =
      List.filled(widget.session.samples.length, PitchShift.zero);
  final _rendered = <String, String>{}; // "index|totalCents" -> pitched file
  final _inflight = <String, Future<String>>{}; // same key, one render at a time
  final _renderChain = <int, Future<void>>{}; // serialize renders of one sample
  final _rendering = <int>{};
  final _renderJobs = <int, int>{}; // in-flight pitch jobs per sample (spinner)
  int _playGen = 0; // bumps on every play/stop; stale loads must not win
  final _timers = <int, Timer>{};
  final _pitchOpen = <int>{}; // samples whose pitch section is expanded
  late bool _keepOriginal = widget.settings.keepOriginal;
  String? _originalPath;
  String? _playing; // 's<index>' or 'orig'
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.session.original.then((p) {
      if (mounted) setState(() => _originalPath = p);
    });
    _player.processingStateStream.listen((st) {
      if (st == ProcessingState.completed && mounted) setState(() => _playing = null);
    });
  }

  @override
  void dispose() {
    for (final t in _timers.values) {
      t.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  /// File to play/save for sample [i]: the original loop, or its pitched
  /// version (rendered with rubberband, tempo unchanged, cached).
  void _jobStart(int i) {
    _renderJobs[i] = (_renderJobs[i] ?? 0) + 1;
    _rendering.add(i);
  }

  void _jobEnd(int i) {
    final n = (_renderJobs[i] ?? 1) - 1;
    if (n <= 0) {
      _renderJobs.remove(i);
      _rendering.remove(i);
    } else {
      _renderJobs[i] = n;
    }
  }

  /// Returns the file for the pitch currently stored for sample [i], and that pitch.
  Future<(String, PitchShift)> _pathFor(int i) async {
    final s = widget.session.samples[i];
    final p = _pitch[i];
    if (p.isZero) return (s.path, p);
    final key = '$i|${p.totalCents}';
    final cached = _rendered[key];
    if (cached != null && await File(cached).exists()) return (cached, p);
    final pending = _inflight[key];
    if (pending != null) return (await pending, p);
    final fut = _renderPitched(i, s.path, p, key);
    _inflight[key] = fut;
    try {
      return (await fut, p);
    } finally {
      if (identical(_inflight[key], fut)) _inflight.remove(key);
    }
  }

  /// One rubberband job at a time per sample, written to a unique temp file
  /// then renamed, so two taps cannot corrupt the same pitched WAV.
  Future<String> _renderPitched(int i, String src, PitchShift p, String key) {
    final prev = _renderChain[i] ?? Future<void>.value();
    final done = prev.catchError((_) {}).then((_) async {
      final cached = _rendered[key];
      if (cached != null && await File(cached).exists()) return cached;
      final out = '${widget.session.dir.path}/pitched_${i + 1}_${p.totalCents}.wav';
      final tmp = '$out.${DateTime.now().microsecondsSinceEpoch}.part.wav';
      try {
        await NativeTools.pitchShift(src, tmp, p);
        await File(tmp).rename(out);
      } catch (e) {
        try {
          final f = File(tmp);
          if (await f.exists()) await f.delete();
        } catch (_) {}
        rethrow;
      }
      _rendered[key] = out;
      return out;
    });
    _renderChain[i] = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// Loads [path] and loops it. A newer play/stop bumps [_playGen]; if this
  /// call is stale by the time the source is loaded, it does not start playback
  /// (just_audio also throws PlayerInterruptedException when loads overlap).
  /// [gen] is claimed when the user asks to play or change pitch, not here,
  /// so a slow older render cannot bump the generation and override a newer one.
  Future<void> _play(String key, String path, int gen) async {
    if (gen != _playGen) return;
    if (mounted) setState(() => _playing = key);
    try {
      await _player.stop();
      if (gen != _playGen) return;
      await _player.setAudioSource(AudioSource.file(path));
      if (gen != _playGen) return;
      await _player.setLoopMode(LoopMode.one);
      if (gen != _playGen) return;
      // Android just_audio completes the play() future only when playback
      // ends, is paused or stopped. With LoopMode.one that never happens, so
      // awaiting it kept the pitch spinner on for the whole loop. Start
      // playback without waiting; the source is already loaded.
      unawaited(_player.play().catchError((Object e) {
        if (e is! PlayerInterruptedException) {
          debugPrint('playback failed: $e');
        }
      }));
    } on PlayerInterruptedException {
      // A newer play/stop replaced this load (common on Android/ExoPlayer).
    }
  }

  Future<void> _stopPlayback() async {
    _playGen++;
    await _player.stop();
    if (mounted) setState(() => _playing = null);
  }

  Future<void> _toggleSample(int i) async {
    if (_playing == 's$i') {
      await _stopPlayback();
      return;
    }
    final gen = ++_playGen;
    try {
      setState(() => _jobStart(i));
      final (path, used) = await _pathFor(i);
      if (!mounted) return;
      if (_pitch[i] != used || gen != _playGen) return; // superseded
      await _play('s$i', path, gen);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Pitch change failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _jobEnd(i));
    }
  }

  Future<void> _toggleOriginal() async {
    if (_playing == 'orig') {
      await _stopPlayback();
      return;
    }
    final gen = ++_playGen;
    await _play('orig', _originalPath!, gen);
  }

  /// Called when the user lets go of the pitch control: render shortly after,
  /// then play the sample with its new pitch so the change is heard.
  void _commitPitch(int i, PitchShift p) {
    setState(() => _pitch[i] = p);
    final gen = ++_playGen; // newer pitch request invalidates older playback loads
    _timers[i]?.cancel();
    _timers[i] = Timer(const Duration(milliseconds: 250), () async {
      if (!mounted || _busy) return;
      try {
        setState(() => _jobStart(i));
        final (path, used) = await _pathFor(i);
        if (!mounted || _busy) return;
        if (_pitch[i] != p || used != p || gen != _playGen) return; // superseded
        await _play('s$i', path, gen);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('Pitch change failed: $e')));
        }
      } finally {
        if (mounted) setState(() => _jobEnd(i));
      }
    });
  }

  Future<void> _deleteSession() async {
    widget.session.stopOriginal();
    try {
      await widget.session.original; // let the recorder finish before deleting
      if (await widget.session.dir.exists()) {
        await widget.session.dir.delete(recursive: true);
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    await _player.stop();
    final folder = widget.session.dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
    String? where;
    var saved = 0;
    try {
      for (var i = 0; i < _keep.length; i++) {
        if (!_keep[i]) continue;
        final (path, _) = await _pathFor(i); // pitch applied
        where = await NativeTools.saveToMusic(path, folder,
            'sample_${(i + 1).toString().padLeft(2, '0')}${_pitch[i].fileSuffix}.wav');
        saved++;
      }
      if (_keepOriginal && _originalPath != null) {
        where = await NativeTools.saveToMusic(_originalPath!, folder, 'original.wav');
        saved++;
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Save failed: $e')));
      }
      return;
    }
    await _deleteSession();
    if (!mounted) return;
    final dir = where == null ? '' : where.substring(0, where.lastIndexOf('/'));
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Saved!'),
        content: Text(saved == 0 ? 'Nothing was kept.' : '$saved file(s) saved in:\n$dir'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _discard() async {
    setState(() => _busy = true);
    await _player.stop();
    await _deleteSession();
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// Just a small chevron under the sample (no label). If the sample has a
  /// pitch change it stays visible as a tiny coloured value next to it.
  Widget _pitchToggle(int i) {
    final theme = Theme.of(context);
    final open = _pitchOpen.contains(i);
    final shifted = !_pitch[i].isZero;
    return Align(
      alignment: Alignment.centerRight,
      child: InkResponse(
        radius: 20,
        onTap: () => setState(() => open ? _pitchOpen.remove(i) : _pitchOpen.add(i)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 22, 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (shifted && !open)
              Padding(
                padding: const EdgeInsets.only(right: 2),
                child: Text(_pitch[i].label,
                    style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
              ),
            Icon(open ? Icons.expand_less : Icons.expand_more,
                size: 22,
                semanticLabel: 'Pitch',
                color: shifted ? theme.colorScheme.primary : theme.hintColor),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final samples = widget.session.samples;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _discard();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Keep which ones?')),
        body: _busy
            ? const Center(child: CircularProgressIndicator())
            : ListView(children: [
                if (widget.session.fallbackNotice != null)
                  ListTile(
                    leading: Icon(Icons.info_outline,
                        color: Theme.of(context).colorScheme.tertiary),
                    title: Text(widget.session.fallbackNotice!),
                  ),
                for (var i = 0; i < samples.length; i++) ...[
                  CheckboxListTile(
                    value: _keep[i],
                    onChanged: (v) => setState(() => _keep[i] = v ?? false),
                    title: Text('Sample ${i + 1}'),
                    subtitle: Text(samples[i].origin == null
                        ? samples[i].label
                        : '${samples[i].label}\n${samples[i].origin}'),
                    isThreeLine: samples[i].origin != null,
                    secondary: IconButton(
                      icon: Icon(_playing == 's$i' ? Icons.stop : Icons.play_arrow),
                      onPressed: () => _toggleSample(i),
                    ),
                  ),
                  _pitchToggle(i),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    alignment: Alignment.topCenter,
                    child: _pitchOpen.contains(i)
                        ? PitchControl(
                            value: _pitch[i],
                            busy: _rendering.contains(i),
                            onChanged: (p) => setState(() => _pitch[i] = p),
                            onCommit: (p) => _commitPitch(i, p),
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                ],
                const Divider(),
                CheckboxListTile(
                  value: _keepOriginal && _originalPath != null,
                  onChanged: _originalPath == null
                      ? null
                      : (v) => setState(() => _keepOriginal = v ?? false),
                  title: Text(widget.session.isMic
                      ? micOriginalTitle
                      : widget.session.radio.url.isEmpty ? 'Original (excerpt)' : 'Original (60 s)'),
                  subtitle: Text(_originalPath == null
                      ? 'Not available (still recording or failed)'
                      : widget.session.radio.name),
                  secondary: IconButton(
                    icon: Icon(_playing == 'orig' ? Icons.stop : Icons.play_arrow),
                    onPressed: _originalPath == null ? null : _toggleOriginal,
                  ),
                ),
                if (widget.session.warnings.isNotEmpty)
                  ExpansionTile(
                    title: Text('${widget.session.warnings.length} note(s)'),
                    children: [
                      for (final w in widget.session.warnings)
                        ListTile(dense: true, title: Text(w)),
                    ],
                  ),
                const SizedBox(height: 80),
              ]),
        bottomNavigationBar: _busy
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _discard,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Discard all'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _save,
                        icon: const Icon(Icons.save_alt),
                        label: const Text('Save checked'),
                      ),
                    ),
                  ]),
                ),
              ),
      ),
    );
  }
}

