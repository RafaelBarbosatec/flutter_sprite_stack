import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import '../app_theme.dart';
import 'car_spec.dart';
import 'livery.dart';

/// Garage: the car roster with the three stats that make each car different.
///
/// Pops the chosen [CarSpec] so the caller decides what to do with it. The
/// paint picked here travels inside that spec and reaches the race car.
class CarSelectScreen extends StatefulWidget {
  const CarSelectScreen({super.key, required this.selected});

  final CarSpec selected;

  @override
  State<CarSelectScreen> createState() => _CarSelectScreenState();
}

class _CarSelectScreenState extends State<CarSelectScreen> {
  /// Paint picked per car id; `null` is the original livery.
  final Map<String, Livery?> _liveries = {};

  @override
  void initState() {
    super.initState();
    _liveries[widget.selected.id] = widget.selected.livery;
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _header(context),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
            // Landscape phones are wide but short: two columns of cards fit
            // and save the player a long scroll through the roster.
            final landscape = constraints.maxWidth > constraints.maxHeight;
            final wide = constraints.maxWidth >= 900 ||
                (landscape && constraints.maxWidth >= 640);
            final padding = constraints.maxWidth >= 900 ? 40.0 : 24.0;
            final cardWidth = wide
                ? math.min(
                    430.0,
                    (constraints.maxWidth - padding * 2 - 24) / 2,
                  )
                : 430.0;

            final cards = [
              for (final base in CarSpec.roster)
                _CarCard(
                  spec: base.withLivery(_liveries[base.id]),
                  isCurrent: base.id == selected.id,
                  onPick: () => Navigator.of(context)
                      .pop(base.withLivery(_liveries[base.id])),
                  onLivery: (livery) =>
                      setState(() => _liveries[base.id] = livery),
                ),
            ];

                  if (wide) {
                    return SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(padding, 8, padding, padding),
                      // Wrap instead of Row: with three cars a single row no
                      // longer fits on a laptop and the last card would sit
                      // off-screen in a horizontal scroll nobody discovers.
                      child: Wrap(
                        spacing: 24,
                        runSpacing: 24,
                        children: [
                          for (final card in cards)
                            SizedBox(width: cardWidth, child: card),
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
            );
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Voltar',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 4),
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PASSO 1 DE 2',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.8,
                  color: Colors.white38,
                ),
              ),
              Text(
                'ESCOLHA SEU CARRO',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2.4,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CarCard extends StatelessWidget {
  const _CarCard({
    required this.spec,
    required this.isCurrent,
    required this.onPick,
    required this.onLivery,
  });

  final CarSpec spec;
  final bool isCurrent;
  final VoidCallback onPick;
  final ValueChanged<Livery?> onLivery;

  @override
  Widget build(BuildContext context) {
    final border = isCurrent ? RaceColors.accent : RaceColors.line;

    // Only the button picks the car. The card used to be tappable too, which
    // made a stray tap while choosing a livery select the car by accident.
    return Container(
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
          const SizedBox(height: 10),
          _LiveryPicker(
            current: spec.livery,
            baseHue: spec.liveryHue,
            onChanged: onLivery,
          ),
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
                minimumSize: const Size(0, 46),
              ),
              child: const Text('ESCOLHER'),
            ),
          ),
        ],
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
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _CarPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec.asset != widget.spec.asset ||
        oldWidget.spec.livery != widget.spec.livery) {
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    try {
      final base = await SpriteStack.load(
        widget.spec.asset,
        sliceCount: widget.spec.slices,
      );

      // Recolour on demand: the source strip is cached by the asset bundle,
      // and the swap only costs one RGBA pass plus a re-encode.
      var stack = base;
      final livery = widget.spec.livery;
      if (livery != null) {
        final painted = await applyLivery(
          base,
          fromHue: widget.spec.liveryHue,
          toHue: livery.hue,
          window: livery.window,
          minSaturation: livery.minSaturation,
        );
        if (!identical(painted, base)) {
          base.dispose();
          stack = painted;
        }
      }

      // A newer chip tap may have started another load while this one ran.
      if (!mounted || generation != _generation) {
        stack.dispose();
        return;
      }
      setState(() {
        _stack?.dispose();
        _stack = stack;
        _error = null;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = error);
      }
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

/// Paint chips for one car. The first chip keeps the original livery.
///
/// The colours are just targets: the swap keeps each pixel's own shade, so the
/// bodywork keeps its highlights and panel lines in the new colour. The
/// machinery lives in `applyLivery` — this widget only picks the hue.
class _LiveryPicker extends StatelessWidget {
  const _LiveryPicker({
    required this.current,
    required this.baseHue,
    required this.onChanged,
  });

  /// Selected paint, or `null` for the original livery.
  final Livery? current;

  /// Hue the car has in the source art, used for the "original" chip.
  final double baseHue;

  final ValueChanged<Livery?> onChanged;

  static const _label = TextStyle(
    fontSize: 10,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.4,
    color: Colors.white54,
  );

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('PINTURA', style: _label),
        _chip(null, baseHue, 'Original'),
        for (final livery in liveryOptions)
          _chip(livery, livery.hue, livery.name),
      ],
    );
  }

  Widget _chip(Livery? livery, double hue, String name) {
    final selected = current == livery;
    final color = HSVColor.fromAHSV(1, hue % 360, 0.85, 0.9).toColor();

    return Tooltip(
      message: name,
      child: GestureDetector(
        onTap: () => onChanged(livery),
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? Colors.white : Colors.white24,
              width: selected ? 2.5 : 1,
            ),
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
