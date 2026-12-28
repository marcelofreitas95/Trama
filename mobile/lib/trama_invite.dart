import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'trama_crypto.dart';

const _prefix = 'trama:entrar:2:';
const _validFor = Duration(minutes: 15);
const _ioTimeout = Duration(seconds: 4);
const _tokenBytes = 32;
const _maxLine = 2048;

bool _privateIpv4(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  final octets = address.rawAddress;
  return octets[0] == 10 ||
      (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
      (octets[0] == 192 && octets[1] == 168);
}

Future<String> _readLine(Socket socket) async {
  final line = BytesBuilder(copy: false);
  await for (final chunk in socket.timeout(_ioTimeout)) {
    final end = chunk.indexOf(10);
    line.add(end == -1 ? chunk : chunk.sublist(0, end));
    if (line.length > _maxLine) break;
    if (end != -1) return utf8.decode(line.takeBytes());
  }
  throw const FormatException('Resposta de convite incompleta ou inválida.');
}

Future<void> _writeLine(Socket socket, String value) async {
  socket.writeln(value);
  await socket.flush().timeout(_ioTimeout);
}

final class InviteOffer {
  InviteOffer._(
    this.expires,
    this._addresses,
    this._port,
    this.networkId,
    this._adminSigning,
    this._adminBox,
    this._token,
  );

  final int expires;
  final List<InternetAddress> _addresses;
  final int _port;
  final Uint8List networkId;
  final Uint8List _adminSigning;
  final Uint8List _adminBox;
  final Uint8List _token;

  String get code =>
      _prefix +
      encode64(
        utf8.encode(
          jsonEncode([
            expires,
            _addresses.map((address) => address.address).toList(),
            _port,
            encode64(networkId),
            encode64(_adminSigning),
            encode64(_adminBox),
            encode64(_token),
          ]),
        ),
      );

  static InviteOffer read(String code, DateTime now) {
    if (!code.startsWith(_prefix) || code.length > 700) {
      throw const FormatException('Leia o QR de convite da rede Trama.');
    }
    final fields = jsonDecode(
      utf8.decode(decode64(code.substring(_prefix.length))),
    );
    if (fields case [
      final int expiry,
      final List endpoints,
      final int port,
      final String net,
      final String signing,
      final String box,
      final String secret,
    ]) {
      final current = timestamp(now);
      final addresses = [
        for (final endpoint in endpoints)
          if (endpoint is String) InternetAddress.tryParse(endpoint),
      ];
      final id = decode64(net);
      final adminSigning = decode64(signing);
      final adminBox = decode64(box);
      final token = decode64(secret);
      if (expiry <= current || expiry > current + _validFor.inSeconds + 120) {
        throw const FormatException('Convite expirado. Gere outro QR.');
      }
      if (port >= 1024 &&
          port <= 65535 &&
          addresses.isNotEmpty &&
          addresses.length <= 4 &&
          addresses.length == endpoints.length &&
          addresses.every(
            (address) => address != null && _privateIpv4(address),
          ) &&
          id.length == 8 &&
          adminSigning.length == 32 &&
          adminBox.length == 32 &&
          token.length == _tokenBytes) {
        return InviteOffer._(
          expiry,
          addresses.cast<InternetAddress>(),
          port,
          id,
          adminSigning,
          adminBox,
          token,
        );
      }
    }
    throw const FormatException('QR de convite inválido.');
  }

  Future<Network> join(
    TramaCrypto crypto,
    Member member,
    Identity identity,
  ) async {
    final challenge = crypto.random(16);
    final request = crypto.makeRequest(
      member,
      identity,
      challenge,
      DateTime.now(),
    );
    final sealed = encode64(
      crypto.sodium.crypto.box.seal(
        message: bytes([..._token, ...utf8.encode(request)]),
        publicKey: _adminBox,
      ),
    );
    for (final address in _addresses) {
      final deadline = DateTime.now().add(const Duration(seconds: 12));
      do {
        final reply = await _exchange(address, sealed);
        if (reply == null) break;
        if (reply == 'used') {
          throw const FormatException('Convite já usado. Gere outro QR.');
        }
        if (reply == 'rejected') {
          throw const FormatException('O convite foi recusado. Gere outro QR.');
        }
        if (reply != 'busy') {
          final network = crypto.openInvite(
            reply,
            member,
            identity,
            challenge,
            null,
            DateTime.now(),
            trustedAdmin: _adminSigning,
          );
          if (same(network.id, networkId)) return network;
          throw const FormatException('Credencial de outra rede.');
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      } while (DateTime.now().isBefore(deadline));
    }
    throw const FormatException(
      'Convite indisponível. Conecte os dois celulares ao mesmo Wi-Fi e deixe o QR aberto.',
    );
  }

  Future<String?> _exchange(InternetAddress address, String request) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        address,
        _port,
        timeout: const Duration(seconds: 2),
      );
      await _writeLine(socket, request);
      return await _readLine(socket).timeout(_ioTimeout);
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    } finally {
      socket?.destroy();
    }
  }
}

