import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:trama/trama_photo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ajusta uma foto detalhada ao orçamento de bytes e dimensões', () async {
    final random = Random(3);
    final source = image.Image(width: 320, height: 240);
    for (final pixel in source) {
      pixel.setRgb(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
      );
    }

    final jpeg = await ChatPhoto.compress(image.encodePng(source));
    final decoded = image.decodeJpg(jpeg)!;

    expect(jpeg.length, lessThanOrEqualTo(ChatPhoto.maxBytes));
    expect(decoded.width, lessThanOrEqualTo(ChatPhoto.maxSide));
    expect(decoded.width / decoded.height, closeTo(4 / 3, .03));
    expect(await ChatPhoto.valid(jpeg), isTrue);
  });

  test('rejeita fotos inválidas e acima dos limites de envio', () async {
    final wide = image.Image(width: ChatPhoto.maxSide + 1, height: 45);
    final jpeg = image.encodeJpg(wide);

    expect(jpeg.length, lessThan(ChatPhoto.maxBytes));
    expect(await ChatPhoto.valid(jpeg), isFalse);
    expect(await ChatPhoto.valid(image.encodePng(wide)), isFalse);
    expect(await ChatPhoto.valid(Uint8List(ChatPhoto.maxBytes + 1)), isFalse);
    expect(
      await ChatPhoto.valid(Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9])),
      isFalse,
    );
  });
}
