import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'stack_metrics.dart';
import 'demo_shadow.dart';

/// Roof cutaway demo: the house drops its roof so the interior shows.
///
/// The house strip (`sprites/house/slices.png`, 29 slices) is a full volume:
/// slices 0–6 are the plot and floor, 7–16 the walls with furniture, 17–28 the
/// roof and chimney. A [SliceCut] hides everything above a continuous
/// frontier, so the same asset gives three useful views:
///
/// * `top: 29` — the whole house;
/// * `top: 17` — roof gone, interior and furniture visible;
/// * `top: 7`  — walls gone too, a pure floor plan.
///
/// Nothing is re-exported and no alpha blending is used: the slices simply are
/// not drawn, and a fractional frontier dissolves with a 4×4 Bayer dither.
class CutawayScreen extends StatefulWidget {
  const CutawayScreen({super.key});

  @override
  State<CutawayScreen> createState() => _CutawayScreenState();
}

class _CutawayScreenState extends State<CutawayScreen>
    with TickerProviderStateMixin {
  static const String _asset = 'sprites/house/slices.png';
  static const int _sliceCount = 29;

  /// [_sliceCount] as a double, so the cut frontier arithmetic stays typed.
  static final double _total = _sliceCount.toDouble();

  /// Roof gone: walls, rooms and furniture stay.
  static const double _roofTop = 17;

  /// Walls gone too: the floor plan.
  static const double _floorTop = 7;

  static const double _spacing = 1;

  late final Ticker _spinTicker;
  late final AnimationController _roofController;

  /// Frontier the roof animation is travelling to, in slices.
  Animation<double> _roofAnimation = AlwaysStoppedAnimation<double>(_total);

  SpriteStack? _stack;
  Object? _error;

  /// Measured height of the visible pixels; `null` until the offscreen pass
  /// finishes (the painter then falls back to the slice box).
  double? _projectedHeight;

  /// Current `SliceCut.top`, in slices. `_sliceCount` means "no cut".
  double _top = _total;

  double _yaw = 0.55;
  double _pitch = SpriteStack.defaultPitch;
  bool _spinning = true;
  bool _outline = true;
  bool _shadow = true;

  Duration _lastTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _roofController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..addListener(() {
        setState(() => _top = _roofAnimation.value);
      });
    _spinTicker = createTicker(_onTick)..start();

    SpriteStack.load(_asset, sliceCount: _sliceCount).then((stack) async {
      if (!mounted) {
        stack.dispose();
        return;
      }
      // Show the house as soon as the strip is decoded; measuring the
      // silhouette only refines the centring.
      setState(() => _stack = stack);
      final height = await measureProjectedHeight(stack);
      if (!mounted || _stack != stack) return;
      setState(() => _projectedHeight = height);
    }, onError: (Object error) {
      if (mounted) setState(() => _error = error);
    });
  }

  void _onTick(Duration elapsed) {
    final delta = (elapsed - _lastTick).inMicroseconds / 1000000;
    _lastTick = elapsed;
    if (!_spinning) return;
    setState(() => _yaw += delta * 0.55);
  }

  @override
  void dispose() {
    _spinTicker.dispose();
    _roofController.dispose();
    _stack?.dispose();
    super.dispose();
  }

  /// Eases the frontier to [target] slices. Tapping a preset mid-flight
  /// restarts from wherever the cut currently is, so it never jumps.
  void _animateTop(double target) {
    _roofAnimation = Tween<double>(begin: _top, end: target).animate(
      CurvedAnimation(parent: _roofController, curve: Curves.easeInOutCubic),
    );
    _roofController.forward(from: 0);
  }

  void _setTop(double value) {
    _roofController.stop();
    setState(() => _top = value);
  }

  void _toggleRoof() {
    if (_top > _roofTop + 0.01) {
      _animateTop(_roofTop);
    } else {
      _animateTop(_total);
    }
  }

  /// Largest art-pixel scale that keeps the whole (uncut) house inside the
  /// stage, using the worst-case footprint over every yaw so the size does not
  /// pulse while it spins.
  double _fitScale(SpriteStack stack, Size stage) {
    final w = stack.sliceWidth.toDouble();
    final h = stack.sliceHeight.toDouble();
    final n = stack.sliceCount.toDouble();
    final squash = SpriteStack.squashFor(_pitch);
    final maxWidth = math.sqrt(w * w + h * h) + 8; // outline + shadow margin
    final maxHeight = ((w + h) / math.sqrt2) * squash + (n - 1) * _spacing + 36;
    final fit = math.min(
      (stage.width - 20) / maxWidth,
      (stage.height - 28) / maxHeight,
    );
    return fit.clamp(0.8, 10.0);
  }

  String get _cutLabel => _top >= _sliceCount - 1e-9
      ? 'cut: null — full stack'
      : 'SliceCut(top: ${_top.toStringAsFixed(1)})';

  String get _sliceLabel {
    final rounded = _top.roundToDouble() == _top;
    final value = rounded ? _top.toStringAsFixed(0) : _top.toStringAsFixed(1);
    return '$value of $_sliceCount slices';
  }

  @override
  Widget build(BuildContext context) {
    final stack = _stack;
    final isPhone = MediaQuery.sizeOf(context).width < 420;

    return Scaffold(
      backgroundColor: const Color(0xFF10141A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF10141A),
        foregroundColor: Colors.white,
        title: Text(
          isPhone ? 'Roof cutaway' : 'Roof cutaway / SliceCut',
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: _spinning ? 'Stop spinning' : 'Auto spin',
            icon:
                Icon(_spinning ? Icons.pause_circle_outline : Icons.threesixty),
            onPressed: () => setState(() => _spinning = !_spinning),
          ),
          IconButton(
            tooltip:
                _top > _roofTop + 0.01 ? 'Close the roof' : 'Open the roof',
            icon: Icon(_top > _roofTop + 0.01
                ? Icons.roofing
                : Icons.visibility_outlined),
            onPressed: _toggleRoof,
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Failed to load the house: $_error',
                  style: const TextStyle(color: Colors.redAccent),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : stack == null
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(
                  child: LayoutBuilder(
                    builder: (context, body) {
                      // The sheet never takes more than 42% of the body, so
                      // the stage always keeps a usable share on short screens.
                      final reserve = math.min(
                        340.0,
                        math.max(190.0, body.maxHeight * 0.42),
                      );
                      final stage = Size(
                        body.maxWidth,
                        math.max(150.0, body.maxHeight - reserve),
                      );
                      final scale = _fitScale(stack, stage);

                      return Column(
                        children: [
                          SizedBox(
                            width: stage.width,
                            height: stage.height,
                            child: _buildStage(stack, stage, scale),
                          ),
                          Expanded(
                            child: _buildControls(),
                          ),
                        ],
                      );
                    },
                  ),
                ),
    );
  }

  Widget _buildStage(SpriteStack stack, Size stage, double scale) {
    final visible = _top;
    final offset = stackCenterOffset(
      stack,
      canvas: stage,
      scale: scale,
      pitch: _pitch,
      spacing: _spacing,
      projectedHeight: _projectedHeight,
      visibleSlices: visible,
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
                painter: SpriteStackPainter(
                  shadowColor: kDemoShadow,
                  stack: stack,
                  yaw: _yaw,
                  pitch: _pitch,
                  scale: scale,
                  spacing: _spacing,
                  offset: offset,
                  cut: _top >= _sliceCount - 1e-9 ? null : SliceCut(top: _top),
                  outline: _outline,
                  shadow: _shadow
                      ? SpriteStackShadowMode.cast
                      : SpriteStackShadowMode.none,
                ),
              ),
            ),
            // Slice meter: how much of the volume is still drawn.
            Positioned(
              left: 14,
              top: 58,
              bottom: 24,
              child: IgnorePointer(
                child: _SliceMeter(
                  visible: _top / _sliceCount,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 12,
              child: IgnorePointer(
                child: _Badge(
                  icon: Icons.home,
                  text: '$_sliceCount slices · '
                      '${stack.sliceWidth}×${stack.sliceHeight} px',
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 12,
              child: IgnorePointer(
                child: _Badge(
                  icon: _top > _roofTop + 0.01
                      ? Icons.roofing
                      : Icons.chair_outlined,
                  text: _top > _roofTop + 0.01
                      ? 'roof on'
                      : _top > _floorTop + 0.01
                          ? 'interior'
                          : 'floor plan',
                ),
              ),
            ),
            Positioned(
              bottom: 8,
              right: 12,
              child: IgnorePointer(
                child: const _Badge(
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
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _preset('Closed', _total),
                _preset('Roof off', _roofTop),
                _preset('Floor plan', _floorTop),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.content_cut, size: 16, color: Colors.white54),
                const SizedBox(width: 8),
                Expanded(
                  child: Slider(
                    value: _top.clamp(_floorTop, _total),
                    min: _floorTop,
                    max: _total,
                    divisions: ((_sliceCount - _floorTop) * 2).round(),
                    label: _top.toStringAsFixed(1),
                    onChanged: _setTop,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _cutLabel,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: Colors.white,
                    ),
                  ),
                ),
                Text(
                  _sliceLabel,
                  style: const TextStyle(fontSize: 12, color: Colors.white54),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 20,
              runSpacing: 4,
              children: [
                _toggle(
                  label: 'Outline',
                  value: _outline,
                  onChanged: (value) => setState(() => _outline = value),
                ),
                _toggle(
                  label: 'Shadow',
                  value: _shadow,
                  onChanged: (value) => setState(() => _shadow = value),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Slices above cut.top are simply not drawn: the roof comes off '
              'with no extra art and no alpha blending.',
              style: TextStyle(fontSize: 11, color: Colors.white38),
            ),
          ],
        ),
      ),
    );
  }

  Widget _preset(String label, double top) {
    final selected = (_top - top).abs() < 0.01;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => _animateTop(top),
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

/// Vertical bar that fills from the ground up to the cut frontier.
class _SliceMeter extends StatelessWidget {
  const _SliceMeter({required this.visible, required this.color});

  /// Fraction of the volume that is still drawn, `0..1`.
  final double visible;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 6,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: FractionallySizedBox(
          heightFactor: visible.clamp(0.0, 1.0),
          child: Container(
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
      ),
    );
  }
}
