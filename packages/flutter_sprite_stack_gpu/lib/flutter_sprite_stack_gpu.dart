/// A cross-platform GPU renderer for `flutter_sprite_stack`.
///
/// The geometry half ([SliceQuadBatch]) turns stacks into a flat vertex stream
/// of screen-space quads; [GpuSceneBatch] projects a core `SpriteStackScene`
/// into the same stream; [GpuBackdropBatch] emits the scene's sky and ground
/// into a [SolidQuadBatch] (and its perspective floor into a
/// [GroundQuadBatch]); [SpriteStackFootprintAtlas] packs the masks the ground
/// shadows are cut from; the GPU half ([SpriteStackGpuRenderer]) uploads the
/// atlases and draws it all with depth.
library;

export 'src/footprint_atlas.dart';
export 'src/gpu_backdrop_batch.dart';
export 'src/gpu_frame.dart';
export 'src/gpu_scene_batch.dart';
export 'src/ground_quad_batch.dart';
export 'src/slice_quad_builder.dart'
    hide
        streamPatches,
        streamRevision,
        instanceBatch,
        instanceBounds,
        sliceInstanceFloats;
export 'src/solid_quad_batch.dart';
export 'src/sprite_stack_gpu_renderer.dart';
