import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import '../app_theme.dart';
import '../race/car_spec.dart';

/// Garage: the car roster with the three stats that make each car different.
///
/// Pops the chosen [CarSpec] so the caller decides what to do with it.
class CarSelectScreen extends StatelessWidget {
  const CarSelectScreen({super.key, required this.selected});

  final CarSpec selected;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text(
          'GARAGEM',
          style: TextStyle(
              fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: 3),
        ),
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            final padding = wide ? 40.0 : 20.0;

            final cards = [
              for (final car in CarSpec.roster)
                _CarCard(
                  spec: car,
                  isCurrent: car.id == selected.id,
                  onPick: () => Navigator.of(context).pop(car),
                ),
            ];

            if (wide) {
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(padding, 8, padding, padding),
                // Wrap instead of Row: with three cars a single row no longer
                // fits on a laptop and the last card would sit off-screen in a
                // horizontal scroll nobody discovers.
                child: Wrap(
                  spacing: 24,
                  runSpacing: 24,
                  children: [
                    for (final card in cards) SizedBox(width: 430, child: card),
                  ],
                ),
              );
            }

            return ListView(
              padding: EdgeInsets.fromLTRB(padding, 8, padding, 28),
              children: [
                for (final card in cards) ...[
                  card,
                  const SizedBox(height: 18),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CarCard extends StatelessWidget {
  const _CarCard({
    required this.spec,
    required this.isCurrent,
    required this.onPick,
  });

  final CarSpec spec;
  final bool isCurrent;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final border = isCurrent ? RaceColors.accent : RaceColors.line;

    return GestureDetector(
      onTap: onPick,
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [RaceColors.surfaceHigh, RaceColors.surface],
          ),
          borderRadius: const BorderRadius.all(Radius.circular(20)),
          border: Border.all(color: border, width: isCurrent ? 2 : 1),
        ),
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        spec.name.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        spec.team,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white54,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isCurrent)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: const BoxDecoration(
                      color: RaceColors.accent,
                      borderRadius: BorderRadius.all(Radius.circular(20)),
                    ),
                    child: const Text(
                      'ATUAL',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            _CarPreview(spec: spec),
            const SizedBox(height: 14),
            _StatBar(label: 'ACELERAÇÃO', value: spec.acceleration),
            _StatBar(label: 'CURVAS', value: spec.cornering),
            _StatBar(label: 'VELOCIDADE', value: spec.topSpeed),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: onPick,
                style: FilledButton.styleFrom(
                  backgroundColor:
                      isCurrent ? RaceColors.surfaceHigh : RaceColors.accent,
                  minimumSize: const Size(0, 46),
                ),
                child: Text(isCurrent ? 'CORRER COM ESTE' : 'ESCOLHER'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The car rendered from its own slice strip with the package widget, so it
/// spins and stays centred without any layout maths here.
class _CarPreview extends StatefulWidget {
  const _CarPreview({required this.spec});

  final CarSpec spec;

  @override
  State<_CarPreview> createState() => _CarPreviewState();
}

class _CarPreviewState extends State<_CarPreview> {
  SpriteStack? _stack;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final stack = await SpriteStack.load(
        widget.spec.asset,
        sliceCount: widget.spec.slices,
      );
      if (!mounted) {
        stack.dispose();
        return;
      }
      setState(() => _stack = stack);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  void dispose() {
    _stack?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stack = _stack;

    return SizedBox(
      height: 168,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, 0.35),
            radius: 0.85,
            colors: [Color(0xFF232C3A), RaceColors.surface],
          ),
          borderRadius: BorderRadius.all(Radius.circular(14)),
        ),
        child: _error != null
            ? const Center(
                child: Text(
                  'Falha ao carregar o carro',
                  style: TextStyle(fontSize: 12, color: Colors.white54),
                ),
              )
            : stack == null
                ? const Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.all(8),
                    child: SpriteStackWidget(
                      stack: stack,
                      // Integer scale nearest to the F1's preview width (76 px):
                      // the strips are 38, 27 and 24 px wide per cell, so a
                      // fixed scale would make the new cars look smaller.
                      scale: (76 / stack.sliceWidth)
                          .round()
                          .clamp(1, 6)
                          .toDouble(),
                      spin: 0.55,
                    ),
                  ),
      ),
    );
  }
}

class _StatBar extends StatelessWidget {
  const _StatBar({required this.label, required this.value});

  final String label;
  final double value;

  @override
  Widget build(BuildContext context) {
    final filled = value.round().clamp(0, 10);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                    color: Colors.white54,
                  ),
                ),
              ),
              Text(
                filled.toString(),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              for (var i = 0; i < 10; i++)
                Expanded(
                  child: Container(
                    height: 5,
                    margin: EdgeInsets.only(right: i == 9 ? 0 : 3),
                    decoration: BoxDecoration(
                      color: i < filled
                          ? RaceColors.accent
                          : RaceColors.surfaceHigh,
                      borderRadius: const BorderRadius.all(Radius.circular(2)),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
