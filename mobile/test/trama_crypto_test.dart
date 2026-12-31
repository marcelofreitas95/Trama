import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:sodium/sodium.dart';
import 'package:trama/trama_crypto.dart';
import 'package:trama/trama_controller.dart';
import 'package:trama/trama_radio.dart';
import 'package:trama/trama_invite.dart';

void main() {
  late TramaCrypto crypto;
  late Identity owner;
  late Identity guest;
  late Identity third;
  late Member admin;
  late Member attendee;
  late Member other;
  late Network network;
  late Uint8List challenge;
  late String invite;
  final now = DateTime.utc(2026, 12, 8, 12);

  setUpAll(() async {
    final library =
        Platform.environment['TRAMA_LIBSODIUM'] ??
        (Platform.isWindows
            ? 'libsodium.dll'
            : Platform.isMacOS
            ? 'libsodium.dylib'
            : 'libsodium.so');
    crypto = TramaCrypto(
      await SodiumInit.init(() => DynamicLibrary.open(library)),
    );
  });

  setUp(() {
    owner = Identity.create(crypto.sodium);
    guest = Identity.create(crypto.sodium);
    third = Identity.create(crypto.sodium);
    admin = owner.member(bytes(List.filled(8, 1)), 'Ana');
    attendee = guest.member(bytes(List.filled(8, 2)), 'Bruno');
    other = third.member(bytes(List.filled(8, 3)), 'Clara');
    final initial = crypto.createNetwork(admin, owner);
    final roster = crypto.signRoster(initial.id, owner.signing.secretKey, 2, [
      admin,
      attendee,
      other,
    ]);
    network = Network(initial.id, initial.epoch, initial.linkKey, roster);
    challenge = crypto.random(16);
    final request = crypto.readRequest(
      crypto.makeRequest(attendee, guest, challenge, now),
      now,
    );
    invite = crypto.makeInvite(network, request, owner);
  });

  tearDown(() {
    for (final identity in [owner, guest, third]) {
      identity.signing.secretKey.dispose();
      identity.box.secretKey.dispose();
      identity.localKey.dispose();
    }
  });

  Network enter({Uint8List? nonce, String? fingerprint, DateTime? at}) =>
      crypto.openInvite(
        invite,
        attendee,
        guest,
        nonce ?? challenge,
        fingerprint ?? crypto.adminCode(admin),
        at ?? now,
      );

  test('o privado iniciado no grupo só inclui o participante escolhido', () {
    final peers = [attendee, other];
    final group = (
      id: 'g12',
      name: 'Trilha',
      members: [admin.id, attendee.id, other.id],
    );
    final room = privateRoom(recipientsFor(group, peers).first);
    expect(isPrivate(group), isFalse);
    expect(isPrivate(room), isTrue);
    expect(recipientsFor(room, peers), [attendee]);
    expect(
      recipientsFor((
        id: room.id,
        name: room.name,
        members: group.members,
      ), peers),
      [attendee],
    );
    expect(recipientsFor(room, [other]), isEmpty);
    expect(
      recipientsFor((id: allRoom, name: 'Rede', members: <String>[]), peers),
      peers,
    );
  });

  test('negocia blocos maiores somente em firmware atualizado', () {
    expect(blePayload(517, upgraded: false), 20);
    expect(blePayload(23, upgraded: true), 20);
    expect(blePayload(100, upgraded: true), 97);
    expect(blePayload(185, upgraded: true), 180);
    expect(blePayload(517, upgraded: true), 180);
    final status = Uint8List(16);
    expect(RadioInfo(status).supportsEvents, isFalse);
    status[9] = 128;
    expect(RadioInfo(status).supportsEvents, isTrue);
  });

  test('o convite entrega a mesma credencial ao participante autorizado', () {
    final entered = enter();
    expect(entered.credentials, network.credentials);
    expect(entered.linkKey, hasLength(32));
    expect(entered.roster.members.map((member) => member.id), [
      admin.id,
      attendee.id,
      other.id,
    ]);
  });

  test('o administrador publica o novo nome do membro autenticado', () {
    final change = ParticipantNameChange(2, '  João Silva  ');
    final packet = crypto.encrypt(
      enter(),
      guest,
      Envelope(
        PayloadKind.participantName,
        attendee.node,
        admin.node,
        crypto.random(16),
        change.encode(),
      ),
      admin,
    );
    final opened = crypto.decrypt(network, owner, admin.node, packet);
    expect(opened.kind, PayloadKind.participantName);
    expect(opened.origin, attendee.node);
    final request = ParticipantNameChange.decode(opened.body);
    expect(request.revision, 2);
    expect(request.name, 'João Silva');

    final updated = crypto.renameParticipant(
      network,
      owner,
      attendee,
      request.name,
    );
    final received = crypto.readRoster(
      network.id,
      updated.encoded,
      trustedAdmin: admin.signing,
    );
    expect(received.version, network.roster.version + 1);
    expect(received.admin.name, admin.name);
    expect(received.members.singleWhere(attendee.matches).name, 'João Silva');
    expect(received.members.singleWhere(other.matches).name, other.name);
    expect(
      () => crypto.renameParticipant(network, guest, attendee, request.name),
      throwsFormatException,
    );
  });

  test('o nome do participante respeita o limite de bytes em UTF-8', () {
    expect(normalizeParticipantName('á' * 16), 'á' * 16);
    expect(() => normalizeParticipantName('á' * 17), throwsFormatException);
    expect(() => normalizeParticipantName('   '), throwsFormatException);
    expect(
      () => ParticipantNameChange.decode(bytes([...u32(0), 65])),
      throwsFormatException,
    );
  });

  test(
    'um QR registra o convidado e entrega a credencial aos dois lados',
    () async {
      var host = crypto.createNetwork(admin, owner);
      final session = await InviteSession.open(crypto, owner, host, (
        request,
      ) async {
        if (!host.roster.members.any(request.member.matches)) {
          final roster = crypto.signRoster(
            host.id,
            owner.signing.secretKey,
            host.roster.version + 1,
            [...host.roster.members, request.member],
          );
          host = Network(host.id, host.epoch, host.linkKey, roster);
        }
        return crypto.makeInvite(host, request, owner);
      });
      addTearDown(session.close);
      final code = session.offer.code;
      final offer = InviteOffer.read(code, DateTime.now());
      final entered = await offer.join(crypto, attendee, guest);
      expect(entered.credentials, host.credentials);
      expect(entered.roster.members.map((member) => member.id), [
        admin.id,
        attendee.id,
      ]);
      expect(host.roster.members.any(attendee.matches), isTrue);
      expect(
        (await offer.join(crypto, attendee, guest)).credentials,
        host.credentials,
      );
      expect(host.roster.version, 2);
      await expectLater(
        offer.join(crypto, other, third),
        throwsFormatException,
      );
      expect(
        () => InviteOffer.read(
          code,
          DateTime.now().add(const Duration(minutes: 16)),
        ),
        throwsFormatException,
      );
    },
  );

  test('o convite vincula destinatário, desafio, administrador e validade', () {
    expect(
      () => crypto.openInvite(
        invite,
        other,
        third,
        challenge,
        crypto.adminCode(admin),
        now,
      ),
      throwsA(isA<SodiumException>()),
    );
    final differentChallenge = Uint8List.fromList(challenge);
    differentChallenge[0] ^= 1;
    expect(() => enter(nonce: differentChallenge), throwsFormatException);
    expect(
      () => enter(fingerprint: crypto.adminCode(other)),
      throwsFormatException,
    );
    expect(
      () => enter(at: now.add(const Duration(minutes: 16))),
      throwsFormatException,
    );
  });

  test(
    'um envelope assinado só abre para o destinatário e rejeita alteração',
    () {
      final message = Envelope(
        PayloadKind.text,
        admin.node,
        attendee.node,
        crypto.random(16),
        bytes(utf8.encode('Mensagem pelo Trama.')),
      );
      final encrypted = crypto.encrypt(network, owner, message, attendee);
      final opened = crypto.decrypt(enter(), guest, attendee.node, encrypted);
      expect(opened.kind, message.kind);
      expect(opened.id, message.id);
      expect(opened.body, message.body);
      expect(
        () => crypto.decrypt(network, third, other.node, encrypted),
        throwsFormatException,
      );
      expect(
        () => crypto.decrypt(network, third, attendee.node, encrypted),
        throwsA(isA<SodiumException>()),
      );
      final tampered = Uint8List.fromList(encrypted);
      tampered[150] ^= 1;
      expect(
        () => crypto.decrypt(network, guest, attendee.node, tampered),
        throwsFormatException,
      );
    },
  );

  test(
    'preserva os códigos de mensagem e cifra a foto para o destinatário',
    () {
      final jpeg = image.encodeJpg(image.Image(width: 48, height: 64));
      final body = utf8.encode(jsonEncode({'data': encode64(jpeg)}));
      final packet = crypto.encrypt(
        network,
        owner,
        Envelope(
          PayloadKind.photo,
          admin.node,
          attendee.node,
          crypto.random(16),
          body,
        ),
        attendee,
      );
      final opened = crypto.decrypt(enter(), guest, attendee.node, packet);

      expect(PayloadKind.participantName.index, 4);
      expect(packet[1], 6);
      expect(opened.kind, PayloadKind.photo);
      expect(
        decode64(jsonDecode(utf8.decode(opened.body))['data'] as String),
        jpeg,
      );
    },
  );

  test(
    'a rotação exclui o revogado e rejeita aplicar a mesma época de novo',
    () {
      final roster = crypto.signRoster(network.id, owner.signing.secretKey, 3, [
        admin,
        attendee,
      ]);
      final next = Network(network.id, 2, crypto.random(32), roster);
      final rekey = crypto.makeRekey(next, attendee, owner, now);
      final accepted = crypto.openRekey(rekey, attendee, guest, enter(), now);
      expect(accepted.credentials, next.credentials);
      expect(accepted.linkKey, isNot(network.linkKey));
      expect(accepted.roster.members.any(other.matches), isFalse);
      expect(
        () => crypto.openRekey(rekey, attendee, guest, accepted, now),
        throwsFormatException,
      );
      expect(
        () => crypto.openRekey(rekey, other, third, network, now),
        throwsA(isA<SodiumException>()),
      );
    },
  );
}
