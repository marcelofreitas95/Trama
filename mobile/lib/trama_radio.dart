import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/services.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

import 'trama_crypto.dart';
import 'local_radio.dart';

final class RadioInfo {
  RadioInfo(Uint8List data)
    : node = data.sublist(0, 8),
      model = data[8],
      flags = data[9],
      epoch = read32(data, 10),
      inbox = data[14],
      outbox = data[15];

  final Uint8List node;
  final int model;
  final int flags;
  final int epoch;
  final int inbox;
  final int outbox;
  bool get radioReady => flags & 2 != 0;
  bool get txEnabled => flags & 4 != 0;
  bool get storageReady => flags & 8 != 0;
  bool get canProvision => flags & 16 != 0;
  bool get supportsWifi => flags & 32 != 0;
  bool get canClearNetwork => flags & 64 != 0;
  bool get supportsEvents => flags & 128 != 0;
}

int blePayload(int mtu, {required bool upgraded}) =>
    upgraded ? (mtu - 3).clamp(20, 180) : 20;

enum LoRaPowerLevel {
  standard('Padrão'),
  low('Baixa'),
  high('Alta');

  const LoRaPowerLevel(this.label);
  final String label;
}

final class LoRaPowerInfo {
  const LoRaPowerInfo._(this.active, this.options);

  factory LoRaPowerInfo.fromBytes(Uint8List? data) {
    if (data == null ||
        data.length != 2 ||
        data[0] >= LoRaPowerLevel.values.length ||
        (data[1] & 0x01) == 0 ||
        (data[1] & ~0x07) != 0 ||
        (data[1] & (1 << data[0])) == 0) {
      throw const RadioException(
        'O rádio retornou uma potência LoRa inválida.',
      );
    }
    return LoRaPowerInfo._(
      LoRaPowerLevel.values[data[0]],
      List.unmodifiable(
        LoRaPowerLevel.values.where(
          (level) => (data[1] & (1 << level.index)) != 0,
        ),
      ),
    );
  }

  final LoRaPowerLevel active;
  final List<LoRaPowerLevel> options;
}

enum WifiLink { off, connecting, connected, disconnected }

enum WifiAttempt { none, pending, success, failed, storageError }

final class WifiInfo {
  const WifiInfo(this.link, this.attempt, this.saved);

  final WifiLink link;
  final WifiAttempt attempt;
  final bool saved;
}

final class WifiAccessPoint {
  const WifiAccessPoint(this.ssid, this.secured);

  final Uint8List ssid;
  final bool secured;
  String get name => utf8.decode(ssid, allowMalformed: true);
}

final class RadioException implements Exception {
  const RadioException(this.message);
  final String message;
  @override
  String toString() => message;
}

final class TramaRadio {
  static const _loRaPowerCommand = 16;
  static final service = Uuid.parse('e21b1000-7eb3-4d65-9e13-750f73db447a');
  static final _write = Uuid.parse('e21b1001-7eb3-4d65-9e13-750f73db447a');
  static final _read = Uuid.parse('e21b1002-7eb3-4d65-9e13-750f73db447a');
  static final _events = Uuid.parse('e21b1003-7eb3-4d65-9e13-750f73db447a');

  late final _ble = FlutterReactiveBle();
  LocalRadio? _local;
  bool get usingWifi => _local != null;
  String? _pairing;
  String? get activePairing => usingWifi ? _pairing : null;
  bool get connected => usingWifi || _device != null;
  StreamSubscription<ConnectionStateUpdate>? _connection;
  StreamSubscription<List<int>>? _subscription;
  int _payload = 20;
  bool listening = false;
  void Function()? changed;
  void Function()? wifiChanged;
  String? _device;
  int _sequence = 0;
  void Function()? disconnected;

  Future<void> _permission() async {
    if (!Platform.isAndroid) return;
    final granted = await const MethodChannel(
      'app.trama/android',
    ).invokeMethod<bool>('bluetoothPermission');
    if (granted != true) {
      throw const RadioException(
        'Permita o acesso ao Bluetooth nas configurações.',
      );
    }
  }

  Stream<DiscoveredDevice> scan() async* {
    await _permission();
    final status = await _ble.statusStream
        .firstWhere((status) => status != BleStatus.unknown)
        .timeout(const Duration(seconds: 5));
    if (status != BleStatus.ready) {
      throw const RadioException(
        'Ative o Bluetooth e confira a permissão do LoRaWhats.',
      );
    }
    yield* _ble.scanForDevices(
      withServices: [service],
      scanMode: ScanMode.lowLatency,
    );
  }

