import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'trama_crypto.dart';

/// BLE-bound address, certificate fingerprint and per-radio access token.
/// Only store this record in secure storage.
class LocalPairing {
  LocalPairing(this.data) {
    if (data.length != 68) {
      throw const FormatException('Vínculo Wi-Fi inválido.');
    }
  }
  final Uint8List data;
  InternetAddress get host =>
      InternetAddress.fromRawAddress(data.sublist(0, 4));
  String get hostname => 'trama-${hex(data.sublist(4, 10))}.local';

  // A hostname is only a way to locate the radio after a DHCP change.
  // Never replace the certificate or token using a discovery response.
  LocalPairing at(InternetAddress address) {
    if (address.type != InternetAddressType.IPv4) {
      throw const FormatException('O rádio requer um endereço IPv4.');
    }
    return LocalPairing(
      Uint8List.fromList([...address.rawAddress, ...data.skip(4)]),
    );
  }

  Future<LocalPairing?> rediscover() async {
    final results = await InternetAddress.lookup(
      hostname,
      type: InternetAddressType.IPv4,
    ).timeout(const Duration(seconds: 2));
    for (final address in results) {
      if (!address.isLoopback &&
          !address.isMulticast &&
          address != InternetAddress.anyIPv4 &&
          address != host) {
        return at(address);
      }
    }
    return null;
  }

  bool accepts(X509Certificate cert) =>
      same(sha256.convert(cert.der).bytes, data.sublist(4, 36));
  Uint8List get _proof => data.sublist(36);
}

final class LocalRadio {
  LocalRadio._(this._socket);
  static const _wait = Duration(seconds: 4);
  final SecureSocket _socket;
  final List<int> _buffer = [];
  Completer<Uint8List>? _pending;
  bool _closed = false;
  void Function()? changed;
  void Function()? disconnected;

  static Future<LocalRadio> connect(
    LocalPairing pairing, {
    int port = 49731,
  }) async {
    final elapsed = Stopwatch()..start();
    final tcp = await Socket.connect(
      pairing.host,
      port,
      timeout: const Duration(milliseconds: 1500),
    );
    SecureSocket? socket;
    try {
      tcp.setOption(SocketOption.tcpNoDelay, true);
      final handshake = SecureSocket.secure(
        tcp,
        context: SecurityContext(withTrustedRoots: false),
        onBadCertificate: pairing.accepts,
      );
      socket = await handshake.timeout(
        _wait - elapsed.elapsed,
        onTimeout: () {
          unawaited(
            handshake.then<void>(
              (lateSocket) => lateSocket.destroy(),
              onError: (Object _) {},
            ),
          );
          throw TimeoutException('O rádio não completou a conexão TLS.');
        },
      );
      final cert = socket.peerCertificate;
      if (cert == null || !pairing.accepts(cert)) {
        throw const HandshakeException('Rádio desconhecido.');
      }
      final local = LocalRadio._(socket);
      // A TCP reset can surface on both the read stream and the write sink.
      // Either one must release the pending command and trigger one reconnect.
      unawaited(
        socket.done.then<void>(
          (_) => local.close(),
          onError: (Object _) => local.close(),
        ),
      );
      socket.listen(
        local._receive,
        onError: (Object _) => local.close(),
        onDone: local.close,
        cancelOnError: true,
      );
      final reply = await local._exchange(
        pairing._proof,
        timeout: _wait - elapsed.elapsed,
      );
      if (reply.length != 1 || reply.first != 1 || local._closed) {
        throw const HandshakeException('Vínculo inválido.');
      }
      return local;
    } catch (_) {
      if (socket == null) {
        tcp.destroy();
      } else {
        socket.destroy();
      }
      rethrow;
    }
  }

  void _receive(List<int> chunk) {
    _buffer.addAll(chunk);
    while (_buffer.length >= 2) {
      final n = _buffer[0] + (_buffer[1] << 8);
      if (n > 1024) return close();
      if (_buffer.length < n + 2) return;
      if (n == 0) {
        _buffer.removeRange(0, 2);
        changed?.call();
      } else {
        final pending = _pending;
        if (pending == null || pending.isCompleted) return close();
        pending.complete(Uint8List.fromList(_buffer.sublist(2, n + 2)));
        _buffer.removeRange(0, n + 2);
      }
    }
  }

  Future<Uint8List> command(List<int> value) {
    if (value.length < 2 || value.length > 1024) {
      throw const FormatException('Comando inválido.');
    }
    return _exchange([...u16(value.length), ...value]);
  }

  Future<Uint8List> _exchange(
    List<int> bytes, {
    Duration timeout = _wait,
  }) async {
    if (_closed || _pending != null) {
      throw const SocketException('Canal Wi-Fi indisponível.');
    }
    final pending = _pending = Completer<Uint8List>();
    try {
      _socket.add(bytes);
      return await pending.future.timeout(timeout);
    } catch (_) {
      _pending = null;
      close();
      rethrow;
    } finally {
      _pending = null;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _socket.destroy();
    final pending = _pending;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(const SocketException('Wi-Fi desconectado.'));
    }
    disconnected?.call();
  }
}
