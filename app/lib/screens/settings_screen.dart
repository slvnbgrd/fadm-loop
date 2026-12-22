import 'package:flutter/material.dart';
import '../core/pipeline_logic.dart';
import '../core/mic_input.dart';
import '../core/radios.dart';
import '../core/open_url.dart';
import '../core/strings.dart';
import '../services/local_sources.dart';
import '../services/mic_recorder.dart';
import '../services/settings_store.dart';

class SettingsScreen extends StatefulWidget {
  final SettingsStore settings;
  const SettingsScreen({super.key, required this.settings});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  SettingsStore get s => widget.settings;
  late Future<List<InputDevice>> _devices = MicRecorder.listDevices();

  Future<void> _pickInput(String key, String label) async {
    await s.setInputSource(key, label);
    setState(() {});
  }

  /// "From the mic": built-in / default input plus any external input found
  /// (USB sound card, line in, headset...).
  List<Widget> _inputSection(ThemeData theme) {
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Row(children: [
          Expanded(
            child: Text('🎙️  Input source',
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
          ),
          IconButton(
            tooltip: 'Look for inputs again',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() => _devices = MicRecorder.listDevices()),
          ),
        ]),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text('Used by “From the mic”. Choose the built-in microphone, or a '
            'line in / external sound card when one is plugged in.'),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Text(micLengthTitle, style: theme.textTheme.titleMedium),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
        child: Text(micLengthHelp, style: theme.textTheme.bodySmall),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Wrap(spacing: 8, runSpacing: 4, children: [
          for (final sec in micLengthChoices)
            ChoiceChip(
              label: Text(micLengthLabel(sec)),
              selected: s.micSeconds == sec,
              onSelected: (_) async {
                await s.setMicSeconds(sec);
                setState(() {});
              },
            ),
        ]),
      ),
      FutureBuilder<List<InputDevice>>(
        future: _devices,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()));
          }
          final list = snap.data ?? [];
          final chosen = s.inputSource;
          final missing = chosen.isNotEmpty && !list.any((d) => d.key == chosen);
          return RadioGroup<String>(
            groupValue: missing ? '' : chosen,
            onChanged: (k) {
              final d = list.where((d) => d.key == k);
              _pickInput(k ?? '', d.isEmpty ? '' : d.first.label);
            },
            child: Column(children: [
              if (missing)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.info_outline),
                  title: Text('“${s.inputSourceLabel}” is not connected: '
                      'using ${MicRecorder.defaultLabel.toLowerCase()}.'),
                ),
              RadioListTile<String>(
                dense: true,
                value: '',
                title: Text(MicRecorder.defaultLabel),
              ),
              for (final d in list)
                RadioListTile<String>(dense: true, value: d.key, title: Text(d.label)),
              if (list.isEmpty)
                const ListTile(
                  dense: true,
                  leading: Icon(Icons.usb),
                  title: Text('No external input detected'),
                ),
            ]),
          );
        },
      ),
    ];
  }

  Future<void> _addRadio(Mood mood) async {
    final name = TextEditingController();
    final url = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // a stray tap outside must not lose what was typed
      builder: (ctx) => AlertDialog(
        title: Text('Add a ${mood.label} radio'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: name,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          TextField(
            controller: url,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            decoration: const InputDecoration(
                labelText: 'Stream URL', hintText: 'https://…/stream.mp3'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
        ],
      ),
    );
    final u = url.text.trim();
    if (ok != true || u.isEmpty) return;
    final uri = Uri.tryParse(u);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('The URL must start with http:// or https://')));
      }
      return;
    }
    final list = s.extraRadios(mood.id)
      ..add(RadioStation(name.text.trim().isEmpty ? uri.host : name.text.trim(), u));
    await s.setExtraRadios(mood.id, list);
    setState(() {});
  }

  Future<void> _remove(Mood mood, int i) async {
    final list = s.extraRadios(mood.id)..removeAt(i);
    await s.setExtraRadios(mood.id, list);
    setState(() {});
  }

  Future<void> _choose(Mood mood, String? url) async {
    await s.setPreferredRadioUrl(mood.id, url);
    setState(() {});
  }

  Future<void> _addSource(Future<LocalSource?> Function() pick) async {
    try {
      final src = await pick();
      if (src == null) return;
      final list = s.localSources;
      if (list.any((x) => x.ref == src.ref)) return;
      await s.setLocalSources([...list, src]);
      setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not add it: $e')));
      }
    }
  }

  Future<void> _removeSource(int i) async {
    final list = s.localSources..removeAt(i);
    await s.setLocalSources(list);
    setState(() {});
  }

  List<Widget> _localSection(ThemeData theme) {
    final list = s.localSources;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text('📂  From the files',
            style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text('Your own music: add a folder (sub-folders included). '
            'FLAC, MP3, WAV, AIFF, OGG, Opus, M4A/AAC, WMA.'),
      ),
      if (list.isEmpty)
        const ListTile(
          dense: true,
          leading: Icon(Icons.info_outline),
          title: Text('Nothing added yet'),
        ),
      for (var i = 0; i < list.length; i++)
        ListTile(
          dense: true,
          leading: Icon(list[i].kind == LocalSourceKind.folder
              ? Icons.folder_outlined
              : Icons.queue_music),
          title: Text(list[i].label),
          subtitle: Text(
              list[i].ref.startsWith('content://')
                  ? (list[i].kind == LocalSourceKind.folder ? 'Folder' : 'Playlist')
                  : list[i].ref,
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
          trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Remove',
              onPressed: () => _removeSource(i)),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
          TextButton.icon(
            onPressed: () => _addSource(LocalSources.pickFolder),
            icon: const Icon(Icons.create_new_folder_outlined),
            label: const Text('Add a folder'),
          ),
        ]),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final range = clampStretchRange(s.stretchMin, s.stretchMax);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            title: const Text('Plays per sample'),
            subtitle: Text('Each sample is played ${s.repeatCount} times'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                  icon: const Icon(Icons.remove),
                  onPressed: () async {
                    await s.setRepeatCount(s.repeatCount - 1);
                    setState(() {});
                  }),
              Text('${s.repeatCount}', style: const TextStyle(fontSize: 18)),
              IconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () async {
                    await s.setRepeatCount(s.repeatCount + 1);
                    setState(() {});
                  }),
            ]),
          ),
          SwitchListTile(
            title: const Text('Keep the original recording'),
            subtitle: const Text('Pre-checked on the final screen'),
            value: s.keepOriginal,
            onChanged: (v) async {
              await s.setKeepOriginal(v);
              setState(() {});
            },
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text('Slowdown',
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text('How much slower than the radio, without changing the pitch.'),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(stretchRangeLabel(range.$1, range.$2),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall
                    ?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
          ),
          RangeSlider(
            values: RangeValues(range.$1, range.$2),
            min: stretchBoundMin,
            max: stretchBoundMax,
            divisions: ((stretchBoundMax - stretchBoundMin) / stretchStep).round(),
            labels: RangeLabels(
                'x${range.$1.toStringAsFixed(2)}', 'x${range.$2.toStringAsFixed(2)}'),
            onChanged: (v) async {
              await s.setStretchRange(v.start, v.end);
              setState(() {});
            },
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [Text('x1.00'), Text('x4.00')],
            ),
          ),
          if (range.$1 != defaultStretchMin || range.$2 != defaultStretchMax)
            Align(
              alignment: Alignment.center,
              child: TextButton(
                onPressed: () async {
                  await s.setStretchRange(defaultStretchMin, defaultStretchMax);
                  setState(() {});
                },
                child: const Text('Reset to x1.25 – x3.25'),
              ),
            ),
          const Divider(),
          ..._localSection(theme),
          const Divider(),
          ..._inputSection(theme),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Radios per style',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Pick one radio, or leave Random to let the app choose.'),
          ),
          for (final m in moods) _moodTile(m),
          // A bit hidden: extra space, then a small low-contrast line only.
          const SizedBox(height: 56),
          Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.onSurface.withValues(alpha: 0.38),
                  textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => openExternalUrl(fadmMeaningUrl),
                child: const Text(fadmMeaningLabel),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _moodTile(Mood m) {
    final extra = s.extraRadios(m.id);
    final chosen = s.preferredRadio(m)?.url;
    final isRandom = chosen == null;
    return ExpansionTile(
      title: Text('${m.emoji}  ${m.label}'),
      subtitle: Text(isRandom
          ? 'Random  •  ${m.radios.length} built-in + ${extra.length}/$maxExtraRadiosPerMood yours'
          : 'Locked on ${s.preferredRadio(m)!.name}'),
      children: [
        RadioGroup<String?>(
          groupValue: chosen,
          onChanged: (url) => _choose(m, url),
          child: Column(children: [
            const RadioListTile<String?>(
              dense: true,
              value: null,
              title: Text('Random'),
              subtitle: Text('A radio of this style, picked at random'),
            ),
            for (final r in m.radios)
              RadioListTile<String?>(
                dense: true,
                value: r.url,
                title: Text(r.name),
                subtitle: Text(r.url, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            for (var i = 0; i < extra.length; i++)
              RadioListTile<String?>(
                dense: true,
                value: extra[i].url,
                title: Text(extra[i].name),
                subtitle: Text(extra[i].url, maxLines: 1, overflow: TextOverflow.ellipsis),
                secondary: IconButton(
                    icon: const Icon(Icons.delete_outline), onPressed: () => _remove(m, i)),
              ),
          ]),
        ),
        if (extra.length < maxExtraRadiosPerMood)
          TextButton.icon(
            onPressed: () => _addRadio(m),
            icon: const Icon(Icons.add),
            label: const Text('Add a radio'),
          ),
      ],
    );
  }
}