  Future<RadioInfo> connect(
    String id, {
    String? pairing,
    bool bonded = false,
  }) async {
    await close();
    if (pairing != null) {
      try {
        final saved = LocalPairing(decode64(pairing));
        try {
          await useWifi(saved);
        } catch (_) {
          await close();
          final discovered = await saved.rediscover();
          if (discovered == null) rethrow;
          await useWifi(discovered);
        }
        return await info();
      } catch (_) {
        await close();
      }
    }
    await _permission();
    final connectionTimeout = Duration(seconds: bonded ? 12 : 20);
    final connected = Completer<void>();
    _connection = _ble
        .connectToDevice(id: id, connectionTimeout: connectionTimeout)
        .listen(
          (update) {
            if (update.connectionState == DeviceConnectionState.connected) {
              _device = id;
              if (!connected.isCompleted) connected.complete();
            } else if (update.connectionState ==
                DeviceConnectionState.disconnected) {
              _device = null;
              if (!connected.isCompleted) {
                connected.completeError(
                  const RadioException(
                    'Rádio indisponível. Confira se ele está ligado e livre para parear.',
                  ),
                );
              } else {
                disconnected?.call();
              }
            }
          },
          onError: (Object error) {
            _device = null;
            if (!connected.isCompleted) {
              connected.completeError(error);
            } else {
              disconnected?.call();
            }
          },
        );
    try {
      await connected.future.timeout(
        connectionTimeout + const Duration(seconds: 3),
      );
      final current = await _bluetoothInfo(Duration(seconds: bonded ? 7 : 65));
      if (current.supportsEvents) await _listen(id);
      return current;
    } on TimeoutException {
      await close();
      throw const RadioException(
        'O rádio demorou a responder por Bluetooth. Confira se ele está ligado e próximo.',
      );
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<RadioInfo> _bluetoothInfo(Duration timeout) async {
    final elapsed = Stopwatch()..start();
    const retryDelay = Duration(milliseconds: 650);
    while (true) {
      try {
        return await info().timeout(timeout - elapsed.elapsed);
      } on TimeoutException {
        rethrow;
      } catch (_) {
        if (_device == null || elapsed.elapsed + retryDelay >= timeout) rethrow;
        await Future<void>.delayed(retryDelay);
      }
    }
  }

  Future<void> _listen(String id) async {
    try {
      final mtu = await _ble
          .requestMtu(deviceId: id, mtu: 185)
          .timeout(const Duration(seconds: 2));
      _payload = blePayload(mtu, upgraded: true);
    } catch (_) {
      _payload = 20;
    }
    if (_device != id) return;
    void fallback() {
      if (_device != id) return;
      listening = false;
      changed?.call();
    }

    try {
      listening = true;
      _subscription = _ble
          .subscribeToCharacteristic(
            QualifiedCharacteristic(
              serviceId: service,
              characteristicId: _events,
              deviceId: id,
            ),
          )
          .listen(
            (value) {
              if (_device != id || value.isEmpty) return;
              if (value.first & 2 != 0) {
                wifiChanged?.call();
              } else {
                changed?.call();
              }
            },
            onError: (Object _) => fallback(),
            onDone: fallback,
            cancelOnError: true,
          );
    } catch (_) {
      fallback();
    }
  }

  Future<LocalPairing?> readWifiPairing() async {
    if (usingWifi || _device == null) return null;
    final record = BytesBuilder();
    while (record.length < 68) {
      final chunk = await _command(14, [record.length]);
      if (chunk == null || chunk.isEmpty || chunk.length > 18) return null;
      record.add(chunk);
    }
    return LocalPairing(record.takeBytes());
  }

  Future<void> useWifi(LocalPairing pairing) async {
    final local = await LocalRadio.connect(pairing);
    _local = local;
    _pairing = encode64(pairing.data);
    local.changed = () => changed?.call();
    local.disconnected = () {
      if (_local != local) return;
      _local = null;
      _pairing = null;
      listening = false;
      disconnected?.call();
    };
    await _closeBle();
    if (_local != local) {
      throw const RadioException(
        'A conexão Wi-Fi com o rádio foi interrompida.',
      );
    }
    _payload = 1024;
    listening = true;
  }

  Future<void> close() async {
    final local = _local;
    _local = null;
    _pairing = null;
    local?.close();
    await _closeBle();
  }

  Future<void> _closeBle() async {
    _device = null;
    listening = false;
    _payload = 20;
    final subscription = _subscription;
    _subscription = null;
    final previous = _connection;
    _connection = null;
    try {
      await subscription?.cancel();
    } finally {
      await previous?.cancel();
    }
  }

  Future<Uint8List?> _command(int op, [List<int> args = const []]) async {
    final sequence = _sequence++ & 0xff;
    final value = [op, sequence, ...args];
    final local = _local;
    final response = local == null
        ? await _viaBluetooth(value)
        : await local.command(value);
    return _decode(sequence, response, loraPower: op == _loRaPowerCommand);
  }

  Future<List<int>> _viaBluetooth(List<int> value) async {
    final id = _device;
    if (id == null) {
      throw const RadioException('Conecte o rádio por Bluetooth.');
    }
    final connection = _connection;
    QualifiedCharacteristic characteristic(Uuid uuid) =>
        QualifiedCharacteristic(
          serviceId: service,
          characteristicId: uuid,
          deviceId: id,
        );
    await _ble.writeCharacteristicWithResponse(
      characteristic(_write),
      value: value,
    );
    if (_device != id || _connection != connection) {
      throw const RadioException('O Bluetooth foi desconectado.');
    }
    return _ble.readCharacteristic(characteristic(_read));
  }

  Uint8List? _decode(
    int sequence,
    List<int> response, {
    required bool loraPower,
  }) {
    if (response.length < 2 || response[0] != sequence) {
      throw const RadioException(
        'A resposta do rádio ficou fora de sequência.',
      );
    }
    return switch (response[1]) {
      0 => bytes(response.skip(2)),
      3 => null,
      1 when loraPower => throw const RadioException(
        'Atualize o firmware do rádio para ajustar a potência LoRa.',
      ),
      2 when loraPower => throw const RadioException(
        'Não foi possível aplicar ou consultar a potência LoRa. Confira o rádio.',
      ),
      4 when loraPower => throw const RadioException(
        'O rádio não conseguiu salvar o ajuste de potência LoRa.',
      ),
      5 when loraPower => throw const RadioException(
        'Este nível de potência não está disponível no rádio.',
      ),
      1 => throw const RadioException('Comando incompatível com o firmware.'),
      2 => throw const RadioException(
        'Configure a rede e confira o armazenamento do rádio.',
      ),
      4 => throw const RadioException(
        'Fila do rádio cheia ou armazenamento indisponível.',
      ),
      5 => throw const RadioException(
        'O rádio recusou a configuração. Confira a versão do firmware e a credencial da rede.',
      ),
      6 => throw const RadioException('Aguarde a operação de Wi-Fi do rádio.'),
      _ => throw const RadioException(
        'O rádio retornou um código desconhecido.',
      ),
    };
  }

  Future<RadioInfo> info() async {
    final result = await _command(7);
    if (result?.length != 16) {
      throw const RadioException(
        'O firmware retornou um diagnóstico inválido.',
      );
    }
    return RadioInfo(result!);
  }

  Future<void> configure(Network network) => _upload(2, network.credentials);

  Future<void> clearNetwork() async {
    await _command(12);
  }

  Future<void> restart() async {
    if ((await _command(15))?.isEmpty != true) {
      throw const RadioException('O rádio não confirmou a reinicialização.');
    }
  }

  Future<LoRaPowerInfo> loraPower([LoRaPowerLevel? level]) async {
    final result = LoRaPowerInfo.fromBytes(
      await _command(_loRaPowerCommand, [if (level != null) level.index]),
    );
    if (level != null && level != result.active) {
      throw const RadioException('O rádio não confirmou a potência LoRa.');
    }
    return result;
  }

  Future<WifiInfo> wifiInfo() async {
    final data = await _command(8);
    if (data == null ||
        data.length != 3 ||
        data[0] >= WifiLink.values.length ||
        data[1] >= WifiAttempt.values.length ||
        data[2] > 1) {
      throw const RadioException('O rádio retornou um estado Wi-Fi inválido.');
    }
    return WifiInfo(
      WifiLink.values[data[0]],
      WifiAttempt.values[data[1]],
      data[2] == 1,
    );
  }

  Future<List<WifiAccessPoint>> scanWifi() async {
    await _command(9);
    final wait = Stopwatch()..start();
    while (wait.elapsed < const Duration(seconds: 15)) {
      final status = await _command(10);
      if (status == null ||
          status.length != 2 ||
          status[0] > 3 ||
          status[1] > 20) {
        throw const RadioException(
          'O rádio retornou uma busca Wi-Fi inválida.',
        );
      }
      if (status[0] == 2) {
        return [for (var i = 0; i < status[1]; i++) await _wifiNetwork(i)];
      }
      if (status[0] != 1) break;
      await Future<void>.delayed(const Duration(milliseconds: 450));
    }
    throw const RadioException(
      'Busca Wi-Fi indisponível. Digite o nome da rede ou tente novamente.',
    );
  }

  Future<WifiAccessPoint> _wifiNetwork(int index) async {
    final ssid = BytesBuilder(copy: false);
    var length = 0;
    var secured = false;
    do {
      final offset = ssid.length;
      final block = await _command(11, [index, offset]);
      if (block == null ||
          block.length < 3 ||
          block[0] < 1 ||
          block[0] > 32 ||
          block[1] > 1) {
        throw const RadioException('O rádio retornou uma rede Wi-Fi inválida.');
      }
      if (offset == 0) {
        length = block[0];
        secured = block[1] == 1;
      }
      if (block[0] != length ||
          (block[1] == 1) != secured ||
          block.length - 2 != (length - offset).clamp(1, 16)) {
        throw const RadioException(
          'O rádio retornou um nome de rede incompleto.',
        );
      }
      ssid.add(Uint8List.sublistView(block, 2));
    } while (ssid.length < length);
    return WifiAccessPoint(ssid.takeBytes(), secured);
  }

  Future<WifiInfo> configureWifi(List<int> ssid, String password) async {
    if (ssid.isEmpty || ssid.length > 32 || ssid.contains(0)) {
      throw const RadioException('Informe um nome de rede de até 32 bytes.');
    }
    final secret = utf8.encode(password);
    Uint8List? payload;
    try {
      if (secret.isNotEmpty &&
          (secret.length < 8 ||
              secret.length > 64 ||
              secret.contains(0) ||
              (secret.length == 64 &&
                  !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(password)))) {
        throw const RadioException(
          'Use uma senha de 8 a 63 bytes ou uma chave de 64 dígitos hexadecimais.',
        );
      }
      payload = bytes([ssid.length, secret.length, ...ssid, ...secret]);
      await _upload(3, payload);
    } finally {
      secret.fillRange(0, secret.length, 0);
      if (payload != null) payload.fillRange(0, payload.length, 0);
    }
    final wait = Stopwatch()..start();
    while (wait.elapsed < const Duration(seconds: 34)) {
      final result = await wifiInfo();
      if (result.attempt != WifiAttempt.pending) return result;
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    throw const RadioException(
      'O rádio demorou a responder. Reconecte para consultar o estado do Wi-Fi.',
    );
  }

  Future<void> enqueue(Uint8List packet) => _upload(1, packet);

  Future<void> _upload(int type, Uint8List value) async {
    await _command(1, [type, ...u16(value.length)]);
    for (var offset = 0; offset < value.length;) {
      final end = (offset + _payload - 4).clamp(0, value.length);
      await _command(2, [
        ...u16(offset),
        ...Uint8List.sublistView(value, offset, end),
      ]);
      offset = end;
    }
    await _command(3);
  }

  Future<({Uint8List id, Uint8List data})?> next() async {
    final head = await _command(4);
    if (head == null) return null;
    if (head.length != 18) {
      throw const RadioException('Cabeçalho de recebimento inválido.');
    }
    final size = read16(head);
    final id = head.sublist(2);
    if (size < minEnvelope || size > maxEnvelope) {
      throw const RadioException('Tamanho de recebimento fora do limite.');
    }
    final data = Uint8List(size);
    for (var offset = 0; offset < size;) {
      final block = await _command(_payload > 20 ? 13 : 5, [
        ...u16(offset),
        ...id,
      ]);
      if (block == null || block.isEmpty || offset + block.length > size) {
        throw const RadioException('Bloco de recebimento inválido.');
      }
      data.setAll(offset, block);
      offset += block.length;
    }
    if (!same(id, data.sublist(26, 42))) {
      throw const RadioException('Identificador de recebimento inconsistente.');
    }
    return (id: id, data: data);
  }

  Future<void> acknowledge(Uint8List id) async => _command(6, id);
}
