import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import '../app_theme.dart';
import '../race/cached_stack.dart';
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
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final card in cards) ...[
                      SizedBox(width: 430, child: card),
                      const SizedBox(width: 24),
                    ],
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

/// The car rendered from its own slice strip.
///
/// The picture is baked once — one yaw bucket, one software render — and then
/// replayed. A spinning preview had to rasterise 36 buckets on load and repaint
/// every frame, which is what made this screen feel heavy on a phone.
class _CarPreview extends StatefulWidget {
  const _CarPreview({required this.spec});

  final CarSpec spec;

  @override
  State<_CarPreview> createState() => _CarPreviewState();
}

class _CarPreviewState extends State<_CarPreview> {
  /// Shows the nose slightly turned so the car reads as a volume, not a decal.
  static const double _yaw = 0.65;

  SpriteStack? _stack;
  CachedStack? _visual;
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
      // No warm-up: the preview never spins, so only the bucket it paints is
      // rasterised, once, and then cached.
      final visual = CachedStack(stack, scale: 2.0, buckets: 8);
      setState(() {
        _stack = stack;
        _visual = visual;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  void dispose() {
    _visual?.dispose();
    _stack?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visual = _visual;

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
        child: RepaintBoundary(
          child: _error != null
              ? const Center(
                  child: Text(
                    'Falha ao carregar o carro',
                    style: TextStyle(fontSize: 12, color: Colors.white54),
                  ),
                )
              : visual == null
                  ? const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : CustomPaint(
                      painter: _StackPainter(visual: visual, yaw: _yaw),
                      size: Size.infinite,
                    ),
        ),
      ),
    );
  }
}

class _StackPainter extends CustomPainter {
  const _StackPainter({required this.visual, required this.yaw});

  final CachedStack visual;
  final double yaw;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height * 0.82);
    visual.paint(canvas, yaw);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StackPainter oldDelegate) =>
      oldDelegate.yaw != yaw || oldDelegate.visual != visual;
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
