import 'track_layout.dart';

/// Autódromo José Carlos Pace — Interlagos.
///
/// The centreline traced from an aerial photo: the long pit straight runs
/// bottom-right to top-left, the Senna S sits at the top left, the Sol curve
/// closes the top, and the Mergulho/Junção pair ends the lap. Coordinates are
/// metres with +y down, the game's orientation.
const TrackLayout interlagos = TrackLayout(
  id: 'interlagos',
  name: 'Interlagos',
  officialName: 'Autódromo José Carlos Pace',
  country: 'Brasil',
  countryCode: 'BR',
  // Mid straight: where the car starts and the start/finish line sits.
  startIndex: 5,
  route: [
    (8.6, 478.6),
    (-20.0, 477.1),
    (-47.1, 465.7),
    (-81.4, 438.6),
    (-101.4, 415.7),
    // Mid straight: where the car starts and the start/finish line sits.
    (-258.0, 186.0),
    (-414.3, -42.9),
    (-440.0, -90.0),
    (-455.7, -145.7),
    (-435.7, -360.0),
    (-432.9, -374.3),
    (-415.7, -400.0),
    (-368.6, -440.0),
    (-205.7, -524.3),
    (-164.3, -540.0),
    (-127.1, -545.7),
    (-92.9, -542.9),
    (-65.7, -532.9),
    (-47.1, -508.6),
    (-50.0, -484.3),
    (-87.1, -395.7),
    (-111.4, -362.9),
    (-144.3, -345.7),
    (-185.7, -335.7),
    (-240.0, -337.1),
    (-348.6, -377.1),
    (-368.6, -375.7),
    (-384.3, -362.9),
    (-381.4, -348.6),
    (-342.9, -302.9),
    (-304.3, -284.3),
    (-245.7, -265.7),
    (-231.4, -258.6),
    (-217.1, -240.0),
    (-220.0, -218.6),
    (-234.3, -204.3),
    (-250.0, -197.1),
    (-278.6, -194.3),
    (-321.4, -204.3),
    (-347.1, -204.3),
    (-377.1, -188.6),
    (-381.4, -171.4),
    (-375.7, -151.4),
    (-332.9, -77.1),
    (-308.6, -52.9),
    (-264.3, -40.0),
    (-202.9, -41.4),
    (-145.7, -58.6),
    (-114.3, -90.0),
    (5.7, -338.6),
    (30.0, -368.6),
    (54.3, -384.3),
    (95.7, -397.1),
    (192.9, -407.1),
    (231.4, -404.3),
    (245.7, -397.1),
    (261.4, -374.3),
    (378.6, 55.7),
    (411.4, 201.4),
    (410.0, 241.4),
    (394.3, 287.1),
    (371.4, 320.0),
    (338.6, 347.1),
    (281.4, 372.9),
    (230.0, 382.9),
    (195.7, 382.9),
    (131.4, 368.6),
    (100.0, 368.6),
    (75.7, 385.7),
    (40.0, 458.6),
    (27.1, 471.4),
    // The trace ends within 1.4 m of where it started; the closing segment is
    // implicit, so a duplicate vertex would only add a zero-length knot at the
    // start/finish line.
  ],
);

/// Every circuit the game ships with.
///
/// A second track is a new file next to this one plus a line here; the home
/// card, the race screen and the HUD read everything they need from the layout.
const List<TrackLayout> kTracks = [interlagos];
