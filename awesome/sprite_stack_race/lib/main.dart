import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'home/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The game is designed for landscape: the track, the grid and the HUD all
  // assume a wide frame. On mobile this pins it (a no-op on desktop and web).
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(const SpriteStackRaceApp());
}

class SpriteStackRaceApp extends StatelessWidget {
  const SpriteStackRaceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sprite Stack Race',
      debugShowCheckedModeBanner: false,
      theme: buildRaceTheme(),
      home: const HomeScreen(),
    );
  }
}
