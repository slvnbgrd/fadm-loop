import 'dart:math';
import 'package:fadm/core/local_music.dart';
import 'package:fadm/core/pitch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('local folders', () {
    test('FADM output folders are skipped', () {
      expect(isFadmOutput('FADM/fadm-20261205-221642/sample_01.wav'), isTrue);
      expect(isFadmOutput('/home/me/Music/FADM/fadm-20261205-221642/original.wav'), isTrue);
      expect(isFadmOutput('/home/me/Music/FADM/my-own/x.wav'), isFalse);
      expect(isFadmOutput('/home/me/Music/album/x.flac'), isFalse);
    });

    test('audio extensions', () {
      for (final n in ['a.flac', 'b.MP3', 'c.wav', 'd.aiff', 'e.aif', 'f.ogg', 'g.opus',
          'h.m4a', 'i.aac', 'j.wma']) {
        expect(isAudioFile(n), isTrue, reason: n);
      }
      expect(isAudioFile('cover.jpg'), isFalse);
      expect(isAudioFile('list.m3u'), isFalse);
    });
  });

  group('track extract', () {
    test('ffmpeg duration parsing', () {
      expect(parseFfmpegDuration('  Duration: 00:03:21.45, start: 0'), closeTo(201.45, 1e-9));
      expect(parseFfmpegDuration('no duration'), isNull);
    });
    test('random offset avoids first/last 5 s', () {
      final r = Random(3);
      for (var i = 0; i < 500; i++) {
        final o = randomOffset(r, 200, 3);
        expect(o, inInclusiveRange(5, 192));
      }
      expect(randomOffset(r, 2, 3), 0);
      expect(randomOffset(r, null, 3), 0);
      final short = randomOffset(r, 10, 3);
      expect(short, inInclusiveRange(0, 7));
    });
  });

  group('pitch', () {
    test('ratio and semitones', () {
      expect(const PitchShift(12, 0).ratio, closeTo(2.0, 1e-12));
      expect(const PitchShift(-12, 0).ratio, closeTo(0.5, 1e-12));
      expect(const PitchShift(0, 100).ratio, closeTo(pow(2, 1 / 12), 1e-12));
      expect(const PitchShift(1, -23).totalCents, 77);
      expect(const PitchShift(1, -23).semitonesFloat, closeTo(0.77, 1e-12));
      expect(PitchShift.zero.ratio, 1.0);
    });
    test('labels and file suffix', () {
      expect(const PitchShift(1, -23).label, '+1 st −23 ct');
      expect(const PitchShift(0, -23).fileSuffix, '_+0st-23ct');
      expect(const PitchShift(-2, 5).fileSuffix, '_-2st+5ct');
      expect(PitchShift.zero.label, 'Original pitch');
      expect(PitchShift.zero.fileSuffix, '');
    });
    test('clamping', () {
      expect(const PitchShift(12, 0).withSemitones(13).semitones, 12);
      expect(PitchShift.zero.withCents(-150).cents, -100);
    });
    test('ffmpeg and rubberband args keep tempo, 44.1k 16-bit', () {
      final a = pitchArgs('in.wav', 'out.wav', const PitchShift(0, 100));
      final af = a[a.indexOf('-af') + 1];
      expect(af, startsWith('rubberband=pitch=1.059463'));
      expect(af, isNot(contains('tempo')));
      expect(a, containsAllInOrder(['-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', 'out.wav']));
      expect(rubberbandPitchCliArgs('i.wav', 'o.wav', const PitchShift(-1, -50)),
          ['-q', '-p', '-1.5000', 'i.wav', 'o.wav']);
    });
  });
}
