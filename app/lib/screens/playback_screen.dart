import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import '../services/generator.dart';
import '../services/settings_store.dart';
import 'results_screen.dart';

/// Side of the square logo on the playback page for a given screen size.
double logoSize(Size screen) =>
    math.min(math.min(screen.width * 0.80, screen.height * 0.45), 440.0).clamp(120.0, 440.0);

/// Plays each sample N times (gapless), with a Skip button, then the original.
class PlaybackScreen extends StatefulWidget {
  final SettingsStore settings;
  final SessionResult session;
  const PlaybackScreen({super.key, required this.settings, required this.session});
  @override
  State<PlaybackScreen> createState() => _PlaybackScreenState();
}

class _PlaybackScreenState extends State<PlaybackScreen> {
  final _player = AudioPlayer();
  int _sample = 0; // index in session.samples; == length means "original"
  int _play = 1;
  bool _waitingOriginal = false;
  bool _finished = false;

  List<Sample> get samples => widget.session.samples;
  int get repeat => widget.settings.repeatCount;

  @override
  void initState() {
    super.initState();
    _player.currentIndexStream.listen((i) {
      if (i != null && mounted) setState(() => _play = i + 1);
    });
    _player.processingStateStream.listen((st) {
      if (st == ProcessingState.completed) _next();
    });
    _playCurrent();
  }

  Future<void> _playCurrent() async {
    if (_sample < samples.length) {
      final src = AudioSource.file(samples[_sample].path);
      await _player.setAudioSources(List.filled(repeat, src));
      _player.play();
    } else {
      if (widget.session.isMic) {
        // The original is the user's whole recording (up to minutes): listen to it
        // from the review screen instead of waiting here.
        _toResults();
        return;
      }
      setState(() => _waitingOriginal = true);
      final orig = await widget.session.original;
      if (!mounted || _finished) return;
      setState(() => _waitingOriginal = false);
      if (orig == null) {
        _toResults();
        return;
      }
      await _player.setAudioSources([AudioSource.file(orig)]);
      _player.play();
    }
  }

  Future<void> _next() async {
    if (_finished) return;
    await _player.stop();
    if (_sample >= samples.length) {
      _toResults();
      return;
    }
    setState(() {
      _sample++;
      _play = 1;
    });
    await _playCurrent();
  }

  void _toResults() {
    if (_finished) return;
    _finished = true;
    _player.stop();
    Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => ResultsScreen(settings: widget.settings, session: widget.session)));
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onOriginal = _sample >= samples.length;
    // Big, responsive logo (the tape in the O of LooP must be readable):
    // ~80% of the width, capped at 45% of the height and at 440 logical px.
    final screen = MediaQuery.sizeOf(context);
    final logo = logoSize(screen);
    return Scaffold(
      // Pure black so the logo's #000 square blends with no visible edge.
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
          title: Text(widget.session.radio.url.isEmpty
              ? widget.session.radio.name
              : 'On air: ${widget.session.radio.name}')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (widget.session.fallbackNotice != null) ...[
                Text(widget.session.fallbackNotice!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.tertiary)),
                const SizedBox(height: 16),
              ],
              // No ClipRRect, border or shadow: the PNG is a sharp #000 square
              // and the page behind it is the same colour, so no contour shows.
              Image.asset(
                'assets/branding/fadm-loop-logo.png',
                width: logo,
                height: logo,
                filterQuality: FilterQuality.medium,
              ),
              const SizedBox(height: 20),
              if (!onOriginal) ...[
                Text('Sample ${_sample + 1}/${samples.length}',
                    style: theme.textTheme.headlineMedium),
                const SizedBox(height: 8),
                Text('Play $_play/$repeat', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(samples[_sample].label, textAlign: TextAlign.center),
              ] else ...[
                Text('The original', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 8),
                Text(_waitingOriginal
                    ? 'Still recording the original…'
                    : widget.session.radio.url.isEmpty
                        ? 'An excerpt of ${widget.session.radio.name}'
                        : '60 s of ${widget.session.radio.name}'),
                if (_waitingOriginal)
                  const Padding(
                      padding: EdgeInsets.all(12), child: CircularProgressIndicator()),
              ],
              const SizedBox(height: 32),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                FilledButton.icon(
                  onPressed: _next,
                  icon: const Icon(Icons.skip_next),
                  label: const Text('Skip'),
                ),
                const SizedBox(width: 16),
                OutlinedButton(onPressed: _toResults, child: const Text('Go to the end')),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
