import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium_libs/sodium_libs.dart';

const maxEnvelope = 16384;
const minEnvelope = 226;

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

bool same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var index = 0; index < a.length; index++) {
    difference |= a[index] ^ b[index];
  }
  return difference == 0;
}

Uint8List bytes(Iterable<int> value) => Uint8List.fromList(value.toList());
Uint8List u16(int value) =>
    (ByteData(2)..setUint16(0, value, Endian.little)).buffer.asUint8List();
Uint8List u32(int value) =>
    (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();
int read16(Uint8List value, [int offset = 0]) =>
    ByteData.sublistView(value).getUint16(offset, Endian.little);
int read32(Uint8List value, [int offset = 0]) =>
    ByteData.sublistView(value).getUint32(offset, Endian.little);

Uint8List decode64(String value) =>
    base64Url.decode(base64Url.normalize(value));
String encode64(List<int> value) => base64Url.encode(value).replaceAll('=', '');
int timestamp(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

String normalizeParticipantName(String value) {
  final name = value.trim();
  if (name.isEmpty || utf8.encode(name).length > 32) {
    throw const FormatException('Informe um nome de até 32 bytes.');
  }
  return name;
}

final class _Reader {
  _Reader(this.data);
  final Uint8List data;
  int offset = 0;
  Uint8List take(int length) {
    if (length < 0 || offset + length > data.length) {
      throw const FormatException('Dados incompletos.');
    }
    final value = Uint8List.sublistView(data, offset, offset + length);
    offset += length;
    return value;
  }

  int get byte => take(1).first;
  int get uint32 => read32(take(4));
  Uint8List get rest => take(data.length - offset);
}

final class Member {
  const Member(this.node, this.signing, this.box, this.name);
  final Uint8List node;
  final Uint8List signing;
  final Uint8List box;
  final String name;

  String get id => hex(node);
  bool matches(Member member) =>
      same(node, member.node) &&
      same(signing, member.signing) &&
      same(box, member.box);

  Uint8List encode() {
    final nameBytes = utf8.encode(normalizeParticipantName(name));
    if (node.length != 8 ||
        node.every((b) => b == 0) ||
        node.every((b) => b == 255) ||
        signing.length != 32 ||
        box.length != 32) {
      throw const FormatException('Identidade inválida.');
    }
    return Uint8List.fromList([
      ...node,
      ...signing,
      ...box,
      nameBytes.length,
      ...nameBytes,
    ]);
  }

  static Member _read(_Reader reader) {
    final member = Member(
      reader.take(8),
      reader.take(32),
      reader.take(32),
      utf8.decode(reader.take(reader.byte)),
    );
    member.encode();
    return member;
  }
}

final class Identity {
  const Identity(this.signing, this.box, this.localKey);
  final KeyPair signing;
  final KeyPair box;
  final SecureKey localKey;

  Member member(Uint8List node, String name) =>
      Member(node, signing.publicKey, box.publicKey, name);

  factory Identity.create(Sodium sodium) => Identity(
    sodium.crypto.sign.keyPair(),
    sodium.crypto.box.keyPair(),
    sodium.secureRandom(32),
  );
}

final class Network {
  const Network(this.id, this.epoch, this.linkKey, this.roster);
  final Uint8List id;
  final int epoch;
  final Uint8List linkKey;
  final Roster roster;

  Uint8List get credentials =>
      Uint8List.fromList([...id, ...u32(epoch), ...linkKey]);
}

final class Roster {
  const Roster(this.version, this.members, this.encoded);
  final int version;
  final List<Member> members;
  final Uint8List encoded;
  Member get admin => members.first;
}

final class JoinRequest {
  const JoinRequest(this.member, this.expiry, this.challenge);
  final Member member;
  final int expiry;
  final Uint8List challenge;
}

enum PayloadKind { text, audio, roster, receipt, participantName, photo }

final class ParticipantNameChange {
  ParticipantNameChange(this.revision, String value)
    : name = normalizeParticipantName(value) {
    if (revision < 1 || revision > 0xffffffff) {
      throw const FormatException('Versão do nome inválida.');
    }
  }

  factory ParticipantNameChange.decode(Uint8List body) {
    if (body.length < 5 || body.length > 36) {
      throw const FormatException('Alteração de nome inválida.');
    }
    return ParticipantNameChange(read32(body), utf8.decode(body.sublist(4)));
  }

  final int revision;
  final String name;

  Uint8List encode() => bytes([...u32(revision), ...utf8.encode(name)]);
}

final class Envelope {
  const Envelope(this.kind, this.origin, this.destination, this.id, this.body);
  final PayloadKind kind;
  final Uint8List origin;
  final Uint8List destination;
  final Uint8List id;
  final Uint8List body;
}

final class TramaCrypto {
  TramaCrypto(this.sodium);
  final Sodium sodium;
  static const _requestPrefix = 'trama:pedido:1:';
  static const _invitePrefix = 'trama:convite:1:';
  static const _rekeyPrefix = 'trama:rotacao:1:';
  static const maxMembers = 8;
  static const _lifetime = Duration(minutes: 15);
  static const _headerBytes = 146;
  static const _signatureBytes = 64;

  Uint8List random(int length) => sodium.randombytes.buf(length);

  String adminCode(Member admin) {
    final hash = sodium.crypto.genericHash(message: admin.signing, outLen: 16);
    return hex(hash.take(8).toList()).toUpperCase();
  }

  Uint8List _sign(Iterable<int> data, SecureKey key) =>
      sodium.crypto.sign.detached(message: bytes(data), secretKey: key);

  void _verify(Iterable<int> data, Uint8List signature, Uint8List publicKey) {
    if (!sodium.crypto.sign.verifyDetached(
      message: bytes(data),
      signature: signature,
      publicKey: publicKey,
    )) {
      throw const FormatException('Assinatura inválida.');
    }
  }

  Roster signRoster(
    Uint8List net,
    SecureKey signer,
    int version,
    List<Member> members,
  ) {
    if (version < 1 ||
        version > 0xffffffff ||
        members.isEmpty ||
        members.length > maxMembers) {
      throw const FormatException('Limite de oito participantes por rede.');
    }
    final body = bytes([
      ...u32(version),
      members.length,
      for (final m in members) ...m.encode(),
    ]);
    return readRoster(
      net,
      bytes([
        ...body,
        ..._sign([...utf8.encode('trama/roster/1'), ...net, ...body], signer),
      ]),
    );
  }

  Roster readRoster(Uint8List net, Uint8List data, {Uint8List? trustedAdmin}) {
    if (data.length < 5 + 74 + _signatureBytes || data.length > 910) {
      throw const FormatException('Lista de membros inválida.');
    }
    final body = Uint8List.sublistView(data, 0, data.length - _signatureBytes);
    final reader = _Reader(body);
    final version = reader.uint32;
    final count = reader.byte;
    if (version == 0 || count < 1 || count > maxMembers) {
      throw const FormatException('Lista de membros inválida.');
    }
    final members = List.generate(
      count,
      (_) => Member._read(reader),
      growable: false,
    );
    if (reader.rest.isNotEmpty ||
        members.map((m) => m.id).toSet().length != count ||
        members.map((m) => hex(m.signing)).toSet().length != count ||
        members.map((m) => hex(m.box)).toSet().length != count ||
        (trustedAdmin != null && !same(trustedAdmin, members.first.signing))) {
      throw const FormatException('Lista de membros inconsistente.');
    }
    _verify(
      [...utf8.encode('trama/roster/1'), ...net, ...body],
      Uint8List.sublistView(data, body.length),
      members.first.signing,
    );
    return Roster(
      version,
      List.unmodifiable(members),
      Uint8List.fromList(data),
    );
  }

  Roster renameParticipant(
    Network net,
    Identity admin,
    Member participant,
    String name,
  ) => signRoster(net.id, admin.signing.secretKey, net.roster.version + 1, [
    for (final member in net.roster.members)
      member.matches(participant)
          ? Member(member.node, member.signing, member.box, name)
          : member,
  ]);

  Network createNetwork(Member admin, Identity identity) {
    var net = random(8);
    while (net.every((b) => b == 0) || net.every((b) => b == 255)) {
      net = random(8);
    }
    return Network(
      net,
      1,
      random(32),
      signRoster(net, identity.signing.secretKey, 1, [admin]),
    );
  }

  String makeRequest(
    Member member,
    Identity identity,
    Uint8List challenge,
    DateTime now,
  ) {
    final value = bytes([
      ...u32(timestamp(now.add(_lifetime))),
      ...challenge,
      ...member.encode(),
    ]);
    return _requestPrefix +
        encode64([
          ...value,
          ..._sign([
            ...utf8.encode(_requestPrefix),
            ...value,
          ], identity.signing.secretKey),
        ]);
  }

  JoinRequest readRequest(String code, DateTime now) {
    final raw = _fromQr(code, _requestPrefix);
    if (raw.length < 20 + 74 + _signatureBytes) {
      throw const FormatException('Solicitação inválida.');
    }
    final value = Uint8List.sublistView(raw, 0, raw.length - _signatureBytes);
    final reader = _Reader(value);
    final expiry = reader.uint32;
    _checkExpiry(expiry, now);
    final challenge = reader.take(16);
    final member = Member._read(reader);
    if (reader.rest.isNotEmpty) {
      throw const FormatException('Solicitação inválida.');
    }
    _verify(
      [...utf8.encode(_requestPrefix), ...value],
      Uint8List.sublistView(raw, value.length),
      member.signing,
    );
    return JoinRequest(member, expiry, challenge);
  }

  String makeInvite(Network network, JoinRequest request, Identity admin) =>
      _protectCredential(
        network,
        request.member,
        request.challenge,
        request.expiry,
        admin,
        _invitePrefix,
      );

  String makeRekey(
    Network network,
    Member member,
    Identity admin,
    DateTime now,
  ) => _protectCredential(
    network,
    member,
    random(16),
    timestamp(now.add(_lifetime)),
    admin,
    _rekeyPrefix,
  );

  String _protectCredential(
    Network network,
    Member recipient,
    Uint8List challenge,
    int expiry,
    Identity admin,
    String purpose,
  ) {
    final body = bytes([
      ...network.credentials,
      ...challenge,
      ...u32(expiry),
      ...recipient.node,
      ...recipient.signing,
      ...network.roster.encoded,
    ]);
    final signature = _sign([
      ...utf8.encode(purpose),
      ...body,
    ], admin.signing.secretKey);
    return purpose +
        encode64(
          sodium.crypto.box.seal(
            message: bytes([...body, ...signature]),
            publicKey: recipient.box,
          ),
        );
  }

  Network openInvite(
    String code,
    Member me,
    Identity identity,
    Uint8List challenge,
    String? expectedAdmin,
    DateTime now, {
    Uint8List? trustedAdmin,
  }) => _openCredential(
    code,
    me,
    identity,
    now,
    challenge: challenge,
    expectedAdmin: expectedAdmin,
    trustedAdmin: trustedAdmin,
  );

  Network openRekey(
    String code,
    Member me,
    Identity identity,
    Network current,
    DateTime now,
  ) => _openCredential(code, me, identity, now, current: current);

  Network _openCredential(
    String code,
    Member recipient,
    Identity identity,
    DateTime now, {
    Uint8List? challenge,
    String? expectedAdmin,
    Uint8List? trustedAdmin,
    Network? current,
  }) {
    final purpose = current == null ? _invitePrefix : _rekeyPrefix;
    final raw = sodium.crypto.box.sealOpen(
      cipherText: _fromQr(code, purpose),
      publicKey: identity.box.publicKey,
      secretKey: identity.box.secretKey,
    );
    if (raw.length < 104 + _signatureBytes) {
      throw const FormatException('Credencial inválida.');
    }
    final body = Uint8List.sublistView(raw, 0, raw.length - _signatureBytes);
    final reader = _Reader(body);
    final id = reader.take(8);
    final epoch = reader.uint32;
    final key = reader.take(32);
    final nonce = reader.take(16);
    _checkExpiry(reader.uint32, now);
    final node = reader.take(8);
    final signing = reader.take(32);
    final roster = readRoster(
      id,
      reader.rest,
      trustedAdmin: current?.roster.admin.signing ?? trustedAdmin,
    );
    if (epoch < 1 ||
        (current == null && expectedAdmin == null && trustedAdmin == null) ||
        (current != null &&
            (!same(id, current.id) ||
                epoch <= current.epoch ||
                roster.version < current.roster.version)) ||
        (challenge != null && !same(nonce, challenge)) ||
        (expectedAdmin != null &&
            adminCode(roster.admin) !=
                expectedAdmin.replaceAll(RegExp(r'\s|-'), '').toUpperCase()) ||
        !same(node, recipient.node) ||
        !same(signing, recipient.signing) ||
        !roster.members.any(recipient.matches)) {
      throw const FormatException(
        'Credencial de outro rádio, solicitação ou administrador.',
      );
    }
    _verify(
      [...utf8.encode(purpose), ...body],
      Uint8List.sublistView(raw, body.length),
      roster.admin.signing,
    );
    return Network(
      Uint8List.fromList(id),
      epoch,
      Uint8List.fromList(key),
      roster,
    );
  }

  Uint8List encrypt(
    Network net,
    Identity identity,
    Envelope envelope,
    Member recipient,
  ) {
    final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
    final key = aead.keygen();
    final rawKey = key.extractBytes();
    try {
      final nonce = random(aead.nonceBytes);
      final wrapped = sodium.crypto.box.seal(
        message: rawKey,
        publicKey: recipient.box,
      );
      final header = bytes([
        1,
        envelope.kind.index + 1,
        ...net.id,
        ...envelope.origin,
        ...envelope.destination,
        ...envelope.id,
        ...nonce,
        ...wrapped,
      ]);
      final cipher = aead.encrypt(
        message: envelope.body,
        nonce: nonce,
        key: key,
        additionalData: header,
      );
      final unsigned = [...header, ...cipher];
      final result = bytes([
        ...unsigned,
        ..._sign(unsigned, identity.signing.secretKey),
      ]);
      if (result.length > maxEnvelope) {
        throw const FormatException('Mensagem excede o limite do rádio.');
      }
      return result;
    } finally {
      rawKey.fillRange(0, rawKey.length, 0);
      key.dispose();
    }
  }

  Envelope decrypt(
    Network net,
    Identity identity,
    Uint8List receiver,
    Uint8List value,
  ) {
    if (value.length < minEnvelope ||
        value.length > maxEnvelope ||
        value[0] != 1 ||
        value[1] < 1 ||
        value[1] > PayloadKind.values.length ||
        !same(value.sublist(2, 10), net.id) ||
        !same(value.sublist(18, 26), receiver)) {
      throw const FormatException(
        'Envelope de outra rede, versão ou destinatário.',
      );
    }
    final origin = Uint8List.sublistView(value, 10, 18);
    final members = net.roster.members.where((m) => same(m.node, origin));
    if (members.isEmpty) {
      throw const FormatException(
        'Remetente ainda ausente da lista de membros.',
      );
    }
    final split = value.length - _signatureBytes;
    _verify(
      Uint8List.sublistView(value, 0, split),
      Uint8List.sublistView(value, split),
      members.first.signing,
    );
    final unwrapped = sodium.crypto.box.sealOpen(
      cipherText: Uint8List.sublistView(value, 66, _headerBytes),
      publicKey: identity.box.publicKey,
      secretKey: identity.box.secretKey,
    );
    final key = sodium.secureCopy(unwrapped);
    unwrapped.fillRange(0, unwrapped.length, 0);
    try {
      final body = sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
        cipherText: Uint8List.sublistView(value, _headerBytes, split),
        nonce: Uint8List.sublistView(value, 42, 66),
        key: key,
        additionalData: Uint8List.sublistView(value, 0, _headerBytes),
      );
      return Envelope(
        PayloadKind.values[value[1] - 1],
        origin,
        receiver,
        Uint8List.sublistView(value, 26, 42),
        body,
      );
    } finally {
      key.dispose();
    }
  }

  Uint8List _fromQr(String code, String prefix) {
    final value = code.trim();
    if (!value.startsWith(prefix) || value.length > 1800) {
      throw const FormatException('Código incompatível com esta etapa.');
    }
    return decode64(value.substring(prefix.length));
  }

  void _checkExpiry(int expiry, DateTime now) {
    final current = timestamp(now);
    if (expiry <= current || expiry > current + _lifetime.inSeconds + 120) {
      throw const FormatException(
        'Código expirado ou relógios fora de sincronia.',
      );
    }
  }
}
