// Scene's public GPU library does not yet export command buffers, render
// passes or device buffers. Keep the version-pinned internal API behind this
// single adapter so backend upgrades don't leak into the renderer.
// ignore_for_file: implementation_imports
import 'package:flutter_scene/scene.dart' show FlutterScene;
import 'package:scene_core/src/gpu/gpu.dart' as core;

export 'package:flutter_scene/gpu.dart'
    show TextureAsImage, resolveShaderBundleKey;
export 'package:scene_core/src/gpu/gpu.dart';

/// Install the Flutter host (Impeller on native, Flutter image/asset interop
/// on web) before using Scene Core. WebGPU also needs asynchronous device
/// initialization; WebGL2 and Impeller need no asynchronous device setup.
Future<void> initializeGpu() async {
  FlutterScene.ensureInitialized();
  await core.initializeGpuBackend();
}
