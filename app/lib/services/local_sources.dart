// Sources of the "From the files" style: music folders.
// Linux: plain paths. Android: Storage Access Framework URIs (content://…)
// with persisted permissions; tracks are copied to the cache before ffmpeg.
// Playlist entries saved by 1.2.0 are ignored (see SettingsStore).
import 'dart:io';
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/services.dart';
import '../core/local_music.dart';

enum LocalSourceKind { folder, playlist }

class LocalSource {
  final LocalSourceKind kind;
  /// Plain path (Linux) or SAF URI (Android).
  final String ref;
  final String label;
  const LocalSource(this.kind, this.ref, this.label);

  Map<String, String> toJson() => {'kind': kind.name, 'ref': ref, 'label': label};
  factory LocalSource.fromJson(Map<String, dynamic> j) => LocalSource(
      j['kind'] == 'playlist' ? LocalSourceKind.playlist : LocalSourceKind.folder,
      j['ref'] as String? ?? '',
      j['label'] as String? ?? '');
}

/// One playable item.
class Track {
  /// Plain path, content:// URI, or http(s) URL.
  final String ref;
  final String name;
  bool get isUrl => isStreamUrl(ref);
  bool get isContentUri => ref.startsWith('content://');
  const Track(this.ref, this.name);
  @override
  String toString() => 'Track($name)';
}

class LocalSources {
  static const _channel = MethodChannel('fadm/native');

  static String _baseName(String p) {
    final s = p.replaceAll('\\', '/');
    final i = s.lastIndexOf('/');
    return i >= 0 ? s.substring(i + 1) : s;
  }

  /// Opens the system folder picker. Null if cancelled.
  static Future<LocalSource?> pickFolder() async {
    if (Platform.isAndroid) {
      final r = await _channel.invokeMapMethod<String, String>('pickFolder');
      if (r == null) return null;
      return LocalSource(LocalSourceKind.folder, r['uri']!, r['name'] ?? 'Folder');
    }
    final dir = await fs.getDirectoryPath(confirmButtonText: 'Use this folder');
    if (dir == null) return null;
    return LocalSource(LocalSourceKind.folder, dir, _baseName(dir));
  }

  /// Lists every playable track in [sources] (folders only). Unreadable
  /// sources are skipped and reported in [warnings].
  static Future<List<Track>> scan(List<LocalSource> sources, List<String> warnings) async {
    final tracks = <Track>[];
    final seen = <String>{};
    void add(Track t) {
      if (seen.add(t.ref)) tracks.add(t);
    }

    for (final s in sources.where((s) => s.kind == LocalSourceKind.folder)) {
      try {
        if (Platform.isAndroid) {
          final list = await _channel.invokeListMethod<Map>('listTree', {'uri': s.ref}) ?? [];
          for (final m in list) {
            final name = '${m['name']}';
            if (!isAudioFile(name) || isFadmOutput('${m['rel']}')) continue;
            add(Track('${m['uri']}', name));
          }
        } else {
          final dir = Directory(s.ref);
          await for (final e in dir
              .list(recursive: true, followLinks: false)
              .handleError((Object _) {})) {
            if (e is! File || !isAudioFile(e.path) || isFadmOutput(e.path)) continue;
            add(Track(e.path, _baseName(e.path)));
          }
        }
      } catch (e) {
        warnings.add('${s.label}: $e');
      }
    }
    return tracks;
  }

  /// Returns a plain file path ffmpeg can read (Android: copy to [cacheDir]).
  static Future<String> localPath(Track t, String cacheDir, int n) async {
    if (!t.isContentUri) return t.ref;
    final ext = extensionOf(t.name);
    final dest = '$cacheDir/track_$n${ext.isEmpty ? '' : '.$ext'}';
    await _channel.invokeMethod<void>('copyToCache', {'uri': t.ref, 'dest': dest});
    return dest;
  }
}
