import 'dart:ui' show Color;

import 'track_layout.dart';

/// Silverstone Circuit — the British Grand Prix.
///
/// Traced from the circuit's centreline drawing and scaled so the driven lap
/// measures 5,891 m, in metres with +y down (the game's orientation). The lap
/// runs **clockwise**, the way the real circuit is raced.
///
/// The route is stored **in lap order**: the car drives from `route[i]` towards
/// `route[i + 1]`, and the last point closes back onto the first.
const TrackLayout silverstone = TrackLayout(
  id: 'silverstone',
  name: 'Silverstone',
  officialName: 'Silverstone Circuit',
  country: 'Reino Unido',
  countryCode: 'GB',
  // The grid and the start/finish line sit on the straight between Woodcote
  // (18) and Abbey (01), where the chequered flag is drawn on the map.
  startIndex: 0,
  route: [
    (915.2, 192.9),
    (1190.6, 391.4),
    (1231.0, 429.9),
    (1230.2, 513.1),
    (1214.7, 659.7),
    (1332.0, 810.2),
    (1357.3, 885.5),
    (1352.6, 897.4),
    (1304.7, 942.9),
    (1290.4, 970.7),
    (1295.9, 990.5),
    (1313.4, 1013.1),
    (1355.0, 1026.1),
    (1420.3, 1030.1),
    (1467.9, 1013.5),
    (1501.6, 980.6),
    (1904.9, 507.1),
    (1923.1, 439.8),
    (1905.3, 406.1),
    (1903.7, 390.2),
    (1918.7, 366.5),
    (1927.1, 320.9),
    (1935.4, 315.0),
    (1998.8, 328.4),
    (2091.5, 406.1),
    (2114.1, 483.4),
    (2123.6, 540.8),
    (2165.2, 893.4),
    (2168.7, 976.6),
    (2145.4, 1006.3),
    (2111.7, 1033.7),
    (1994.8, 1074.9),
    (1832.4, 1105.4),
    (1596.6, 1119.2),
    (1555.0, 1150.5),
    (1503.5, 1174.7),
    (1422.3, 1152.9),
    (1353.0, 1145.0),
    (1333.2, 1156.5),
    (1267.8, 1175.1),
    (1240.1, 1191.3),
    (1196.5, 1200.5),
    (1158.9, 1182.6),
    (1105.4, 1111.3),
    (1060.2, 1089.1),
    (1045.1, 1055.8),
    (1032.1, 1042.8),
    (538.8, 795.9),
    (396.2, 715.9),
    (318.9, 661.6),
    (298.7, 637.9),
    (284.5, 600.2),
    (300.7, 534.9),
    (330.8, 505.9),
    (459.6, 428.3),
    (581.6, 312.6),
    (606.2, 247.6),
    (600.6, 188.2),
    (626.0, 146.6),
    (681.4, 105.4),
    (715.1, 92.7),
    (762.7, 86.4),
  ],
  // The English summer paddock: drier, more olive greens than the two forests.
  palette: TrackPalette(
    grassA: Color(0xFF6E9445),
    grassB: Color(0xFF688C44),
    grassDark: Color(0xFF54763A),
    grassLight: Color(0xFF7BA350),
  ),
);
