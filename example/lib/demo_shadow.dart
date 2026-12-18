import 'dart:ui' show Color;

/// Ground shadow colour for the demo screens.
///
/// The package's default is a dark, translucent tint (`0x55000000`) — the
/// shadow you want over a circuit or a night scene. Every screen in this
/// example draws its prop on a pale card, where that tint disappears, so they
/// ask for the light grey they were tuned with instead.
const Color kDemoShadow = Color(0xFFBAC6D4);
