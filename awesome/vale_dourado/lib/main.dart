import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';

import 'controls.dart';
import 'orbit.dart';
import 'village.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(Diorama(orbit: Orbit()));
}

class Diorama extends StatelessWidget {
  const Diorama({super.key, required this.orbit});
  final Orbit orbit;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Vale Dourado',
    home: Viewer(orbit: orbit),
  );
}

class Viewer extends StatefulWidget {
  const Viewer({super.key, required this.orbit});
  final Orbit orbit;
  @override
  State<Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<Viewer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  Orbit get orbit => widget.orbit;
  Village? village;
  late final Ticker ticker;
  String? error;
  Size view = Size.zero, screen = Size.zero;
  Duration? previous;
  double pinch = 1;
  ui.Image? frame;
  bool controls = true;
  bool get walking => village?.walk.active ?? false;
  void changed() => orbit.dirty = true;
  void toggle() {
    if (village == null) return;
    final walk = village!.walk;
    walk.stop();
    walk.active = !walk.active;
    orbit.playing = false;
    controls = true;
    changed();
  }

  void home() {
    if (walking) {
      village!.walk.recenter();
      changed();
    } else {
      orbit.reset();
    }
  }

  void magnify(double factor) {
    if (walking) {
      village!.walk.magnify(factor);
      changed();
    } else {
      orbit.magnify(factor);
    }
  }

  bool key(KeyEvent event) {
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.keyE ||
            (event.logicalKey == LogicalKeyboardKey.escape && walking))) {
      toggle();
      return true;
    }
    if (walking &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyC) {
      home();
      return true;
    }
    if (walking) changed();
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    village?.walk.stop();
    changed();
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(key);
    WidgetsBinding.instance.addObserver(this);
    ticker = createTicker(tick);
    load();
  }

  Future<void> load() async {
    final world = Village();
    try {
      await world.load();
      if (!mounted) {
        world.dispose();
        return;
      }
      village = world;
      ticker.start();
    } catch (e, stack) {
      world.dispose();
      fail(e, stack);
    }
  }

  void fail(Object e, StackTrace stack) {
    debugPrint('$e\n$stack');
    if (mounted) setState(() => error = e.toString());
  }

  void tick(Duration elapsed) {
    final dt = ((elapsed - (previous ?? elapsed)).inMicroseconds / 1e6)
        .clamp(0.0, .05)
        .toDouble();
    previous = elapsed;
    if (walking) {
      final w = village!.walk;
      final kb = HardwareKeyboard.instance;
      double down(LogicalKeyboardKey a, LogicalKeyboardKey b) =>
          kb.isLogicalKeyPressed(a) || kb.isLogicalKeyPressed(b) ? 1 : 0;
      final direction = Offset(
        down(LogicalKeyboardKey.keyD, LogicalKeyboardKey.arrowRight) -
            down(LogicalKeyboardKey.keyA, LogicalKeyboardKey.arrowLeft),
        down(LogicalKeyboardKey.keyS, LogicalKeyboardKey.arrowDown) -
            down(LogicalKeyboardKey.keyW, LogicalKeyboardKey.arrowUp),
      );
      if (direction != Offset.zero ||
          w.stickActive ||
          w.settling ||
          w.frame != 0 ||
          orbit.dirty) {
        w.tick(dt, direction, kb.isShiftPressed);
        changed();
      }
    }
    if (view.isEmpty || (!orbit.dirty && !orbit.playing)) return;
    if (orbit.playing) orbit.yaw += dt * .22;
    orbit.dirty = false;
    try {
      final next = village!.render(orbit, view);
      setState(() => frame = next);
    } catch (e, s) {
      ticker.stop();
      fail(e, s);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(key);
    WidgetsBinding.instance.removeObserver(this);
    ticker.dispose();
    village?.dispose();
    super.dispose();
  }

  Widget button(
    String label,
    IconData icon,
    VoidCallback action, [
    bool selected = false,
  ]) => IconButton(
    tooltip: label,
    onPressed: action,
    color: selected ? const Color(0xffffbd55) : const Color(0xffffedc7),
    icon: Icon(icon, size: 21),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff292235),
    body: LayoutBuilder(
      builder: (context, bounds) {
        screen = bounds.biggest;
        if (screen.isEmpty) return const SizedBox.shrink();
        final quality = min(1.6, 1536 / screen.longestSide);
        final size = Size(
          max(1, (screen.width * quality).roundToDouble()),
          max(1, (screen.height * quality).roundToDouble()),
        );
        if (view != size) {
          view = size;
          orbit.dirty = true;
        }
        if (error != null || frame == null) {
          return Center(
            child: Text(
              error ?? 'VALE  DOURADO',
              style: const TextStyle(
                color: Color(0xffffda89),
                fontWeight: FontWeight.bold,
                letterSpacing: 3,
              ),
            ),
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) {
                  magnify(exp(-event.scrollDelta.dy * .0016));
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: walking
                    ? null
                    : () => setState(() => controls = !controls),
                onDoubleTap: home,
                onScaleStart: (_) {
                  pinch = 1;
                },
                onScaleUpdate: (d) {
                  if (d.scale <= 0) return;
                  magnify(d.scale / pinch);
                  pinch = d.scale;
                  if (walking) {
                    if (d.pointerCount > 1) return;
                    village!.walk.look(d.focalPointDelta, screen);
                    return;
                  }
                  orbit.drag(
                    d.focalPointDelta,
                    screen,
                    pan: d.pointerCount > 1,
                  );
                },
                child: FittedBox(
                  fit: BoxFit.fill,
                  child: SizedBox.fromSize(
                    size: view,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CustomPaint(painter: Terrain(village!)),
                        SpriteStackGpuFrame(image: frame),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (walking) WalkPad(walk: village!.walk, changed: changed),
            if (controls)
              SafeArea(
                child: Align(
                  alignment: walking
                      ? Alignment.topCenter
                      : Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Material(
                        color: const Color(0xef282137),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(23),
                          side: const BorderSide(
                            color: Color(0xffffd38a),
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            button(
                              walking
                                  ? 'Atrás da Nina (C)'
                                  : 'Voltar à vista inicial',
                              walking
                                  ? Icons.center_focus_strong
                                  : Icons.home_rounded,
                              home,
                            ),
                            button('Afastar', Icons.remove, () => magnify(.83)),
                            button(
                              'Aproximar',
                              Icons.add,
                              () => magnify(1 / .83),
                            ),
                            button(
                              walking
                                  ? 'Voltar à órbita (E)'
                                  : 'Explorar a pé (E)',
                              walking
                                  ? Icons.public
                                  : Icons.directions_walk_rounded,
                              toggle,
                              true,
                            ),
                            if (!walking)
                              button(
                                'Mover a câmera',
                                Icons.pan_tool_alt_outlined,
                                () {
                                  orbit.moving = !orbit.moving;
                                  orbit.dirty = true;
                                },
                                orbit.moving,
                              ),
                            if (!walking)
                              button(
                                'Órbita automática',
                                orbit.playing
                                    ? Icons.pause
                                    : Icons.play_arrow_rounded,
                                () {
                                  orbit.playing = !orbit.playing;
                                  orbit.dirty = true;
                                },
                                orbit.playing,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}
