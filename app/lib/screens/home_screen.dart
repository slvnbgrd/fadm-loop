import 'package:flutter/material.dart';
import '../core/local_music.dart';
import '../core/mic_input.dart';
import '../core/pipeline_logic.dart';
import '../core/radios.dart';
import '../core/strings.dart';
import '../services/mic_recorder.dart';
import '../services/settings_store.dart';
import 'processing_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  final SettingsStore settings;
  const HomeScreen({super.key, required this.settings});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _moodId = moods.first.id;
  double _count = 12;

  bool get _localWithoutSources =>
      _moodId == localMoodId && widget.settings.localSources.isEmpty;

  Future<void> _openSettings() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => SettingsScreen(settings: widget.settings)));
    if (mounted) setState(() {}); // sources may have changed
  }

  void _generate() {
    final mood = moodById(_moodId);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProcessingScreen(
          settings: widget.settings, mood: mood, count: _count.round()),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final n = _count.round();
    return Scaffold(
      appBar: AppBar(
        title: const Text('FADM Loop'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: _openSettings,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(homePrompt,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 24),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                for (final m in allMoods)
                  ChoiceChip(
                    label: Text('${m.emoji}  ${m.label}',
                        style: const TextStyle(fontSize: 18)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    selected: _moodId == m.id,
                    onSelected: (_) => setState(() => _moodId = m.id),
                  ),
              ],
            ),
            if (_moodId == localMoodId) ...[
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    Text(
                        _localWithoutSources
                            ? 'Samples from your own music. Add a music folder in Settings first.'
                            : 'Samples from your own music: '
                                '${widget.settings.localSources.length} folder(s).',
                        textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _openSettings,
                      icon: const Icon(Icons.folder_open),
                      label: Text(_localWithoutSources
                          ? 'Add a folder'
                          : 'Manage folders'),
                    ),
                  ]),
                ),
              ),
            ],
            if (_moodId == micMoodId) ...[
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    Text(
                        'One recording of ${micLengthLabel(widget.settings.micSeconds)} from '
                        '${widget.settings.inputSourceLabel.isEmpty ? MicRecorder.defaultLabel : widget.settings.inputSourceLabel}, '
                        'then ${_count.round()} sample${_count.round() == 1 ? '' : 's'} '
                        'cut out of it. Play your instrument or a source into the input; '
                        'you can stop earlier.',
                        textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _openSettings,
                      icon: const Icon(Icons.mic),
                      label: const Text('Mic settings'),
                    ),
                  ]),
                ),
              ),
            ],
            const SizedBox(height: 36),
            Text('How many samples?',
                textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('$n  —  ${samplesLabel(n)}',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium
                    ?.copyWith(color: theme.colorScheme.primary)),
            Slider(
              value: _count,
              min: 1,
              max: 20,
              divisions: 19,
              label: '$n',
              onChanged: (v) => setState(() => _count = v),
            ),
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [Text('1  I feel lucky'), Text('I feel greedy  20')],
            ),
            const SizedBox(height: 36),
            FilledButton.icon(
              onPressed: _localWithoutSources ? null : _generate,
              icon: const Icon(Icons.auto_awesome),
              label: const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('Generate', style: TextStyle(fontSize: 20)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
