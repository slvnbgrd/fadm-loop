import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/mic_input.dart';
import '../core/pipeline_logic.dart';
import '../core/radios.dart';
import 'local_sources.dart';

class SettingsStore {
  static const _repeatKey = 'repeat_count';
  static const _keepOriginalKey = 'keep_original';
  static const _stretchMinKey = 'stretch_min';
  static const _stretchMaxKey = 'stretch_max';
  static const _localSourcesKey = 'local_sources';
  static const _inputKey = 'input_source';
  static const _inputLabelKey = 'input_source_label';
  static const _micSecondsKey = 'mic_seconds';
  static String _extraKey(String moodId) => 'extra_radios_$moodId';
  static String _preferredKey(String moodId) => 'preferred_radio_$moodId';

  final SharedPreferences prefs;
  SettingsStore(this.prefs);

  static Future<SettingsStore> load() async {
    final s = SettingsStore(await SharedPreferences.getInstance());
    await s._forgetPlaylists();
    await s._migrateJazz();
    return s;
  }

  /// 1.2.1+: drop leftover .m3u sources saved by 1.2.0, without crashing.
  Future<void> _forgetPlaylists() async {
    final all = _readLocalSources();
    final folders = all.where((s) => s.kind != LocalSourceKind.playlist).toList();
    if (folders.length != all.length) await setLocalSources(folders);
  }

  /// 1.4.0: "Smooth Jazz" merged into "Jazz" (ex "Jazzy"). Carries over the
  /// user's extra radios (deduped) and a locked radio, without crashing.
  Future<void> _migrateJazz() async {
    final extras = <RadioStation>[];
    final seen = <String>{...moodById('jazz').radios.map((r) => r.url)};
    String? preferred;
    var touched = false;
    for (final old in legacyMoodIds.keys) {
      final raw = prefs.getString(_extraKey(old));
      if (raw != null) {
        touched = true;
        try {
          for (final e in jsonDecode(raw) as List) {
            final r = RadioStation.fromJson(e as Map<String, dynamic>);
            if (r.url.isNotEmpty && seen.add(r.url)) extras.add(r);
          }
        } catch (_) {}
        await prefs.remove(_extraKey(old));
      }
      final pref = prefs.getString(_preferredKey(old));
      if (pref != null) {
        touched = true;
        preferred ??= pref;
        await prefs.remove(_preferredKey(old));
      }
    }
    if (!touched) return;
    final existing = extraRadios('jazz');
    for (final r in existing) {
      seen.add(r.url);
    }
    final all = [...existing, ...extras].take(maxExtraRadiosPerMood).toList();
    await prefs.setString(_extraKey('jazz'), jsonEncode(all.map((r) => r.toJson()).toList()));
    if (preferred != null && prefs.getString(_preferredKey('jazz')) == null) {
      final urls = [...moodById('jazz').radios, ...all].map((r) => r.url);
      if (urls.contains(preferred)) await prefs.setString(_preferredKey('jazz'), preferred);
    }
  }

  int get repeatCount => prefs.getInt(_repeatKey) ?? 5;
  Future<void> setRepeatCount(int v) => prefs.setInt(_repeatKey, v.clamp(1, 20));

  bool get keepOriginal => prefs.getBool(_keepOriginalKey) ?? true;
  Future<void> setKeepOriginal(bool v) => prefs.setBool(_keepOriginalKey, v);

  double get stretchMin =>
      prefs.getDouble(_stretchMinKey) ?? defaultStretchMin;
  double get stretchMax =>
      prefs.getDouble(_stretchMaxKey) ?? defaultStretchMax;

  Future<void> setStretchRange(double min, double max) async {
    final r = clampStretchRange(min, max);
    await prefs.setDouble(_stretchMinKey, r.$1);
    await prefs.setDouble(_stretchMaxKey, r.$2);
  }

  List<RadioStation> extraRadios(String moodId) {
    final raw = prefs.getString(_extraKey(moodId));
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => RadioStation.fromJson(e as Map<String, dynamic>))
          .where((r) => r.url.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> setExtraRadios(String moodId, List<RadioStation> radios) async {
    await prefs.setString(
        _extraKey(moodId),
        jsonEncode(radios.take(maxExtraRadiosPerMood).map((r) => r.toJson()).toList()));
    // If the chosen user radio was just deleted, go back to Random.
    final mood = moodById(moodId);
    final urls = [...mood.radios, ...radios].map((r) => r.url);
    if (resolvedPreferredUrl(preferredRadioUrl(moodId), urls) == null) {
      await setPreferredRadioUrl(moodId, null);
    }
  }

  /// Predefined + user radios for a mood (used for the random pick).
  List<RadioStation> allRadios(Mood mood) => [...mood.radios, ...extraRadios(mood.id)];

  /// Raw stored preference: null means Random.
  String? preferredRadioUrl(String moodId) {
    final v = prefs.getString(_preferredKey(moodId));
    if (v == null || v.isEmpty) return null;
    return v;
  }

  Future<void> setPreferredRadioUrl(String moodId, String? url) async {
    if (url == null || url.isEmpty) {
      await prefs.remove(_preferredKey(moodId));
    } else {
      await prefs.setString(_preferredKey(moodId), url);
    }
  }

  /// The chosen radio if it is still in the list; otherwise null (Random).
  RadioStation? preferredRadio(Mood mood) {
    final url = resolvedPreferredUrl(
        preferredRadioUrl(mood.id), allRadios(mood).map((r) => r.url));
    if (url == null) return null;
    return allRadios(mood).firstWhere((r) => r.url == url);
  }

  /// Music folders of the "From the files" style (playlists are ignored).
  List<LocalSource> get localSources =>
      _readLocalSources().where((s) => s.kind != LocalSourceKind.playlist).toList();

  List<LocalSource> _readLocalSources() {
    final raw = prefs.getString(_localSourcesKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => LocalSource.fromJson(e as Map<String, dynamic>))
          .where((s) => s.ref.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> setLocalSources(List<LocalSource> list) {
    final saved = list.where((s) => s.kind != LocalSourceKind.playlist).toList();
    return prefs.setString(
        _localSourcesKey, jsonEncode(saved.map((s) => s.toJson()).toList()));
  }

  /// Chosen audio input for "From the mic" ('' = system default / built-in).
  String get inputSource => prefs.getString(_inputKey) ?? '';
  String get inputSourceLabel => prefs.getString(_inputLabelKey) ?? '';

  /// Length of the single "From the mic" recording, in seconds (default 1 min).
  int get micSeconds => sanitizeMicSeconds(prefs.getInt(_micSecondsKey));
  Future<void> setMicSeconds(int s) => prefs.setInt(_micSecondsKey, sanitizeMicSeconds(s));

  Future<void> setInputSource(String key, String label) async {
    await prefs.setString(_inputKey, key);
    await prefs.setString(_inputLabelKey, label);
  }
}
