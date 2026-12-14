import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../garage/car_select_screen.dart';
import '../garage/car_spec.dart';
import '../race/race_screen.dart';
import '../race/track/interlagos.dart';
import '../race/track/track.dart';
import '../race/track/track_layout.dart';

/// Race poster of a home screen: title, the primary "race" action and a card
/// with the Interlagos layout.
///
/// The whole content is a [ListView] on phones (so a short window scrolls
/// instead of overflowing) and a two-column row on wide screens.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Below this width the hero and the circuit card stack vertically.
  static const double _wideBreakpoint = 820;

  /// The car picked in the garage; the F1 until the player changes it.
  CarSpec _car = CarSpec.roster.first;

  /// Laps picked for the next race.
  int _laps = 3;

  /// The circuit on the card. With more than one in [kTracks] this becomes the
  /// selection; everything below already reads it as data.
  final TrackLayout _layout = kTracks.first;

  /// Built once for the card's stats (length, corner count). The race builds
  /// its own instance; this one never touches the game world.
  late final Track _circuit = Track(layout: _layout);

  void _openRace(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RaceScreen(car: _car, laps: _laps, layout: _layout),
      ),
    );
  }

  Future<void> _openGarage(BuildContext context) async {
    final picked = await Navigator.of(context).push<CarSpec>(
      MaterialPageRoute<CarSpec>(
        builder: (_) => CarSelectScreen(selected: _car),
      ),
    );
    if (!mounted || picked == null) return;
    setState(() => _car = picked);
  }

  Future<void> _howToPlay(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: RaceColors.surface,
        title: const Text('Como jogar'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ControlHint('W / ↑', 'Acelerar'),
            _ControlHint('S / ↓', 'Frear e dar ré'),
            _ControlHint('A D / ← →', 'Virar'),
            _ControlHint('Espaço', 'Freio de mão'),
            SizedBox(height: 12),
            Text(
              'No celular, use os botões na tela. Frear deixa marcas no '
              'asfalto e sair para a grama tira velocidade.',
              style: TextStyle(fontSize: 13, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const _Backdrop(),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= _wideBreakpoint;
                final padding = wide ? 56.0 : 24.0;

                // Landscape phones are wide but short: the poster has to shrink
                // (compact hero, no blurb) instead of overflowing.
                final short = constraints.maxHeight < 540;

                if (wide) {
                  return SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: padding,
                      vertical: short ? 12 : 24,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          flex: 5,
                          child: _hero(context, wide: true, compact: short),
                        ),
                        SizedBox(width: short ? 32 : 56),
                        Expanded(flex: 4, child: _circuitCard()),
                      ],
                    ),
                  );
                }

                return ListView(
                  padding: EdgeInsets.fromLTRB(
                    padding,
                    short ? 14 : 22,
                    padding,
                    28,
                  ),
                  children: [
                    _hero(context, wide: false, compact: short),
                    const SizedBox(height: 28),
                    _circuitCard(),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _hero(
    BuildContext context, {
    required bool wide,
    bool compact = false,
  }) {
    final titleSize = compact ? 42.0 : (wide ? 74.0 : 46.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const _Eyebrow('BONFIRE · SPRITE STACK'),
        const SizedBox(height: 18),
        Text(
          'SPRITE',
          style: TextStyle(fontSize: titleSize, height: 0.92),
        ),
        Text(
          'STACK',
          style: TextStyle(fontSize: titleSize, height: 0.92),
        ),
        Text(
          'RACE',
          style: TextStyle(
            fontSize: titleSize,
            height: 0.92,
            color: RaceColors.accent,
          ),
        ),
        if (!compact) ...[
          const SizedBox(height: 18),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Text(
              'Pilote o carro empilhado em fatias por ${_layout.name}. Freie '
              'forte, use a grama para escapar largo e deixe marca preta no '
              'asfalto.',
              style: const TextStyle(
                fontSize: 15,
                height: 1.45,
                color: Colors.white70,
              ),
            ),
          ),
        ],
        SizedBox(height: compact ? 12 : 22),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: RaceColors.accent,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'CARRO ATUAL · ${_car.name.toUpperCase()}',
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.6,
                color: Colors.white54,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _LapPicker(
          value: _laps,
          onChanged: (laps) => setState(() => _laps = laps),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: wide ? null : double.infinity,
          child: FilledButton.icon(
            onPressed: () => _openRace(context),
            icon: const Icon(Icons.sports_score, size: 20),
            label: const Text('CORRER AGORA'),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            OutlinedButton.icon(
              onPressed: () => _openGarage(context),
              icon: const Icon(Icons.directions_car_filled, size: 18),
              label: Text('Carros · ${_car.name}'),
            ),
            OutlinedButton.icon(
              onPressed: () => _howToPlay(context),
              icon: const Icon(Icons.sports_esports, size: 18),
              label: const Text('Como jogar'),
            ),
          ],
        ),
        if (!compact) ...[
          const SizedBox(height: 22),
          const Text(
            'BUILD 0.1.0 · ENGINE flutter_sprite_stack',
            style: TextStyle(
              fontSize: 10,
              letterSpacing: 1.4,
              color: Colors.white38,
            ),
          ),
        ],
      ],
    );
  }

  /// Lap length with the comma the poster uses: `4,309`.
  String get _km =>
      (_circuit.lengthInMetres / 1000).toStringAsFixed(3).replaceAll('.', ',');

  Widget _circuitCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [RaceColors.surfaceHigh, RaceColors.surface],
        ),
        borderRadius: BorderRadius.all(Radius.circular(20)),
        border: Border.fromBorderSide(BorderSide(color: RaceColors.line)),
        boxShadow: [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 30,
            offset: Offset(0, 18),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.flag, size: 16, color: RaceColors.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _layout.name.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.8,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: RaceColors.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _layout.country.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                    color: RaceColors.accentSoft,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _layout.officialName,
            style: const TextStyle(fontSize: 13, color: Colors.white54),
          ),
          const SizedBox(height: 14),
          AspectRatio(
            aspectRatio: 1.45,
            child: CustomPaint(
                painter: _CircuitPainter(_layout.route, _layout.startIndex)),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: _Stat(value: _km, label: 'KM')),
              const _StatDivider(),
              Expanded(
                child: _Stat(value: '${_circuit.cornerCount}', label: 'CURVAS'),
              ),
              const _StatDivider(),
              Expanded(
                child: _Stat(
                  value: '${(Track.trackWidth / Track.pxPerMetre).round()}',
                  label: 'M DE LARGURA',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Eyebrow extends StatelessWidget {
  const _Eyebrow(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 4,
          height: 16,
          decoration: const BoxDecoration(
            color: RaceColors.accent,
            borderRadius: BorderRadius.all(Radius.circular(2)),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          text,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 2.2,
            color: Colors.white54,
          ),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 9,
            letterSpacing: 1,
            color: Colors.white38,
          ),
        ),
      ],
    );
  }
}

