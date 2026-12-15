import 'dart:ui' show Color;

import 'track_layout.dart';

/// Circuit de Spa-Francorchamps — the Belgian Grand Prix.
///
/// Traced from the circuit's silhouette by thinning the outline to its
/// centreline and scaling the lap to 7,004 m, in metres with +y down (the
/// game's orientation). The lap runs **clockwise**, the way the real circuit
/// is raced, and it is the longest one in the game.
///
/// The route is stored **in lap order**: the car drives from `route[i]` towards
/// `route[i + 1]`, and the last point closes back onto the first.
const TrackLayout spa = TrackLayout(
  id: 'spa',
  name: 'Spa-Francorchamps',
  officialName: 'Circuit de Spa-Francorchamps',
  country: 'Bélgica',
  countryCode: 'BE',
  // A third of the way down the start/finish straight, measured from La
  // Source: the chequered flag sits next to turn 18 on the official map, so
  // the line is ~345 m before the hairpin rather than on top of it. The grid
  // needs 26 m of straight behind the line and has ~170 m.
  startIndex: 41,
  route: [
    (-1053.2, 381.6),
    (-924.5, 156.1),
    (-660.6, -91.2),
    (-594.6, -178.2),
    (-435.1, -239.8),
    (-209.6, -392.7),
    (-110.5, -434.5),
    (609.8, -657.8),
    (692.3, -602.8),
    (813.3, -625.9),
    (851.9, -617.1),
    (1053.1, -344.3),
    (1038.9, -289.3),
    (989.4, -281.6),
    (889.2, -410.3),
    (851.9, -426.8),
    (642.8, -359.7),
    (411.8, -313.5),
    (334.8, -272.8),
    (311.8, -223.3),
    (301.8, -157.2),
    (340.3, -58.2),
    (411.8, -4.4),
    (730.8, 118.8),
    (752.8, 156.1),
    (725.3, 277.1),
    (738.5, 321.1),
    (952.0, 469.6),
    (931.0, 546.6),
    (871.6, 629.1),
    (829.9, 657.8),
    (747.3, 653.3),
    (593.3, 571.9),
    (470.1, 447.6),
    (312.8, 190.2),
    (202.8, 118.8),
    (27.0, 57.2),
    (-314.1, 172.6),
    (-506.6, 189.1),
    (-540.7, 143.0),
    (-567.1, 144.1),
    // Start/finish line, a third of the way down the straight.
    (-718.5, 236.1),
    (-927.9, 363.2),
    (-1012.5, 414.6),
    (-1049.9, 417.9),
  ],
  // The Ardennes forest: deeper, cooler greens than Interlagos.
  palette: TrackPalette(
    grassA: Color(0xFF3F7F4C),
    grassB: Color(0xFF3A7747),
    grassDark: Color(0xFF2F6039),
    grassLight: Color(0xFF4C8F59),
  ),
);
