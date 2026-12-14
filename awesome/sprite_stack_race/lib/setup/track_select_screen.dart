import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../garage/car_spec.dart';
import '../race/track/track.dart';
import '../race/track/track_layout.dart';
import '../widgets/circuit_painter.dart';
import '../widgets/how_to_play.dart';
import '../widgets/lap_picker.dart';
import '../widgets/race_backdrop.dart';
import 'race_setup.dart';

/// Step two of the flow: pick the circuit and how many laps to race.
///
/// Pops a [RaceSetup] when the player hits start; the caller opens the race.
/// The chosen car arrives from the garage and is shown as a small chip, so the
/// player can see what they are about to drive without going back.
class TrackSelectScreen extends StatefulWidget {
  const TrackSelectScreen({
    super.key,
    required this.car,
    this.layout,
    this.laps = 3,
  });

  final CarSpec car;

  /// Circuit selected last time, if any.
  final TrackLayout? layout;

  /// Laps selected last time.
  final int laps;

  @override
  State<TrackSelectScreen> createState() => _TrackSelectScreenState();
}

class _TrackSelectScreenState extends State<TrackSelectScreen> {
  late TrackLayout _layout = widget.layout ?? kTracks.first;
  late int _laps = widget.laps;

  /// Tracks are built once per circuit: the geometry (spline, arc length,
  /// curvature) is the expensive part and the cards only need the stats.
  final Map<String, Track> _tracks = {};

  Track _trackFor(TrackLayout layout) =>
      _tracks.putIfAbsent(layout.id, () => Track(layout: layout));

  void _start() {
    Navigator.of(context).pop(
      RaceSetup(car: widget.car, layout: _layout, laps: _laps),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const RaceBackdrop(),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final landscape = constraints.maxWidth > constraints.maxHeight;
                final dense = constraints.maxHeight < 460;
                final padding = constraints.maxWidth >= 900 ? 36.0 : 20.0;

                return Column(
                  children: [
                    _header(context),
                    Expanded(
                      child: landscape
                          ? _landscape(padding, dense)
                          : _portrait(padding, dense),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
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
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'PASSO 2 DE 2',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.8,
                    color: Colors.white38,
                  ),
                ),
                const Text(
                  'PISTA E VOLTAS',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2.4,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Como jogar',
            icon: const Icon(Icons.sports_esports_outlined),
            onPressed: () => showHowToPlayDialog(context),
          ),
        ],
      ),
    );
  }

  /// Cards stacked in a scroll view, with the CTA pinned to the bottom so the
  /// player does not have to scroll to find "start".
  Widget _portrait(double padding, bool dense) {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(padding, 4, padding, 12),
            children: [
              _CarChip(car: widget.car),
              const SizedBox(height: 14),
              ..._cards(dense: dense),
            ],
          ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(padding, 12, padding, 12),
          decoration: BoxDecoration(
            color: RaceColors.background.withValues(alpha: 0.88),
            border: const Border(
              top: BorderSide(color: RaceColors.line),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  LapPicker(
                    value: _laps,
                    onChanged: (laps) => setState(() => _laps = laps),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(width: double.infinity, child: _startButton()),
            ],
          ),
        ),
      ],
    );
  }

  /// Landscape: circuit card on the left, the controls in a fixed column on
  /// the right. Phones in landscape are short, so the card keeps its height
  /// in check via [dense].
  Widget _landscape(double padding, bool dense) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(padding, 4, 12, 16),
            child: Column(children: _cards(dense: dense)),
          ),
        ),
        SizedBox(
          width: dense ? 300 : 340,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(0, 4, padding, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 4),
                _CarChip(car: widget.car),
                const SizedBox(height: 18),
                LapPicker(
                  value: _laps,
                  onChanged: (laps) => setState(() => _laps = laps),
                ),
                const SizedBox(height: 18),
                _startButton(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _cards({required bool dense}) => [
        for (final layout in kTracks) ...[
          _TrackCard(
            layout: layout,
            track: _trackFor(layout),
            selected: layout.id == _layout.id,
            dense: dense,
            onTap: () => setState(() => _layout = layout),
          ),
          const SizedBox(height: 14),
        ],
      ];

  Widget _startButton() => FilledButton.icon(
        onPressed: _start,
        icon: const Icon(Icons.sports_score, size: 20),
        label: const Text('INICIAR CORRIDA'),
      );
}

/// "You are about to drive this": name, team and the paint dot.
class _CarChip extends StatelessWidget {
  const _CarChip({required this.car});

  final CarSpec car;

  @override
  Widget build(BuildContext context) {
    final hue = (car.livery?.hue ?? car.liveryHue) % 360;
    final paint = HSVColor.fromAHSV(1, hue, 0.82, 0.95).toColor();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: RaceColors.surface.withValues(alpha: 0.72),
        borderRadius: const BorderRadius.all(Radius.circular(14)),
        border: const Border.fromBorderSide(BorderSide(color: RaceColors.line)),
      ),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: paint, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'SEU CARRO',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.6,
                    color: Colors.white38,
                  ),
                ),
                Text(
                  car.name.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
          ),
          Text(
            car.team,
            style: const TextStyle(fontSize: 11, color: Colors.white54),
          ),
        ],
      ),
    );
  }
}

/// One selectable circuit: outline drawn from the real route plus its stats.
class _TrackCard extends StatelessWidget {
  const _TrackCard({
    required this.layout,
    required this.track,
    required this.selected,
    required this.dense,
    required this.onTap,
  });

  final TrackLayout layout;
  final Track track;
  final bool selected;
  final bool dense;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final km =
        (track.lengthInMetres / 1000).toStringAsFixed(3).replaceAll('.', ',');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: const BorderRadius.all(Radius.circular(20)),
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [RaceColors.surfaceHigh, RaceColors.surface],
            ),
            borderRadius: const BorderRadius.all(Radius.circular(20)),
            border: Border.all(
              color: selected ? RaceColors.accent : RaceColors.line,
              width: selected ? 2 : 1,
            ),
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
                      layout.name.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.8,
                      ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: RaceColors.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      layout.country.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1,
                        color: RaceColors.accentSoft,
                      ),
                    ),
                  ),
                  if (selected) ...[
                    const SizedBox(width: 8),
                    const Icon(
                      Icons.check_circle,
                      size: 18,
                      color: RaceColors.accent,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                layout.officialName,
                style: const TextStyle(fontSize: 12, color: Colors.white54),
              ),
              const SizedBox(height: 10),
              AspectRatio(
                aspectRatio: dense ? 2.4 : 1.6,
                child: CustomPaint(
                  painter: CircuitPainter(layout.route, layout.startIndex),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  _Meta('$km km'),
                  _Meta('${track.cornerCount} curvas'),
                  _Meta(
                    '${(Track.trackWidth / Track.pxPerMetre).round()} m de '
                    'largura',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.6,
        color: Colors.white54,
      ),
    );
  }
}
