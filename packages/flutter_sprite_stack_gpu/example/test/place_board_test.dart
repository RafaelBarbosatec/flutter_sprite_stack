import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu_example/place_board.dart';
import 'package:flutter_test/flutter_test.dart';

const PlaceBoard _board = PlaceBoard(
  pitch: 40,
  columns: 5,
  rows: 3,
  center: SpriteStackPoint(20, 20, 0),
);

void main() {
  test('cells are laid out around the centre of the board', () {
    expect(_board.cellCentre(0, 0), const SpriteStackPoint(-60, -20, 0));
    expect(_board.cellCentre(4, 2), const SpriteStackPoint(100, 60, 0));
    expect(_board.cellCentre(2, 1), _board.center);
    expect(_board.width, 200);
    expect(_board.depth, 120);
    expect(_board.bounds, const Rect.fromLTRB(-80, -40, 120, 80));
  });

  test('indexAt and cellOf round-trip every cell', () {
    for (var row = 0; row < _board.rows; row++) {
      for (var col = 0; col < _board.columns; col++) {
        final index = _board.indexAt(_board.cellCentre(col, row));
        expect(index, row * _board.columns + col);
        expect(_board.cellOf(index!), (col, row));
      }
    }
  });

  test('indexAt is null outside the board', () {
    expect(_board.indexAt(const SpriteStackPoint(-100, 0, 0)), isNull);
    expect(_board.indexAt(const SpriteStackPoint(0, 100, 0)), isNull);
  });

  test('snap rounds to the nearest cell and clamps at the edges', () {
    expect(
      _board.snap(const SpriteStackPoint(25, 15, 0)),
      _board.cellCentre(2, 1),
    );
    expect(
      _board.snap(const SpriteStackPoint(33, 28, 0)),
      _board.cellCentre(2, 1),
    );
    // Dragging past the edges parks the prop in the outermost cell.
    expect(
      _board.snap(const SpriteStackPoint(900, -900, 0)),
      _board.cellCentre(4, 0),
    );
    expect(
      _board.snap(const SpriteStackPoint(-900, 900, 0)),
      _board.cellCentre(0, 2),
    );
  });

  test('isFree rejects a taken cell or a target off the board', () {
    final occupied = <SpriteStackPoint>[
      _board.cellCentre(1, 1),
      _board.cellCentre(2, 0),
    ];
    expect(_board.isFree(_board.cellCentre(1, 1), occupied), isFalse);
    expect(_board.isFree(_board.cellCentre(0, 2), occupied), isTrue);
    // Anywhere inside the cell counts as that cell.
    expect(
      _board.isFree(const SpriteStackPoint(32, -12, 0), occupied),
      isFalse,
    );
    expect(
        _board.isFree(const SpriteStackPoint(-500, 0, 0), occupied), isFalse);
    expect(
      _board.isFree(_board.cellCentre(1, 1), const <SpriteStackPoint>[]),
      isTrue,
    );
  });

  test('cellRect is the cell shrunk by the inset', () {
    expect(
      _board.cellRect(2, 1, inset: 3),
      const Rect.fromLTRB(3, 3, 37, 37),
    );
  });
}
