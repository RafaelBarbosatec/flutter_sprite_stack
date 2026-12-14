import 'track_layout.dart';

/// Autódromo José Carlos Pace — Interlagos.
///
/// The centreline traced from an aerial photo, in metres with +y down (the
/// game's orientation). The lap runs **anti-clockwise**, the way the real
/// circuit is raced.
///
/// The route is stored **in lap order**: the car drives from `route[i]` towards
/// `route[i + 1]`, and the last point closes back onto the first. Reversing the
/// list therefore reverses the circuit — which is exactly what it is for.
const TrackLayout interlagos = TrackLayout(
  id: 'interlagos',
  name: 'Interlagos',
  officialName: 'Autódromo José Carlos Pace',
  country: 'Brasil',
  countryCode: 'BR',
  // Mid straight: where the car starts and the start/finish line sits.
  startIndex: 65,
  route: [
    (27.1, 471.4),
    (40.0, 458.6),
    (75.7, 385.7),
    (100.0, 368.6),
    (131.4, 368.6),
    (195.7, 382.9),
    (230.0, 382.9),
    (281.4, 372.9),
    (338.6, 347.1),
    (371.4, 320.0),
    (394.3, 287.1),
    (410.0, 241.4),
    (411.4, 201.4),
    (378.6, 55.7),
    (261.4, -374.3),
    (245.7, -397.1),
    (231.4, -404.3),
    (192.9, -407.1),
    (95.7, -397.1),
    (54.3, -384.3),
    (30.0, -368.6),
    (5.7, -338.6),
    (-114.3, -90.0),
    (-145.7, -58.6),
    (-202.9, -41.4),
    (-264.3, -40.0),
    (-308.6, -52.9),
    (-332.9, -77.1),
    (-375.7, -151.4),
    (-381.4, -171.4),
    (-377.1, -188.6),
    (-347.1, -204.3),
    (-321.4, -204.3),
    (-278.6, -194.3),
    (-250.0, -197.1),
    (-234.3, -204.3),
    (-220.0, -218.6),
    (-217.1, -240.0),
    (-231.4, -258.6),
    (-245.7, -265.7),
    (-304.3, -284.3),
    (-342.9, -302.9),
    (-381.4, -348.6),
    (-384.3, -362.9),
    (-368.6, -375.7),
    (-348.6, -377.1),
    (-240.0, -337.1),
    (-185.7, -335.7),
    (-144.3, -345.7),
    (-111.4, -362.9),
    (-87.1, -395.7),
    (-50.0, -484.3),
    (-47.1, -508.6),
    (-65.7, -532.9),
    (-92.9, -542.9),
    (-127.1, -545.7),
    (-164.3, -540.0),
    (-205.7, -524.3),
    (-368.6, -440.0),
    (-415.7, -400.0),
    (-432.9, -374.3),
    (-435.7, -360.0),
    (-455.7, -145.7),
    (-440.0, -90.0),
    (-414.3, -42.9),
    // Mid straight: where the car starts and the start/finish line sits.
    (-258.0, 186.0),
    (-101.4, 415.7),
    (-81.4, 438.6),
    (-47.1, 465.7),
    (-20.0, 477.1),
    (8.6, 478.6),
  ],
);

/// Every circuit the game ships with.
///
/// A second track is a new file next to this one plus a line here; the home
/// card, the race screen and the HUD read everything they need from the layout.
const List<TrackLayout> kTracks = [interlagos];
