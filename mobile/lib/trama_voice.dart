import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

@ffi.Native<ffi.Pointer<ffi.Void> Function(ffi.Int)>(symbol: 'codec2_create')
external ffi.Pointer<ffi.Void> _create(int mode);

@ffi.Native<ffi.Void Function(ffi.Pointer<ffi.Void>)>(symbol: 'codec2_destroy')
external void _destroy(ffi.Pointer<ffi.Void> codec);

@ffi.Native<
  ffi.Void Function(
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<ffi.Uint8>,
    ffi.Pointer<ffi.Int16>,
  )
>(symbol: 'codec2_encode')
external void _encode(
  ffi.Pointer<ffi.Void> codec,
  ffi.Pointer<ffi.Uint8> out,
  ffi.Pointer<ffi.Int16> inPcm,
);

@ffi.Native<
  ffi.Void Function(
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<ffi.Int16>,
    ffi.Pointer<ffi.Uint8>,
  )
>(symbol: 'codec2_decode')
external void _decode(
  ffi.Pointer<ffi.Void> codec,
  ffi.Pointer<ffi.Int16> out,
  ffi.Pointer<ffi.Uint8> packed,
);

final class Voice {
  static const duration = Duration(seconds: 10);
  static const _rate = 8000;
  static const _samples = 320;
  static const _packed = 7;
  static const _mode1300 = 4;
  static const _maxFrames = _rate * 10 ~/ _samples;
  static const _tag = 1;
  static const _playbackName = 'trama-playback.wav';

  final _recorder = AudioRecorder();
  final _player = AudioPlayer();
  final _pcm = BytesBuilder(copy: true);
  StreamSubscription<Uint8List>? _reading;
  File? _playback;

  Future<void> start() async {
    await stopPlayback();
    if (!await _recorder.hasPermission()) {
      throw const FormatException('Permita o uso do microfone para gravar.');
    }
    _pcm.clear();
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _rate,
        numChannels: 1,
        autoGain: false,
        echoCancel: false,
        noiseSuppress: false,
      ),
    );
    _reading = stream.listen((chunk) {
      final remaining = _rate * 2 * duration.inSeconds - _pcm.length;
      if (remaining > 0) {
        _pcm.add(
          chunk.length > remaining ? chunk.sublist(0, remaining) : chunk,
        );
      }
    });
  }

  Future<Uint8List> finish() async {
    await _recorder.stop();
    await _reading?.cancel();
    _reading = null;
    return encode(_pcm.takeBytes());
  }

  static bool valid(Uint8List data) =>
      data.length > 1 &&
      data[0] == _tag &&
      (data.length - 1) % _packed == 0 &&
      (data.length - 1) ~/ _packed <= _maxFrames;

  static Uint8List encode(Uint8List source) {
    if (source.length < _samples * 2) {
      throw const FormatException('Grave pelo menos um instante de áudio.');
    }
    final frames = (source.length ~/ (_samples * 2)).clamp(0, _maxFrames);
    final output = Uint8List(1 + frames * _packed)..[0] = _tag;
    final input = ByteData.sublistView(source);
    try {
      _withCodec((codec, pcm, packed) {
        for (var frame = 0; frame < frames; frame++) {
          for (var sample = 0; sample < _samples; sample++) {
            pcm[sample] = input.getInt16(
              2 * (frame * _samples + sample),
              Endian.little,
            );
          }
          _encode(codec, packed, pcm);
          output.setRange(
            1 + frame * _packed,
            1 + (frame + 1) * _packed,
            packed.asTypedList(_packed),
          );
        }
      });
      return output;
    } finally {
      source.fillRange(0, source.length, 0);
    }
  }

  static Uint8List wave(Uint8List audio) {
    if (!valid(audio)) {
      throw const FormatException('Formato de áudio incompatível.');
    }
    final frames = (audio.length - 1) ~/ _packed;
    final length = frames * _samples * 2;
    final wav = Uint8List(44 + length);
    final data = ByteData.sublistView(wav);
    wav.setRange(0, 4, 'RIFF'.codeUnits);
    data.setUint32(4, 36 + length, Endian.little);
    wav.setRange(8, 16, 'WAVEfmt '.codeUnits);
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little);
    data.setUint16(22, 1, Endian.little);
    data.setUint32(24, _rate, Endian.little);
    data.setUint32(28, _rate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    wav.setRange(36, 40, 'data'.codeUnits);
    data.setUint32(40, length, Endian.little);
    _withCodec((codec, pcm, packed) {
      for (var frame = 0; frame < frames; frame++) {
        packed
            .asTypedList(_packed)
            .setRange(0, _packed, audio, 1 + frame * _packed);
        _decode(codec, pcm, packed);
        for (var sample = 0; sample < _samples; sample++) {
          data.setInt16(
            44 + 2 * (frame * _samples + sample),
            pcm[sample],
            Endian.little,
          );
        }
      }
    });
    return wav;
  }

  static void _withCodec(
    void Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Int16>,
      ffi.Pointer<ffi.Uint8>,
    )
    operation,
  ) {
    final codec = _create(_mode1300);
    if (codec == ffi.nullptr) throw StateError('Codec2 indisponível.');
    final pcm = calloc<ffi.Int16>(_samples);
    final packed = calloc<ffi.Uint8>(_packed);
    try {
      operation(codec, pcm, packed);
    } finally {
      pcm.asTypedList(_samples).fillRange(0, _samples, 0);
      packed.asTypedList(_packed).fillRange(0, _packed, 0);
      calloc.free(pcm);
      calloc.free(packed);
      _destroy(codec);
    }
  }

  static Future<void> cleanCache() async {
    final file = File('${(await getTemporaryDirectory()).path}/$_playbackName');
    if (await file.exists()) await file.delete();
  }

  Future<void> play(Uint8List body) async {
    await stopPlayback();
    final file = File('${(await getTemporaryDirectory()).path}/$_playbackName');
    _playback = file;
    try {
      final decoded = wave(body);
      try {
        await file.writeAsBytes(decoded, flush: true);
      } finally {
        decoded.fillRange(0, decoded.length, 0);
      }
      await _player.setFilePath(file.path);
      await _player.play();
    } finally {
      if (_playback == file) await stopPlayback();
    }
  }

  Future<void> stopPlayback() async {
    await _player.stop();
    final file = _playback;
    _playback = null;
    if (file != null && await file.exists()) await file.delete();
  }

  Future<void> dispose() async {
    await _reading?.cancel();
    await _recorder.dispose();
    await stopPlayback();
    await _player.dispose();
  }
}
