import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The shader bundle is authored as GLSL ES 3.20 and CI compiles it for the
/// host — but on a **GLES** device Impeller recompiles the SPIR-V down to GLSL
/// ES 1.00 at runtime. A construct that only GLSL ES 3.00 accepts makes the
/// fragment shader fail to compile *there*, the pipeline never links, and the
/// first `RenderPass.draw` throws `Failed to append draw` — while every job
/// here stays green. (A `const int[16]` Bayer table did exactly that.)
///
/// GLSL ES 1.00 has no array constructors, no `const` arrays with initialisers
/// and no bitwise operators, so the sources must stay clear of them.
void main() {
  final shaders = Directory('shaders')
      .listSync()
      .whereType<File>()
      .where(
          (file) => file.path.endsWith('.vert') || file.path.endsWith('.frag'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  test('shader sources are found', () {
    expect(shaders, isNotEmpty);
  });

  test('shaders avoid constructs GLSL ES 1.00 rejects', () {
    final arrayConstructor = RegExp(
      r'\b(?:bool|int|uint|float|double|vec[234]|ivec[234]|uvec[234]|bvec[234]|mat[234](?:x[234])?)\s*\[',
    );
    for (final file in shaders) {
      final source = file
          .readAsStringSync()
          .replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '')
          .replaceAll(RegExp(r'//.*'), '');
      expect(
        arrayConstructor.hasMatch(source),
        isFalse,
        reason: '${file.path}: array constructor — GLSL ES 1.00 has none; use '
            'arithmetic or a function instead of a table',
      );
      // `&&` and `||` are fine; a lone `&`, `|`, `^` or a shift is bitwise,
      // which needs GLSL ES 3.00.
      final booleansRemoved = source.replaceAll('&&', '').replaceAll('||', '');
      expect(
        booleansRemoved.contains('&') ||
            booleansRemoved.contains('|') ||
            booleansRemoved.contains('^') ||
            booleansRemoved.contains('<<') ||
            booleansRemoved.contains('>>'),
        isFalse,
        reason: '${file.path}: bitwise operator — GLSL ES 1.00 has none',
      );
    }
  });
}