class _StatDivider extends StatelessWidget {
  const _StatDivider();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 25,
      height: 26,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: RaceColors.line),
          ),
        ),
      ),
    );
  }
}

class _ControlHint extends StatelessWidget {
  const _ControlHint(this.keys, this.action);

  final String keys;
  final String action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: const BoxDecoration(
              color: RaceColors.surfaceHigh,
              borderRadius: BorderRadius.all(Radius.circular(6)),
              border: Border.fromBorderSide(BorderSide(color: RaceColors.line)),
            ),
            child: Text(
              keys,
              style: const TextStyle(fontSize: 12, height: 1.2),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              action,
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }
}

/// Radial glow plus faint diagonal speed lines.
class _Backdrop extends StatelessWidget {
  const _Backdrop();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.55, -0.75),
          radius: 1.3,
          colors: [Color(0xFF1C1116), RaceColors.background],
        ),
      ),
      child: CustomPaint(painter: _SpeedLinesPainter()),
    );
  }
}

class _SpeedLinesPainter extends CustomPainter {
  const _SpeedLinesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final glowCentre = Offset(size.width * 0.82, size.height * 0.1);
    final glowRadius = size.width * 0.55;
    canvas.drawCircle(
      glowCentre,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            RaceColors.accent.withValues(alpha: 0.16),
            RaceColors.accent.withValues(alpha: 0.0),
          ],
        ).createShader(
          Rect.fromCircle(center: glowCentre, radius: glowRadius),
        ),
    );

    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.025)
      ..strokeWidth = 1;
    const gap = 52.0;
    for (var x = -size.height; x < size.width; x += gap) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height * 0.55, 0),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpeedLinesPainter oldDelegate) => false;
}

/// The circuit outline, drawn from the layout's own route.
///
/// This used to be a hand-tuned bezier of Interlagos, which meant every new
/// track needed a drawing. Scaling the real centreline instead gives every
/// layout a correct card for free, and the card can never drift from the track
/// the game actually drives.
class _CircuitPainter extends CustomPainter {
  const _CircuitPainter(this.route, this.startIndex);

  final List<(double, double)> route;
  final int startIndex;

  @override
  void paint(Canvas canvas, Size size) {
    if (route.length < 2 || size.isEmpty) return;

    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = -double.infinity;
    var maxY = -double.infinity;
    for (final (x, y) in route) {
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }

    final spanX = math.max(maxX - minX, 1.0);
    final spanY = math.max(maxY - minY, 1.0);
    final scale = math.min(size.width / spanX, size.height / spanY) * 0.86;
    final offsetX = (size.width - spanX * scale) / 2 - minX * scale;
    final offsetY = (size.height - spanY * scale) / 2 - minY * scale;

    Offset at((double, double) point) =>
        Offset(offsetX + point.$1 * scale, offsetY + point.$2 * scale);

    final path = Path()..moveTo(at(route.first).dx, at(route.first).dy);
    for (final point in route.skip(1)) {
      final o = at(point);
      path.lineTo(o.dx, o.dy);
    }
    path.close();

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = RaceColors.line,
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = RaceColors.accent.withValues(alpha: 0.75),
    );

    // Start/finish marker.
    canvas.drawCircle(
      at(route[startIndex.clamp(0, route.length - 1)]),
      2.6,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant _CircuitPainter oldDelegate) =>
      oldDelegate.route != route || oldDelegate.startIndex != startIndex;
}

/// Laps for the next race: short sprint, standard, or a longer run.
class _LapPicker extends StatelessWidget {
  const _LapPicker({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  static const List<int> _options = [2, 3, 5];

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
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
        const SizedBox(width: 10),
        for (final laps in _options)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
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
          ),
      ],
    );
  }
}
