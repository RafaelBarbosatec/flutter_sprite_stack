import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// Snap, clamp and occupancy rules of the Place demo's grid.
///
/// The gesture layer only turns pointer positions into a world ground point
/// and hands it to these methods; keeping the rules here lets
/// `place_board_test.dart` exercise them headlessly, like `DriveCar`.
///
/// The board is a [columns] x [rows] grid of square cells, [pitch] world
/// units on a side, centred on [center]. `x` grows to the right and `y`
/// towards the camera, the same axes a `SpriteStackScene` uses.
class PlaceBoard {
  const PlaceBoard({
    required this.pitch,
    required this.columns,
    required this.rows,
    this.center = SpriteStackPoint.zero,
  });

  /// Side of one cell, in world units.
  final double pitch;

  final int columns;
  final int rows;

  /// World position of the board's middle.
  final SpriteStackPoint center;

  /// Total width of the board along `x`, in world units.
  double get width => pitch * columns;

  /// Total depth of the board along `y`, in world units.
  double get depth => pitch * rows;

  /// World position of the centre of cell ([col], [row]).
  SpriteStackPoint cellCentre(int col, int row) => SpriteStackPoint(
        center.x + (col - (columns - 1) / 2) * pitch,
        center.y + (row - (rows - 1) / 2) * pitch,
        0,
      );

  /// Index of the cell under [world] (`row * columns + col`), or `null` when
  /// that cell falls outside the board.
  int? indexAt(SpriteStackPoint world) {
    final col = ((world.x - center.x) / pitch + (columns - 1) / 2).round();
    final row = ((world.y - center.y) / pitch + (rows - 1) / 2).round();
    if (col < 0 || col >= columns || row < 0 || row >= rows) return null;
    return row * columns + col;
  }

  /// Column and row of a cell index, the inverse of [indexAt].
  (int, int) cellOf(int index) => (index % columns, index ~/ columns);

  /// World rectangle covering every cell.
  Rect get bounds => Rect.fromCenter(
        center: Offset(center.x, center.y),
        width: width,
        height: depth,
      );

  /// World rectangle of cell ([col], [row]), shrunk by [inset] on every side.
  Rect cellRect(int col, int row, {double inset = 0}) {
    final centre = cellCentre(col, row);
    return Rect.fromCenter(
      center: Offset(centre.x, centre.y),
      width: pitch - inset * 2,
      height: pitch - inset * 2,
    );
  }

  /// Snaps [world] to its nearest cell centre, clamped to the board: dragging
  /// past an edge parks the prop in the outermost cell instead of losing it.
  SpriteStackPoint snap(SpriteStackPoint world) {
    final col = math.max(
      0,
      math.min(
        columns - 1,
        ((world.x - center.x) / pitch + (columns - 1) / 2).round(),
      ),
    );
    final row = math.max(
      0,
      math.min(
        rows - 1,
        ((world.y - center.y) / pitch + (rows - 1) / 2).round(),
      ),
    );
    return cellCentre(col, row);
  }

  /// Whether [target]'s cell is free of every position in [occupied].
  ///
  /// Occupancy is per cell, not per pixel: a drop is accepted when no other
  /// prop rounds to the same cell, whatever the art's footprint. That is the
  /// rule a tiled floor of tables wants, and it matches the single cell the
  /// overlay highlights. A [target] outside the board is never free.
  bool isFree(SpriteStackPoint target, Iterable<SpriteStackPoint> occupied) {
    final index = indexAt(target);
    if (index == null) return false;
    for (final other in occupied) {
      if (indexAt(other) == index) return false;
    }
    return true;
  }
}
