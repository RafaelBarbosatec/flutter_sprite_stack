import 'package:bonfire/bonfire.dart';
import 'package:bonfire/map/base/layer.dart';

import 'track.dart';

/// The flat grass bed under the circuit.
///
/// The visible track itself is painted by `TrackGround`; this map exists for the
/// things a tile map is actually good at: a cheap background that Bonfire culls
/// per screen, and the world size the camera clamps to. One 64 px tile (16 m)
/// covers the whole map, so the old 108x80 atlas of hand-rasterised asphalt and
/// kerb cells — and its pixel-by-pixel boundary pass — is gone.
class TrackTileset {
  TrackTileset(this.track) {
    _tileset = _createTileset();
  }

  final Track track;
  late final PixelTileset _tileset;

  WorldMap buildWorldMap() {
    final tiles = <Tile>[
      for (var r = 0; r < track.rows; r++)
        for (var c = 0; c < track.cols; c++)
          _tileset.tile(
            x: c.toDouble(),
            y: r.toDouble(),
            name: (c + r).isOdd ? 'grass1' : 'grass0',
          ),
    ];
    return WorldMap([Layer(id: 0, name: 'track', tiles: tiles)]);
  }

  PixelTileset _createTileset() {
    final size = Track.tileSize.toInt();
    final palette = track.layout.palette;
    return PixelTileset(
      tileSize: Track.tileSize,
      palette: {
        'g': palette.grassA,
        'h': palette.grassB,
        'd': palette.grassDark,
        'l': palette.grassLight,
      },
      tiles: {
        'grass0': PixelTile.single(
          PixelArt.rows(_textured(size, phase: 0)),
        ),
        'grass1': PixelTile.single(
          PixelArt.rows(_textured(size, phase: 1)),
        ),
      },
    );
  }

  static List<String> _textured(int size, {required int phase}) {
    return [
      for (var y = 0; y < size; y++)
        [
          for (var x = 0; x < size; x++)
            _pixel(
              x: x,
              y: y,
              phase: phase,
              tile: size,
            ),
        ].join(),
    ];
  }

  /// Sparse mottling over a two-tone base, so a 16 m tile does not read as a
  /// flat colour when the camera is close.
  static String _pixel({
    required int x,
    required int y,
    required int phase,
    required int tile,
  }) {
    final n = x * 7 + y * 13 + phase * 11 + (tile / 32).round() * 3;
    if (n % 83 == 0) return 'd';
    if (n % 71 == 0) return 'l';
    return ((x + y + phase) % 2 == 0) ? 'g' : 'h';
  }
}
