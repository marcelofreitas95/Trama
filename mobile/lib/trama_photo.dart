import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as image;

final class ChatPhoto {
  static const maxSide = 160;
  static const maxBytes = 2 * 1024;

  static Future<Uint8List> compress(Uint8List content) async {
    final decoded = await _decode(content, resize: true);
    try {
      final pixels = await decoded.toByteData();
      if (pixels == null) {
        throw const FormatException('Não foi possível preparar a foto.');
      }
      return await compute(_encode, (
        width: decoded.width,
        height: decoded.height,
        pixels: pixels,
      ));
    } finally {
      decoded.dispose();
    }
  }

  static Uint8List _encode(({int width, int height, ByteData pixels}) input) {
    final source = image.Image.fromBytes(
      width: input.width,
      height: input.height,
      bytes: input.pixels.buffer,
      bytesOffset: input.pixels.offsetInBytes,
      numChannels: 4,
    );
    final side = math.max(source.width, source.height);
    for (final limit in [maxSide, 112, 80, 56, 40]) {
      final candidate = side > limit
          ? image.copyResize(
              source,
              width: math.max(1, (source.width * limit / side).round()),
              height: math.max(1, (source.height * limit / side).round()),
              interpolation: image.Interpolation.average,
            )
          : source;
      for (final quality in [75, 55, 35]) {
        final jpeg = image.encodeJpg(
          candidate,
          quality: quality,
          chroma: image.JpegChroma.yuv420,
        );
        if (jpeg.length <= maxBytes) return jpeg;
      }
    }
    throw const FormatException('A foto não coube no limite de 2 KiB.');
  }

  static Future<bool> valid(Uint8List content) async {
    if (content.length < 4 ||
        content.length > maxBytes ||
        content[0] != 0xff ||
        content[1] != 0xd8 ||
        content[content.length - 2] != 0xff ||
        content.last != 0xd9) {
      return false;
    }
    try {
      final decoded = await _decode(content, resize: false);
      decoded.dispose();
      return true;
    } on Exception {
      return false;
    }
  }

  static Future<ui.Image> _decode(
    Uint8List content, {
    required bool resize,
  }) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(content);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final side = math.max(descriptor.width, descriptor.height);
        if (side > maxSide && !resize) {
          throw const FormatException('Dimensões da foto acima do limite.');
        }
        final scale = side > maxSide ? maxSide / side : 1.0;
        final codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (descriptor.width * scale).round()),
          targetHeight: math.max(1, (descriptor.height * scale).round()),
        );
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }
}
