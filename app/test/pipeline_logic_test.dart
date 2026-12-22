import 'dart:math';
import 'package:fadm/core/pipeline_logic.dart';
import 'package:fadm/core/radios.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('default stretch factor stays within 1.25..3.25', () {
    final rnd = Random(42);
    for (var i = 0; i < 10000; i++) {
      final f = randomStretchFactor(rnd);
      expect(f, greaterThanOrEqualTo(1.25));
      expect(f, lessThan(3.25));
    }
  });

  test('custom stretch range is respected', () {
    final rnd = Random(7);
    for (var i = 0; i < 5000; i++) {
      final f = randomStretchFactor(rnd, min: 2.0, max: 2.5);
      expect(f, greaterThanOrEqualTo(2.0));
      expect(f, lessThan(2.5));
    }
  });

  test('equal min and max always returns that value', () {
    final rnd = Random(1);
    for (var i = 0; i < 100; i++) {
      expect(randomStretchFactor(rnd, min: 1.8, max: 1.8), 1.8);
    }
  });

  test('clampStretchRange snaps, clamps and swaps', () {
    expect(clampStretchRange(1.26, 3.24), (1.25, 3.25));
    expect(clampStretchRange(3.25, 1.25), (1.25, 3.25));
    expect(clampStretchRange(0.5, 5.0), (1.0, 4.0));
    expect(clampStretchRange(2.03, 2.03), (2.05, 2.05));
  });

  test('stretchRangeLabel', () {
    expect(stretchRangeLabel(1.25, 3.25), 'x1.25 – x3.25');
    expect(stretchRangeLabel(2, 2), 'x2.00 – x2.00');
  });

  test('resolvedPreferredUrl falls back to Random when the radio is gone', () {
    const urls = ['http://a', 'http://b'];
    expect(resolvedPreferredUrl('http://a', urls), 'http://a');
    expect(resolvedPreferredUrl('http://gone', urls), isNull);
    expect(resolvedPreferredUrl(null, urls), isNull);
    expect(resolvedPreferredUrl('', urls), isNull);
  });

  test('parseBeats reads aubiotrack output', () {
    const out = '1.652041\n2.167596\n\n3.127528\nAUBIO noise\n';
    expect(parseBeats(out), [1.652041, 2.167596, 3.127528]);
  });

  test('chooseCut goes from first beat to a later beat', () {
    final beats = [1.0, 1.5, 2.0, 2.5, 3.0, 9.5]; // >= 1 s loops only
    for (var s = 0; s < 200; s++) {
      final c = chooseCut(beats, Random(s))!;
      expect(c.start, 1.0);
      expect([2.0, 2.5, 3.0], contains(c.end)); // 1.5 too short, 9.5 beyond 9 s
    }
  });

  test('chooseCut drops the extract (< 2 beats, no fallback to 9 s)', () {
    expect(chooseCut([4.2], Random(1)), isNull);
    expect(chooseCut([], Random(1)), isNull);
  });

  test('chooseCut drops the extract when no beat is >= 1 s after the first', () {
    expect(chooseCut([1.0, 1.3, 1.6, 1.99], Random(1)), isNull);
    expect(chooseCut([1.0, 2.0, 9.5], Random(1))!.end, 2.0); // 9.5 beyond 9 s
  });

  test('stretch args use rubberband with tempo = 1/factor, 44.1k 16-bit', () {
    final a = stretchArgs('in.raw', 'out.wav', 2.0);
    final af = a[a.indexOf('-af') + 1];
    expect(af, contains('rubberband=tempo=0.5000'));
    expect(af, contains('atrim=duration=9.0000'));
    expect(a, containsAllInOrder(['-ar', '44100', '-ac', '2', '-c:a', 'pcm_s16le', 'out.wav']));
  });

  test('atempo fallback chains filters for factor > 2', () {
    final a = stretchArgs('i', 'o', 3.0, useRubberband: false);
    final af = a[a.indexOf('-af') + 1];
    expect(af, contains('atempo=0.5000,atempo=0.6667'));
  });

  test('session folder name', () {
    expect(sessionFolderName(DateTime(2026, 12, 3, 9, 5, 7)), 'fadm-20261203-090507');
  });

  test('every mood has predefined radios with unique http(s) URLs', () {
    expect(moods.any((m) => m.id == 'smoothjazz' || m.id == 'jazzy'), isFalse);
    expect(moodById('jazz').label, 'Jazz');
    expect(moodById('jazz').radios.length, 6);
    expect(moodById('smoothjazz').id, 'jazz'); // legacy ids still resolve
    for (final m in moods) {
      expect(m.radios.length, greaterThanOrEqualTo(3), reason: m.label);
      expect(m.radios.map((r) => r.url).toSet().length, m.radios.length, reason: m.label);
      for (final r in m.radios) {
        expect(r.url, startsWith('http'));
      }
    }
  });

  test('slider labels', () {
    expect(samplesLabel(1), 'I feel lucky');
    expect(samplesLabel(20), 'I feel greedy');
  });
}
