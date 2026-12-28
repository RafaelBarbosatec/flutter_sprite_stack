import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'stack_metrics.dart';
import 'demo_shadow.dart';

/// One paint job reachable from the chips.
///
/// A variant is either an **exact ARGB map** (`withPalette`) or a **hue window**
/// (`withHueShift`). Both produce a new [SpriteStack]; the original is kept for
/// the "Stock" chip.
class _Paint {
  const _Paint.stock(this.label)
      : colors = null,
        fromHue = null,
        toHue = null;

  const _Paint.keys(this.label, this.colors)
      : fromHue = null,
        toHue = null;

  const _Paint.hue(this.label, this.fromHue, this.toHue) : colors = null;

  final String label;
  final Map<int, int>? colors;
  final double? fromHue;
  final double? toHue;

  bool get isStock => colors == null && fromHue == null;

  /// What the demo passes to the API, shown in the readout.
  String get code {
    final colors = this.colors;
    if (colors != null) {
      final entries = colors.entries
          .map((e) => '0x${e.key.toRadixString(16).toUpperCase()}: '
              '0x${e.value.toRadixString(16).toUpperCase()}')
          .join(', ');
      return 'withPalette({$entries})';
    }
    if (fromHue != null) {
      return 'withHueShift(fromHue: $fromHue, toHue: $toHue)';
    }
    return 'stack (no variant)';
  }
}

/// The car's body is three flat reds; every other colour is untouched by the
/// key maps. These are the exact values in `sprites/car/slices.png`.
const int _bodyRed = 0xFFD02028;
const int _highlightRed = 0xFFF0463C;
const int _shadowRed = 0xFF8C141C;

const List<_Paint> _paints = [
  _Paint.stock('Stock'),
  _Paint.keys('Blue · keys', {
    _bodyRed: 0xFF1E5AD0,
    _highlightRed: 0xFF4D86F0,
    _shadowRed: 0xFF123A8C,
  }),
  _Paint.keys('Green · keys', {
    _bodyRed: 0xFF1E9E45,
    _highlightRed: 0xFF48D06E,
    _shadowRed: 0xFF0F6428,
  }),
  _Paint.hue('Blue · hue', 357, 212),
  _Paint.hue('Purple · hue', 357, 280),
  _Paint.hue('Green · hue', 357, 130),
];

/// Palette-swap demo: one strip, many paint jobs, no re-export.
///
/// The first chips use [SpriteStack.withPalette] with **exact ARGB keys** — the
/// marker-colour workflow. The hue chips use [SpriteStack.withHueShift], which
/// rotates every pixel inside a window around the source hue while keeping its
/// own saturation and brightness, so highlights and panel lines survive.
///
/// Both are load-time operations: each variant is computed once and cached. The
/// per-frame cost of switching paint is zero.
class PaletteScreen extends StatefulWidget {
  const PaletteScreen({super.key});

  @override
  State<PaletteScreen> createState() => _PaletteScreenState();
}

