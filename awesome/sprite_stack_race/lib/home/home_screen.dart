import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../garage/car_select_screen.dart';
import '../garage/car_spec.dart';
import '../race/race_screen.dart';
import '../race/track/interlagos.dart';
import '../race/track/track_layout.dart';
import '../setup/race_setup.dart';
import '../setup/track_select_screen.dart';
import '../widgets/race_backdrop.dart';

/// Race poster: title, one action.
///
/// Everything else — car, circuit, laps — is picked in the flow behind
/// [play]: garage first, then the track/laps screen, then the race.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Below this width the poster uses the phone type scale.
  static const double _wideBreakpoint = 820;

  /// Last picks, remembered for the next run so the flow starts from where the
  /// player left off instead of resetting to the defaults.
  CarSpec _car = CarSpec.roster.first;
  int _laps = 3;
  TrackLayout _layout = kTracks.first;

  Future<void> _play() async {
    final car = await Navigator.of(context).push<CarSpec>(
      MaterialPageRoute<CarSpec>(
        builder: (_) => CarSelectScreen(selected: _car),
      ),
    );
    if (!mounted || car == null) return;
    setState(() => _car = car);

    final setup = await Navigator.of(context).push<RaceSetup>(
      MaterialPageRoute<RaceSetup>(
        builder: (_) => TrackSelectScreen(
          car: car,
          layout: _layout,
          laps: _laps,
        ),
      ),
    );
    if (!mounted || setup == null) return;
    setState(() {
      _laps = setup.laps;
      _layout = setup.layout;
    });

    await Navigator.of(context).push(
      RaceScreen.route(
        car: setup.car,
        laps: setup.laps,
        layout: setup.layout,
      ),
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
                final wide = constraints.maxWidth >= _wideBreakpoint;
                final padding = wide ? 56.0 : 24.0;

                // Landscape phones are wide but short: the poster has to shrink
                // (compact hero, no blurb) instead of overflowing.
                final short = constraints.maxHeight < 540;

                return Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: padding,
                      vertical: short ? 12 : 24,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: wide ? 720 : 560),
                      child: _hero(context, wide: wide, compact: short),
                    ),
                  ),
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
    final titleSize = compact ? 44.0 : (wide ? 84.0 : 52.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Eyebrow('BONFIRE · SPRITE STACK'),
        SizedBox(height: compact ? 10 : 18),
        Text('SPRITE', style: TextStyle(fontSize: titleSize, height: 0.92)),
        Text('STACK', style: TextStyle(fontSize: titleSize, height: 0.92)),
        Text(
          'RACE',
          style: TextStyle(
            fontSize: titleSize,
            height: 0.92,
            color: RaceColors.accent,
          ),
        ),
        if (!compact) ...[
          const SizedBox(height: 20),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: const Text(
              'Escolha seu carro, a pista e as voltas. Depois é só acelerar: '
              'freie forte, use a grama para escapar largo e deixe marca '
              'preta no asfalto.',
              style: TextStyle(
                fontSize: 15,
                height: 1.45,
                color: Colors.white70,
              ),
            ),
          ),
        ],
        SizedBox(height: compact ? 16 : 28),
        SizedBox(
          width: wide ? 280 : double.infinity,
          child: FilledButton.icon(
            onPressed: _play,
            icon: const Icon(Icons.play_arrow_rounded, size: 26),
            label: const Text('JOGAR'),
          ),
        ),
        if (!compact) ...[
          const SizedBox(height: 26),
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
}
