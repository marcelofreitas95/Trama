import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

Future<void> main(List<String> arguments) async {
  await build(arguments, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final os = input.config.code.targetOS;
    if (os != OS.android && os != OS.iOS && os != OS.linux && os != OS.macOS) {
      return;
    }
    const directory = 'native/codec2/src';
    const files = [
      'codec2',
      'lpc',
      'nlp',
      'postfilter',
      'sine',
      'codec2_fft',
      'kiss_fft',
      'kiss_fftr',
      'linreg',
      'interp',
      'lsp',
      'mbest',
      'newamp1',
      'phase',
      'quantise',
      'pack',
      'codebook',
      'codebookd',
      'codebookjmv',
      'codebookge',
      'codebooknewamp1',
      'codebooknewamp1_energy',
    ];
    await CBuilder.library(
      name: 'trama_codec2',
      assetName: 'trama_voice.dart',
      sources: [for (final file in files) '$directory/$file.c'],
      includes: [directory],
      libraries: ['m'],
      std: 'gnu11',
    ).run(input: input, output: output);
  });
}
