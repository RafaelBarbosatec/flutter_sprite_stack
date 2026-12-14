import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../garage/car_spec.dart';
import '../race/track/interlagos.dart';
import '../race/track/track.dart';
import '../race/track/track_layout.dart';
import '../widgets/circuit_painter.dart';
import '../widgets/how_to_play.dart';
import '../widgets/lap_picker.dart';
import '../widgets/page_carousel.dart';
import '../widgets/race_backdrop.dart';
import 'race_setup.dart';

/// Step two of the flow: pick the circuit and how many laps to race.
///
/// The circuits are a horizontal carousel — the card in the middle is the
/// chosen one, drawn from the real route. Pops a [RaceSetup] when the player
/// hits start; the caller opens the race.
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
  late int _page = () {
    final index = kTracks.indexWhere(
      (track) => track.id == widget.layout?.id,
    );
    return index < 0 ? 0 : index;
  }();

  late int _laps = widget.laps;

  TrackLayout get _layout => kTracks[_page];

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

  /// Cards in a horizontal carousel, with the CTA pinned to the bottom so the
  /// player does not have to scroll to find "start".
  Widget _portrait(double padding, bool dense) {
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(padding, 0, padding, 4),
            child: _carousel(dense, maxHeight: 560),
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

  /// Landscape: circuit carousel on the left, the controls in a fixed column
  /// on the right. Phones in landscape are short, so [dense] trims the card.
  Widget _landscape(double padding, bool dense) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(padding, 0, 8, 8),
            child: _carousel(dense, maxHeight: 520),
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

  Widget _carousel(bool dense, {required double maxHeight}) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 620, maxHeight: maxHeight),
        child: PageCarousel(
          itemCount: kTracks.length,
          initialPage: _page,
          onPageChanged: (index) => setState(() => _page = index),
          itemBuilder: (context, index) {
            final layout = kTracks[index];
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: _TrackCard(
                layout: layout,
                track: _trackFor(layout),
                selected: index == _page,
                dense: dense,
              ),
            );
          },
        ),
      ),
    );
  }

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

/// The circuit card: outline drawn from the real route plus its stats, the
/// same card the home screen used to show.
class _TrackCard extends StatelessWidget {
  const _TrackCard({
    required this.layout,
    required this.track,
    required this.selected,
    required this.dense,
  });

  final TrackLayout layout;
  final Track track;
  final bool selected;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final km =
        (track.lengthInMetres / 1000).toStringAsFixed(3).replaceAll('.', ',');

    return Container(
      padding: EdgeInsets.all(dense ? 14 : 18),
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
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 30,
            offset: Offset(0, 18),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.max,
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
                    fontSize: 13,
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
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
          SizedBox(height: dense ? 8 : 14),
          Expanded(
            child: CustomPaint(
              painter: CircuitPainter(layout.route, layout.startIndex),
            ),
          ),
          SizedBox(height: dense ? 8 : 14),
          Row(
            children: [
              Expanded(child: _Stat(value: km, label: 'KM')),
              const _StatDivider(),
              Expanded(
                child: _Stat(value: '${track.cornerCount}', label: 'CURVAS'),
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
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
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
      width: 22,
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