final class InviteSession {
  InviteSession._(
    this.offer,
    this._server,
    this._crypto,
    this._identity,
    this._issue,
  );

  final InviteOffer offer;
  final ServerSocket _server;
  final TramaCrypto _crypto;
  final Identity _identity;
  final Future<String?> Function(JoinRequest) _issue;
  final _clients = <Socket>{};
  late final Timer _expiration;
  Member? _accepted;
  bool _issuing = false;
  bool _closed = false;

  static Future<InviteSession> open(
    TramaCrypto crypto,
    Identity identity,
    Network network,
    Future<String?> Function(JoinRequest) issue,
  ) async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    final addresses = {
      for (final interface in interfaces)
        ...interface.addresses.where(_privateIpv4),
    }.take(4).toList();
    if (addresses.isEmpty) {
      throw const FormatException(
        'Conecte este celular ao Wi-Fi para abrir o convite.',
      );
    }
    final server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    final invite = InviteSession._(
      InviteOffer._(
        timestamp(DateTime.now().add(_validFor)),
        addresses,
        server.port,
        network.id,
        network.roster.admin.signing,
        network.roster.admin.box,
        crypto.random(_tokenBytes),
      ),
      server,
      crypto,
      identity,
      issue,
    );
    invite._expiration = Timer(_validFor, () => unawaited(invite.close()));
    server.listen(invite._serve);
    return invite;
  }

  Future<void> _serve(Socket socket) async {
    if (_closed || _clients.length >= 4) {
      socket.destroy();
      return;
    }
    _clients.add(socket);
    try {
      final sealed = decode64(await _readLine(socket).timeout(_ioTimeout));
      if (_closed || timestamp(DateTime.now()) >= offer.expires) return;
      final raw = _crypto.sodium.crypto.box.sealOpen(
        cipherText: sealed,
        publicKey: _identity.box.publicKey,
        secretKey: _identity.box.secretKey,
      );
      if (raw.length <= _tokenBytes ||
          !same(Uint8List.sublistView(raw, 0, _tokenBytes), offer._token)) {
        return;
      }
      final request = _crypto.readRequest(
        utf8.decode(Uint8List.sublistView(raw, _tokenBytes)),
        DateTime.now(),
      );
      final accepted = _accepted;
      if (accepted != null && !accepted.matches(request.member)) {
        await _writeLine(socket, 'used');
        return;
      }
      if (_issuing) {
        await _writeLine(socket, 'busy');
        return;
      }
      _issuing = true;
      try {
        final response = await _issue(request);
        if (response != null) _accepted = request.member;
        await _writeLine(socket, response ?? 'busy');
      } finally {
        _issuing = false;
      }
    } on FormatException {
      await _writeLine(socket, 'rejected').catchError((Object _) {});
    } catch (_) {
      // A dropped or unauthenticated exchange has no response.
    } finally {
      _clients.remove(socket);
      socket.destroy();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _expiration.cancel();
    for (final client in _clients) {
      client.destroy();
    }
    await _server.close();
  }
}
