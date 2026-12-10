import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'home/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
