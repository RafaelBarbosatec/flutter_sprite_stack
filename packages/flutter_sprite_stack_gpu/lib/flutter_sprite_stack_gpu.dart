/// A Flutter GPU renderer for `flutter_sprite_stack`.
///
/// The geometry half ([SliceQuadBatch]) turns stacks into a flat vertex stream
/// of screen-space quads; [GpuSceneBatch] projects a core `SpriteStackScene`
/// into the same stream; [GpuBackdropBatch] emits the scene's sky and ground
/// into a [SolidQuadBatch]; the GPU half ([SpriteStackGpuRenderer]) uploads an
/// atlas and draws it all with depth.
library;

export 'src/gpu_backdrop_batch.dart';
export 'src/gpu_scene_batch.dart';
export 'src/slice_quad_builder.dart';
export 'src/solid_quad_batch.dart';
export 'src/sprite_stack_gpu_renderer.dart';
