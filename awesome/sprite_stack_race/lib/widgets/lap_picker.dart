import 'package:flutter/material.dart';

/// Laps for the next race: short sprint, standard, or a longer run.
class LapPicker extends StatelessWidget {
  const LapPicker({super.key, required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  static const List<int> options = [2, 3, 5];

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text(
          'VOLTAS',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.6,
            color: Colors.white54,
          ),
        ),
        const SizedBox(width: 4),
        for (final laps in options)
          ChoiceChip(
            label: Text('$laps'),
            labelStyle: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
            selected: value == laps,
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => onChanged(laps),
          ),
      ],
    );
  }
}
