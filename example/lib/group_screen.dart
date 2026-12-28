import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'demo_shadow.dart';

/// Sprite stack **groups**: a parent stack with other stacks attached to it.
///
/// The car in `sprites/car/slices.png` has its four tyres painted into the
/// strip, so they can only turn with the body. `make_wheels.py` splits that
/// strip into `f1_chassis.png` (the same car with the **front** tyres erased;
/// the rear ones stay, they never turn) plus two single-tyre stacks,
/// `wheel_front_left.png` and `wheel_front_right.png` — two crops, because the
/// yellow band sits on the outer edge of each tyre.
///
/// The chassis is the parent of a [SpriteStackGroup]; the two front tyres are
/// [SpriteStackChild] stacks placed where they were cut from. Only they are
/// steered, which is the whole point: a child has its own `yaw`, so it can
/// turn while the body does not.
class GroupScreen extends StatefulWidget {
  const GroupScreen({super.key});

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen>
    with TickerProviderStateMixin {
  // Offsets, in the chassis' art pixels, measured from the centre of its
  // ground slice to the centre of the tyre that was cut out of it. The nose
  // points down the strip, so the front tyres sit 18.5 px in front of the
  // centre (the 8x13 pair); the 9x14 rear pair is still part of the chassis.
  /// Attach points on the chassis, in its art pixels: the same numbers the
  /// two tyres were cut from, plus one high up for an effect. The children
  /// refer to them by name instead of repeating the offsets.
  static const _sockets = <String, SpriteStackSocket>{
    'wheelFL': SpriteStackSocket(offset: Offset(-12, 18.5)),
    'wheelFR': SpriteStackSocket(offset: Offset(12, 18.5)),
    'rearWing': SpriteStackSocket(offset: Offset(0, -21), elevation: 9),
  };

  late final Ticker _ticker;

  SpriteStack? _chassis;
  SpriteStack? _wheelLeft;
  SpriteStack? _wheelRight;
  SpriteStackGroup? _group;
  Object? _error;

  late SpriteStackChild _wheelFL;
  late SpriteStackChild _wheelFR;

  double _yaw = 0.6;
  double _pitch = SpriteStack.defaultPitch;
  bool _spinning = true;
  bool _showWheels = true;
  bool _outline = true;
  SpriteStackShadowMode _shadow = SpriteStackShadowMode.cast;
  bool _showSockets = false;
  bool _autoSteer = true;
  double _steer = 0;
  double _time = 0;

  Duration _lastTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    _load();
  }

