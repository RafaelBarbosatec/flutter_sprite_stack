import 'package:flutter_gpu_shaders/build.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    await buildShaderBundleJson(
      buildInput: input,
      buildOutput: output,
      manifestFileName: 'shaders/sprite_stack.shaderbundle.json',
      assetMode: ShaderBundleAssetMode.dataAssetsRequired,
    );
  });
}
