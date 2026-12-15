import 'interlagos.dart';
import 'silverstone.dart';
import 'spa.dart';
import 'track_layout.dart';

/// Every circuit the game ships with, in carousel order.
///
/// A second track is a new file next to this one plus a line here: the home
/// card, the track picker, the loading screen, the HUD and the bots read
/// everything they need from the layout.
const List<TrackLayout> kTracks = [interlagos, spa, silverstone];
