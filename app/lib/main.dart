// FADM Loop — turns live web radio into slowed-down beat loops.
// Copyright (C) 2026  — GPL-3.0-or-later, see LICENSE.
import 'package:flutter/material.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'screens/home_screen.dart';
import 'services/settings_store.dart';

/// Mid-body blue of the stylised Porta 02 MKII deck
/// (`anim-preview/render_porta02.py` BODY_MID; sampled deck is ~#4B6F8F).
const portaBlue = Color(0xFF52769A);

/// White on [portaBlue] is 4.75:1, enough for button labels and slider thumbs.
ColorScheme portaScheme(Brightness brightness) {
  return ColorScheme.fromSeed(seedColor: portaBlue, brightness: brightness)
      .copyWith(primary: portaBlue, onPrimary: const Color(0xFFFFFFFF));
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Linux/Windows playback backend for just_audio (libmpv). No-op on Android,
  // which uses just_audio's native ExoPlayer implementation.
  JustAudioMediaKit.ensureInitialized();
  JustAudioMediaKit.title = 'FADM Loop';
  final settings = await SettingsStore.load();
  runApp(FadmApp(settings: settings));
}

class FadmApp extends StatelessWidget {
  final SettingsStore settings;
  const FadmApp({super.key, required this.settings});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FADM Loop',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: portaScheme(Brightness.light), useMaterial3: true),
      darkTheme: ThemeData(colorScheme: portaScheme(Brightness.dark), useMaterial3: true),
      // Always dark, as in 1.3.0; both schemes share the same Porta primary.
      themeMode: ThemeMode.dark,
      home: HomeScreen(settings: settings),
    );
  }
}
