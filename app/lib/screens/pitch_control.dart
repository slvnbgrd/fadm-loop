import 'package:flutter/material.dart';
import '../core/pitch.dart';

/// Simple pitch control shown under each sample on the review screen:
///
///   Pitch  [ +1 st −23 ct  ✕ ]                 (tap the value to reset)
///   [−1 st]  ‹  ───────●─────────  ›  [+1 st]
///
/// The slider tunes finely (±100 cents, 1-cent steps), ‹ › nudge by 1 cent,
/// −1 st / +1 st move by whole semitones (±12).
/// [onChanged] is called on every move; [onCommit] when the user lets go
/// (slider released or a button pressed), to render and play the result.
class PitchControl extends StatelessWidget {
  final PitchShift value;
  final bool busy;
  final ValueChanged<PitchShift> onChanged;
  final ValueChanged<PitchShift> onCommit;
  const PitchControl(
      {super.key,
      required this.value,
      required this.onChanged,
      required this.onCommit,
      this.busy = false});

  void _commit(PitchShift p) {
    onChanged(p);
    onCommit(p);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.labelLarge;
    const dense = VisualDensity(horizontal: -4, vertical: -4);
    // Buttons only: a touch more tap area than the -4 chip, still discreet.
    const buttonDense = VisualDensity(horizontal: -2, vertical: -2);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Column(children: [
        Row(children: [
          Icon(Icons.tune, size: 18, color: theme.colorScheme.secondary),
          const SizedBox(width: 6),
          Text('Pitch', style: small),
          const SizedBox(width: 8),
          Tooltip(
            message: 'Tap to reset',
            child: ActionChip(
              visualDensity: dense,
              label: Text(value.label,
                  style: TextStyle(
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: value.isZero ? null : theme.colorScheme.primary,
                      fontWeight: value.isZero ? null : FontWeight.bold)),
              avatar: value.isZero ? null : const Icon(Icons.close, size: 16),
              onPressed: value.isZero ? null : () => _commit(PitchShift.zero),
            ),
          ),
          const SizedBox(width: 8),
          if (busy)
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        Row(children: [
          TextButton(
            style: TextButton.styleFrom(visualDensity: buttonDense, padding: const EdgeInsets.all(4)),
            onPressed: value.semitones <= -maxSemitones
                ? null
                : () => _commit(value.withSemitones(value.semitones - 1)),
            child: const Text('−1 st'),
          ),
          IconButton(
            visualDensity: buttonDense,
            tooltip: '−1 cent',
            icon: const Icon(Icons.chevron_left),
            onPressed: value.cents <= -maxCents ? null : () => _commit(value.withCents(value.cents - 1)),
          ),
          Expanded(
            child: Slider(
              value: value.cents.toDouble(),
              min: -maxCents.toDouble(),
              max: maxCents.toDouble(),
              divisions: 2 * maxCents,
              label: '${value.cents > 0 ? '+' : value.cents < 0 ? '−' : ''}${value.cents.abs()} ct',
              onChanged: (v) => onChanged(value.withCents(v.round())),
              onChangeEnd: (v) => onCommit(value.withCents(v.round())),
            ),
          ),
          IconButton(
            visualDensity: buttonDense,
            tooltip: '+1 cent',
            icon: const Icon(Icons.chevron_right),
            onPressed: value.cents >= maxCents ? null : () => _commit(value.withCents(value.cents + 1)),
          ),
          TextButton(
            style: TextButton.styleFrom(visualDensity: buttonDense, padding: const EdgeInsets.all(4)),
            onPressed: value.semitones >= maxSemitones
                ? null
                : () => _commit(value.withSemitones(value.semitones + 1)),
            child: const Text('+1 st'),
          ),
        ]),
      ]),
    );
  }
}