  Future<void> _load() async {
    try {
      final chassis = await SpriteStack.load(
        'sprites/car/f1_chassis.png',
        sliceCount: 15,
      );
      final wheelLeft = await SpriteStack.load(
        'sprites/car/wheel_front_left.png',
        sliceCount: 12,
      );
      final wheelRight = await SpriteStack.load(
        'sprites/car/wheel_front_right.png',
        sliceCount: 12,
      );
      if (!mounted) {
        chassis.dispose();
        wheelLeft.dispose();
        wheelRight.dispose();
        return;
      }

      // The group merges the children's slices into the chassis' own z order,
      // so a far-side tyre still shows above the body's lower slices and the
      // whole car occludes the way the original single strip did.
      _wheelFL = SpriteStackChild(
        name: 'wheelFL',
        stack: wheelLeft,
        socket: 'wheelFL',
      );
      _wheelFR = SpriteStackChild(
        name: 'wheelFR',
        stack: wheelRight,
        socket: 'wheelFR',
      );

      setState(() {
        _chassis = chassis;
        _wheelLeft = wheelLeft;
        _wheelRight = wheelRight;
        _group = SpriteStackGroup(
          chassis,
          sockets: _sockets,
          children: [_wheelFL, _wheelFR],
        );
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  void _onTick(Duration elapsed) {
    final delta = (elapsed - _lastTick).inMicroseconds / 1000000;
    _lastTick = elapsed;
    if (!_spinning && !_autoSteer) return;
    setState(() {
      _time += delta;
      if (_spinning) _yaw += delta * 0.7;
      if (_autoSteer) {
        // A slow sweep instead of a snap, so the tyre's turn is readable.
        _steer = math.sin(_time * 1.4) * 0.55;
      }
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _chassis?.dispose();
    _wheelLeft?.dispose();
    _wheelRight?.dispose();
    super.dispose();
  }

  /// The box the group sweeps through a whole turn at this scale and pitch.
  ///
  /// A car is longer than it is wide, so its projected box breathes as it
  /// turns: tall when the length runs up the screen, short when it runs
  /// across. Centring the box of the *current* yaw every frame therefore moved
  /// the ground point up and down and the car seemed to bob while spinning.
  /// The envelope over a turn does not depend on yaw, so it can centre the
  /// stage once and the car spins in place.
  Rect _spinEnvelope(
    SpriteStackGroup group, {
    double scale = 1,
    required double pitch,
    required bool outline,
    required SpriteStackShadowMode shadow,
  }) {
    Rect? box;
    for (var i = 0; i < 8; i++) {
      final rect = group
          .boundsFor(
            yaw: i * math.pi / 4,
            pitch: pitch,
            scale: scale,
            outline: outline,
            shadow: shadow,
          )
          .rectAt(Offset.zero);
      box = box == null ? rect : box.expandToInclude(rect);
    }
    return box!;
  }

  /// Scales the whole group so its envelope over a turn fits the stage.
  double _fitScale(SpriteStackGroup group, Size stage) {
    final envelope = _spinEnvelope(
      group,
      pitch: _pitch,
      outline: _outline,
      shadow: _shadow,
    );
    final fit = math.min(
      (stage.width - 24) / math.max(envelope.width, 1),
      (stage.height - 28) / math.max(envelope.height, 1),
    );
    return fit.clamp(0.8, 10.0);
  }

  void _applyWheels() {
    _wheelFL.visible = _showWheels;
    _wheelFR.visible = _showWheels;
    // Only the two front tyres steer: the rear pair is part of the chassis.
    _wheelFL.yaw = _steer;
    _wheelFR.yaw = _steer;
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    final isPhone = MediaQuery.sizeOf(context).width < 420;

    return Scaffold(
      backgroundColor: const Color(0xFF10141A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF10141A),
        foregroundColor: Colors.white,
        title: Text(
          isPhone ? 'Stack group' : 'Sprite stack group / children',
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: _spinning ? 'Stop spinning' : 'Auto spin',
            icon:
                Icon(_spinning ? Icons.pause_circle_outline : Icons.threesixty),
            onPressed: () => setState(() => _spinning = !_spinning),
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Failed to load the car: $_error',
                  style: const TextStyle(color: Colors.redAccent),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : group == null
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(
                  child: LayoutBuilder(
                    builder: (context, body) {
                      final reserve = math.min(
                        320.0,
                        math.max(190.0, body.maxHeight * 0.4),
                      );
                      final stage = Size(
                        body.maxWidth,
                        math.max(150.0, body.maxHeight - reserve),
                      );
                      final scale = _fitScale(group, stage);

                      return Column(
                        children: [
                          SizedBox(
                            width: stage.width,
                            height: stage.height,
                            child: _buildStage(group, stage, scale),
                          ),
                          Expanded(child: _buildControls()),
                        ],
                      );
                    },
                  ),
                ),
    );
  }

  Widget _buildStage(SpriteStackGroup group, Size stage, double scale) {
    _applyWheels();
    // Centre the envelope of a whole turn, not the box of the current yaw:
    // `rectAt(Offset.zero)` is the box relative to the position the group is
    // drawn at, and the envelope is the same at every angle, so the anchor
    // stays put and the car spins in place instead of bobbing.
    final box = _spinEnvelope(
      group,
      scale: scale,
      pitch: _pitch,
      outline: _outline,
      shadow: _shadow,
    );
    final position = Offset(
      stage.width / 2 - box.center.dx,
      stage.height / 2 - box.center.dy,
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (details) {
        setState(() {
          _spinning = false;
          _yaw += details.delta.dx * 0.015;
          _pitch = (_pitch - details.delta.dy * 0.01).clamp(0.05, math.pi / 2);
        });
      },
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFF7FAFC), Color(0xFFDCE4EE)],
          ),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _GroupPainter(
                  group: group,
                  position: position,
                  yaw: _yaw,
                  pitch: _pitch,
                  scale: scale,
                  outline: _outline,
                  shadow: _shadow,
                  steer: _steer,
                  showWheels: _showWheels,
                  showSockets: _showSockets,
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 12,
              child: IgnorePointer(
                child: _Badge(
                  icon: Icons.directions_car,
                  text: 'chassis 15 slices + 2 front wheels',
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 12,
              child: IgnorePointer(
                child: _Badge(
                  icon: Icons.tune,
                  text: 'steer ${(_steer * 180 / math.pi).round()}°',
                ),
              ),
            ),
            const Positioned(
              bottom: 8,
              right: 12,
              child: IgnorePointer(
                child: _Badge(
                  icon: Icons.touch_app,
                  text: 'Drag to rotate',
                  dim: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControls() {
    return Material(
      color: const Color(0xFF161B22),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'SpriteStackGroup',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.white70,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'The chassis is the parent; the two front tyres are children '
              'with their own offset, yaw, scale and frame. Only they are '
              'steered — the body never turns them. Every slice of every '
              'child is sorted into the chassis z order and drawn in one '
              'buffer, so the car occludes like a single strip.',
              style: TextStyle(fontSize: 11, color: Colors.white38),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _toggle(
                  label: 'Wheels',
                  value: _showWheels,
                  onChanged: (value) => setState(() => _showWheels = value),
                ),
                _toggle(
                  label: 'Auto steer',
                  value: _autoSteer,
                  onChanged: (value) => setState(() => _autoSteer = value),
                ),
                _toggle(
                  label: 'Outline',
                  value: _outline,
                  onChanged: (value) => setState(() => _outline = value),
                ),
                _toggle(
                  label: 'Shadow',
                  value: _shadow != SpriteStackShadowMode.none,
                  onChanged: (value) => setState(() => _shadow = value
                      ? SpriteStackShadowMode.cast
                      : SpriteStackShadowMode.none),
                ),
                _toggle(
                  label: 'Sockets',
                  value: _showSockets,
                  onChanged: (value) => setState(() => _showSockets = value),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                const SizedBox(
                  width: 84,
                  child: Text(
                    'Steering',
                    style: TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: _steer,
                    min: -0.6,
                    max: 0.6,
                    onChanged: (value) => setState(() {
                      _autoSteer = false;
                      _steer = value;
                    }),
                  ),
                ),
                SizedBox(
                  width: 44,
                  child: Text(
                    '${(_steer * 180 / math.pi).round()}°',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 11, color: Colors.white54),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                const SizedBox(
                  width: 84,
                  child: Text(
                    'Pitch',
                    style: TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: _pitch,
                    min: 0.05,
                    max: math.pi / 2,
                    onChanged: (value) => setState(() => _pitch = value),
                  ),
                ),
                const SizedBox(width: 44),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'The group renders one buffer, one outline and one shadow for '
              'the whole car — the children cost their slices, not a second '
              'sprite. The rear tyres stay painted in the chassis: they never '
              'turn, so they need no child at all.',
              style: TextStyle(fontSize: 11, color: Colors.white24),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toggle({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Switch(value: value, onChanged: onChanged),
        const SizedBox(width: 4),
        Text(label,
            style: const TextStyle(fontSize: 12, color: Colors.white70)),
      ],
    );
  }
}

class _GroupPainter extends CustomPainter {
  const _GroupPainter({
    required this.group,
    required this.position,
    required this.yaw,
    required this.pitch,
    required this.scale,
    required this.outline,
    required this.shadow,
    required this.steer,
    required this.showWheels,
    required this.showSockets,
  });

  final SpriteStackGroup group;
  final Offset position;
  final double yaw;
  final double pitch;
  final double scale;
  final bool outline;
  final SpriteStackShadowMode shadow;

  /// The children are mutated in place rather than rebuilt, so the pose is a
  /// painter field like every other input: that is what makes `shouldRepaint`
  /// notice that a wheel turned while the group itself did not.
  final double steer;
  final bool showWheels;
  final bool showSockets;

  @override
  void paint(Canvas canvas, Size size) {
    group.render(
      canvas,
      position: position,
      shadowColor: kDemoShadow,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      outline: outline,
      shadow: shadow,
    );
    if (!showSockets) return;
    // Every socket projected through the same camera the group just drew
    // with: the dots land on the wheels and the rear wing, which is what a
    // game would use to hang smoke, flashes or damage numbers on the car.
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFFFFFFFF);
    final dot = Paint()..color = const Color(0xE6FF2D6F);
    for (final name in group.sockets.keys) {
      final point = position +
          group.socketPosition(name, yaw: yaw, pitch: pitch, scale: scale);
      canvas.drawCircle(point, 5, dot);
      canvas.drawCircle(point, 5, ring);
    }
  }

  @override
  bool shouldRepaint(covariant _GroupPainter oldDelegate) =>
      oldDelegate.group != group ||
      oldDelegate.position != position ||
      oldDelegate.yaw != yaw ||
      oldDelegate.pitch != pitch ||
      oldDelegate.scale != scale ||
      oldDelegate.outline != outline ||
      oldDelegate.shadow != shadow ||
      oldDelegate.steer != steer ||
      oldDelegate.showWheels != showWheels ||
      oldDelegate.showSockets != showSockets;
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.text, this.dim = false});

  final IconData icon;
  final String text;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: dim ? 0.45 : 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Colors.white70),
          const SizedBox(width: 6),
          Text(
            text,
            style: const TextStyle(
              fontSize: 11,
              color: Colors.white,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