class _PaletteScreenState extends State<PaletteScreen>
    with TickerProviderStateMixin {
  static const String _asset = 'sprites/car/slices.png';
  static const int _sliceCount = 15;

  late final Ticker _spinTicker;

  SpriteStack? _stack;
  Object? _error;
  double? _projectedHeight;

  final Map<int, SpriteStack> _variants = {};
  int _selected = 0;
  bool _applying = false;
  int _generation = 0;

  double _yaw = 0.55;
  double _pitch = SpriteStack.defaultPitch;
  bool _spinning = true;
  bool _outline = true;
  bool _shadow = true;

  Duration _lastTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _spinTicker = createTicker(_onTick)..start();

    SpriteStack.load(_asset, sliceCount: _sliceCount).then((stack) async {
      if (!mounted) {
        stack.dispose();
        return;
      }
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
    setState(() => _yaw += delta * 0.7);
  }

  @override
  void dispose() {
    _spinTicker.dispose();
    for (final variant in _variants.values) {
      variant.dispose();
    }
    _stack?.dispose();
    super.dispose();
  }

  Future<void> _select(int index) async {
    final generation = ++_generation;
    final paint = _paints[index];

    if (paint.isStock || _variants.containsKey(index)) {
      setState(() {
        _selected = index;
        _applying = false;
      });
      return;
    }

    setState(() {
      _selected = index;
      _applying = true;
    });

    final base = _stack!;
    final colors = paint.colors;
    final variant = colors != null
        ? await base.withPalette(colors)
        : await base.withHueShift(
            fromHue: paint.fromHue!,
            toHue: paint.toHue!,
          );

    if (!mounted || generation != _generation) {
      variant.dispose();
      return;
    }
    setState(() {
      _variants[index] = variant;
      _applying = false;
    });
  }

  SpriteStack? get _visible => _variants[_selected] ?? _stack;

  double _fitScale(SpriteStack stack, Size stage) {
    final w = stack.sliceWidth.toDouble();
    final h = stack.sliceHeight.toDouble();
    final n = stack.sliceCount.toDouble();
    final squash = SpriteStack.squashFor(_pitch);
    final maxWidth = math.sqrt(w * w + h * h) + 8;
    final maxHeight = ((w + h) / math.sqrt2) * squash + (n - 1) + 36;
    final fit = math.min(
      (stage.width - 20) / maxWidth,
      (stage.height - 28) / maxHeight,
    );
    return fit.clamp(0.8, 10.0);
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
          isPhone ? 'Palette swap' : 'Palette swap / withPalette',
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
          : stack == null
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(
                  child: LayoutBuilder(
                    builder: (context, body) {
                      final reserve = math.min(
                        340.0,
                        math.max(190.0, body.maxHeight * 0.42),
                      );
                      final stage = Size(
                        body.maxWidth,
                        math.max(150.0, body.maxHeight - reserve),
                      );
                      final visible = _visible ?? stack;
                      final scale = _fitScale(visible, stage);

                      return Column(
                        children: [
                          SizedBox(
                            width: stage.width,
                            height: stage.height,
                            child: _buildStage(visible, stage, scale),
                          ),
                          Expanded(child: _buildControls()),
                        ],
                      );
                    },
                  ),
                ),
    );
  }

  Widget _buildStage(SpriteStack stack, Size stage, double scale) {
    final offset = stackCenterOffset(
      stack,
      canvas: stage,
      scale: scale,
      pitch: _pitch,
      projectedHeight: _projectedHeight,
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
                  offset: offset,
                  outline: _outline,
                  shadow: _shadow
                      ? SpriteStackShadowMode.cast
                      : SpriteStackShadowMode.none,
                ),
              ),
            ),
            if (_applying)
              const Positioned.fill(
                child: IgnorePointer(
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
            Positioned(
              top: 8,
              left: 12,
              child: IgnorePointer(
                child: _Badge(
                  icon: Icons.directions_car,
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
                  icon: Icons.palette,
                  text: _applying ? 'applying…' : _paints[_selected].label,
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
    final paint = _paints[_selected];
    final keyPaints = <int>[1, 2];
    final huePaints = <int>[3, 4, 5];

    return Material(
      color: const Color(0xFF161B22),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SectionLabel('Exact ARGB keys — withPalette'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _chip(0, 'Stock'),
                for (final index in keyPaints)
                  _chip(index, _paints[index].label),
              ],
            ),
            const SizedBox(height: 12),
            const _SectionLabel('Hue window — withHueShift'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final index in huePaints)
                  _chip(index, _paints[index].label),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              paint.code,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'withPalette matches exact 0xAARRGGBB values: the car body has '
              'three flat reds, so mapping them repaints the bodywork while '
              'tyres, glass and the yellow decals stay byte-identical. '
              'withHueShift rotates a window around the source hue and keeps '
              'each pixel\'s saturation and brightness.',
              style: TextStyle(fontSize: 11, color: Colors.white38),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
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
              'Each variant is one RGBA pass + one decode, computed once and '
              'cached — zero cost per frame.',
              style: TextStyle(fontSize: 11, color: Colors.white24),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(int index, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _selected == index,
      onSelected: (_) => _select(index),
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

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Colors.white70,
        ),
      ),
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
