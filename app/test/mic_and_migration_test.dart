import 'dart:math';
import 'package:flutter/painting.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fadm/core/mic_input.dart';
import 'package:fadm/core/radios.dart';
import 'package:fadm/core/strings.dart';
import 'package:fadm/core/pipeline_logic.dart';
import 'package:fadm/screens/playback_screen.dart' show logoSize;
import 'package:fadm/services/settings_store.dart';

void main() {
  test('pactl sources: monitors excluded, descriptions used', () {
    const out = '''Source #0
\tState: SUSPENDED
\tName: alsa_output.pci.analog-stereo.monitor
\tDescription: Monitor of Built-in Audio
Source #1
\tState: RUNNING
\tName: alsa_input.usb-Focusrite.analog-stereo
\tDescription: Scarlett Solo Analog Stereo
''';
    final l = parsePactlSources(out);
    expect(l.length, 1);
    expect(l.first.key, 'pulse:alsa_input.usb-Focusrite.analog-stereo');
    expect(l.first.label, 'Scarlett Solo Analog Stereo');
  });

  test('arecord -l and ffmpeg args', () {
    const out = 'card 1: PCH [HDA Intel PCH], device 0: ALC3246 Analog [ALC3246 Analog]';
    final l = parseArecordList(out);
    expect(l.single.key, 'alsa:hw:1,0');
    final a = micRecordArgs('alsa:hw:1,0', 'o.wav', 3);
    expect(a, containsAllInOrder(['-f', 'alsa', '-i', 'hw:1,0', '-t', '3.00']));
    expect(micRecordArgs('', 'o.wav', 3), containsAllInOrder(['-f', 'pulse', '-i', 'default']));
    expect(micRecordArgs('pulse:x', 'o.wav', 3), containsAllInOrder(['-f', 'pulse', '-i', 'x']));
    expect(micRecordArgs('', 'o.wav', 3, alsaDefault: true),
        containsAllInOrder(['-f', 'alsa', '-i', 'default']));
  });

  test('jazzy + smoothjazz settings migrate to jazz (deduped)', () async {
    SharedPreferences.setMockInitialValues({
      'flutter.extra_radios_jazzy':
          '[{"name":"Mine","url":"http://a/x"},{"name":"dup","url":"https://icecast.radiofrance.fr/fipjazz-midfi.mp3"}]',
      'flutter.extra_radios_smoothjazz': '[{"name":"Mine2","url":"http://a/x"},{"name":"B","url":"http://b/y"}]',
      'flutter.preferred_radio_smoothjazz': 'https://101smoothjazz.cdnstream1.com/b22139_128mp3',
    });
    final s = await SettingsStore.load();
    expect(s.extraRadios('jazz').map((r) => r.url), ['http://a/x', 'http://b/y']);
    expect(s.preferredRadio(moodById('jazz'))?.name, '101 Smooth Jazz');
    expect(s.prefs.getString('extra_radios_jazzy'), isNull);
    expect(s.prefs.getString('preferred_radio_smoothjazz'), isNull);
  });

  test('"From the files" keeps the old id and storage key', () async {
    expect(localMood.label, 'From the files');
    expect(localMood.id, 'local');
    SharedPreferences.setMockInitialValues({
      'flutter.local_sources': '[{"path":"/home/x/Music"}]',
    });
    final s = await SettingsStore.load();
    expect(s.prefs.getString('local_sources'), isNotNull);
  });

  test('home prompt constant', () {
    expect(micMood.label, 'From the mic');
    expect(homePrompt, contains('feeding the tape'));
  });

  test('capture status is the same for every source', () {
    expect(recordingSourceStep, 'Recording the source…');
    expect(androidDefaultInputLabel, 'Built-in microphone');
    expect(linuxDefaultInputLabel, 'System default');
  });

  test('ffmpeg mic args: interactive keeps stdin for the q stop', () {
    expect(micRecordArgs('', 'o.wav', 60), contains('-nostdin'));
    final a = micRecordArgs('pulse:x', 'o.wav', 60, interactive: true);
    expect(a, isNot(contains('-nostdin')));
    expect(a, containsAllInOrder(['-t', '60.00']));
  });

  test('mic recording length: choices, labels, default and sanitising', () {
    expect(micLengthChoices, [30, 60, 120, 180, 300]);
    expect(defaultMicSeconds, 60);
    expect(micLengthLabel(30), '30 s');
    expect(micLengthLabel(60), '1 min');
    expect(micLengthLabel(300), '5 min');
    expect(sanitizeMicSeconds(null), 60);
    expect(sanitizeMicSeconds(45), 60);
    expect(sanitizeMicSeconds(180), 180);
  });

  test('countdown format', () {
    expect(formatCountdown(300), '5:00');
    expect(formatCountdown(59.2), '1:00');
    expect(formatCountdown(61), '1:01');
    expect(formatCountdown(0.2), '0:01');
    expect(formatCountdown(0), '0:00');
    expect(formatCountdown(-3), '0:00');
  });

  test('settings: mic length defaults to 1 min and persists', () async {
    SharedPreferences.setMockInitialValues({});
    var s = await SettingsStore.load();
    expect(s.micSeconds, 60);
    await s.setMicSeconds(120);
    expect(s.micSeconds, 120);
    SharedPreferences.setMockInitialValues({'flutter.mic_seconds': 7});
    s = await SettingsStore.load();
    expect(s.micSeconds, 60); // junk value falls back
  });

  test('extract offsets: in range, spread out on a long recording', () {
    final rnd = Random(1);
    for (var round = 0; round < 50; round++) {
      final offs = micExtractOffsets(rnd, 60, captureSeconds, 12);
      expect(offs.length, 12);
      for (final o in offs) {
        expect(o, inInclusiveRange(1.0, 60 - captureSeconds - 1.0));
      }
    }
    // 5 samples in 5 min: never overlapping (each needs captureSeconds)
    final offs = micExtractOffsets(rnd, 300, captureSeconds, 5)..sort();
    for (var i = 1; i < offs.length; i++) {
      expect(offs[i] - offs[i - 1], greaterThanOrEqualTo(captureSeconds));
    }
  });

  test('extract offsets: short recordings still work', () {
    final rnd = Random(2);
    // barely longer than one extract: always offset 0
    expect(micExtractOffsets(rnd, 3.0, captureSeconds, 3), [0.0, 0.0, 0.0]);
    // 5 s: offsets within [0, 2]
    for (final o in micExtractOffsets(rnd, 5.0, captureSeconds, 20)) {
      expect(o, inInclusiveRange(0.0, 2.0));
    }
    expect(micMinSeconds, greaterThan(captureSeconds));
  });

  test('playback logo: ~80% of the width, capped at 45% height and 440 px', () {
    expect(logoSize(const Size(400, 900)), 320); // phone: 80% of the width
    expect(logoSize(const Size(400, 500)), 225); // short screen: 45% of the height
    expect(logoSize(const Size(1200, 1000)), 440); // desktop: absolute cap
    expect(logoSize(const Size(150, 300)), closeTo(120, 0.001)); // tiny: floor
    for (final w in [320.0, 360.0, 411.0, 600.0, 900.0]) {
      for (final h in [480.0, 640.0, 800.0, 1000.0]) {
        final s = logoSize(Size(w, h));
        expect(s, lessThanOrEqualTo(w * 0.80 + 1e-9).or(lessThanOrEqualTo(120)));
        expect(s, lessThanOrEqualTo(440));
      }
    }
  });
  test('FADM meaning footer: label only, and the FatCat URL', () {
    expect(fadmMeaningLabel, 'FADM origins');
    expect(fadmMeaningUrl,
        'https://store.fatcat.online/release/355693-dorine-muraille-mani');
    expect(fadmMeaningLabel.toLowerCase().contains('dorine'), isFalse);
  });

}

extension on Matcher {
  Matcher or(Matcher other) => anyOf(this, other);
}
