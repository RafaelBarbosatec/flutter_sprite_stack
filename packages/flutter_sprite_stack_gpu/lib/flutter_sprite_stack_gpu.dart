/// A Flutter GPU renderer for `flutter_sprite_stack`.
///
/// The geometry half ([SliceQuadBatch]) turns stacks into a flat vertex stream
/// of screen-space quads; the GPU half ([SpriteStackGpuRenderer]) uploads an
/// atlas and draws that stream with depth.
library;

export 'src/slice_quad_builder.dart';
export 'src/sprite_stack_gpu_renderer.dart';
