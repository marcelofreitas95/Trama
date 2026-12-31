import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:sodium_libs/sodium_libs.dart';
import 'package:sqflite/sqflite.dart';

import 'trama_crypto.dart';
import 'trama_invite.dart';
import 'trama_photo.dart';
import 'trama_radio.dart';
import 'trama_store.dart';
import 'trama_voice.dart';

const allRoom = 'todos';
const _allRoomName = 'Toda a rede';
const maxTextBytes = 512;
const maxOutbox = 192;
const maxPending = 64;
const retainedControls = 24;

typedef Room = ({String id, String name, List<String> members});
Room privateRoom(Member peer) =>
    (id: peer.id, name: peer.name, members: [peer.id]);
bool isPrivate(Room room) => room.id != allRoom && !room.id.startsWith('g');

List<Member> recipientsFor(Room room, List<Member> peers) {
  if (room.id == allRoom) return peers;
  // A direct conversation is strictly addressed by its peer ID.
  return peers
      .where(
        (m) => isPrivate(room) ? m.id == room.id : room.members.contains(m.id),
      )
      .toList();
}

typedef Conversation = ({Room room, ChatMessage? last, int unread});
typedef ChatMessage = ({
  String id,
  String origin,
  PayloadKind kind,
  Uint8List body,
  DateTime time,
  int waiting,
  int onRadio,
  int delivered,
});

final class TramaController extends ChangeNotifier with WidgetsBindingObserver {
  TramaController(this.store) {
    WidgetsBinding.instance.addObserver(this);
    radio.changed = _requestSync;
    radio.wifiChanged = () {
      _lastWifi = null;
      _requestSync();
    };
    radio.disconnected = () {
      if (_disposed || _manualDisconnect) return;
      if (info != null && defaultTargetPlatform == TargetPlatform.android) {
        unawaited(_platform('reconnecting'));
        _serviceTimeout ??= Timer(const Duration(minutes: 2), () {
          _serviceTimeout = null;
          if (info == null) unawaited(_platform('stop'));
        });
      }
      info = null;
      wifiInfo = null;
      synced = false;
      notifyListeners();
      _retry(soon: true);
    };
    scheduleMicrotask(_resume);
  }

  final TramaStore store;
  final radio = TramaRadio();
  Timer? _timer;
  Timer? _serviceTimeout;
  bool _disposed = false;
  bool _manualDisconnect = false;
  bool _requested = false;
  bool _background = false;
  bool _syncing = false;
  bool get foregroundBusy => busy && !_syncing;
  bool _reconnecting = false;
  bool get reconnecting => info == null && _reconnecting;
  DateTime? _lastWifi;
  static const _channel = MethodChannel('app.trama/background');

  Future<void> _platform(
    String method, [
    Map<String, String>? arguments,
  ]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // OS background limits must not interrupt a foreground transfer.
    } on MissingPluginException {
      // Desktop tests have no native service.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    if (!_background) _resume();
  }

  void _resume() {
    if (_disposed || _manualDisconnect) return;
    if (info != null) {
      unawaited(_platform('start'));
      if (!radio.usingWifi) _lastWifi = null;
      _requestSync();
    } else if (!busy && savedDevice != null) {
      unawaited(connect(savedDevice!));
    }
  }

  void _retry({bool soon = false}) {
    _timer?.cancel();
    if (_disposed || _manualDisconnect || savedDevice == null) return;
    _timer = Timer(Duration(seconds: soon ? 1 : 12), () {
      if (busy) {
        _retry();
      } else if (!_background ||
          defaultTargetPlatform == TargetPlatform.android) {
        _resume();
      }
    });
  }

  void _requestSync() {
    if (_disposed || info == null) return;
    _requested = true;
    _timer?.cancel();
    if (!busy) _timer = Timer(Duration.zero, _drain);
  }

  void _scheduleNext() {
    if (_disposed || info == null) return;
    _timer?.cancel();
    final preparing =
        !radio.usingWifi &&
        info!.supportsEvents &&
        _lastWifi == null &&
        (wifiInfo?.link == WifiLink.connecting ||
            wifiInfo?.link == WifiLink.connected);
    _timer = Timer(
      _requested
          ? Duration.zero
          : Duration(
              seconds: !radio.listening
                  ? 2
                  : preparing
                  ? 3
                  : 25,
            ),
      _drain,
    );
  }

  Future<void> _drain() async {
    if (info == null || _disposed) return;
    if (busy) {
      _requested = true;
      return;
    }
    _requested = false;
    _syncing = true;
    try {
      await _run(_sync);
    } finally {
      _syncing = false;
      _scheduleNext();
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  TramaCrypto get crypto => store.crypto;
  Member? get self => store.self;
  String? get participantName => store.profile['name'] as String?;
  Map<String, dynamic>? get _networkChange =>
      store.profile['networkChange'] as Map<String, dynamic>?;
  bool get changingNetwork => _networkChange != null;
  Network? get network => changingNetwork ? null : store.network;
  bool get administrator =>
      self != null && network != null && self!.matches(network!.roster.admin);
  List<Member> get peers =>
      network?.roster.members.where((m) => m.id != self?.id).toList() ?? [];
  RadioInfo? info;
  WifiInfo? wifiInfo;
  Completer<void>? _operation;
  bool get busy => _operation != null;
  bool synced = false;
  String? error;
  String? get savedDevice => store.profile['device'] as String?;

  Future<T?> _run<T>(Future<T> Function() action, {bool wait = false}) async {
    while (wait && _operation != null) {
      await _operation!.future;
    }
    if (busy || _disposed) return null;
    final operation = _operation = Completer<void>();
    error = null;
    notifyListeners();
    try {
      return await action();
    } on FormatException catch (exception) {
      error = exception.message;
    } on RadioException catch (exception) {
      error = exception.message;
    } on SodiumException {
      error = 'O código ou a assinatura não pôde ser validado.';
    } catch (_) {
      error = 'A operação falhou. Confira a conexão e tente novamente.';
    } finally {
      _operation = null;
      operation.complete();
      notifyListeners();
      if (_requested && !_syncing) _scheduleNext();
    }
    return null;
  }

  Future<void> connect(String device) async => _run(() async {
    _manualDisconnect = false;
    _timer?.cancel();
    _lastWifi = null;
    synced = false;
    info = null;
    wifiInfo = null;
    final bonded = device == savedDevice;
    final pairing = bonded ? store.profile['localRadio'] as String? : null;
    _reconnecting = bonded;
    notifyListeners();
    final RadioInfo found;
    try {
      found = await radio.connect(device, pairing: pairing, bonded: bonded);
    } catch (_) {
      _retry();
      rethrow;
    } finally {
      _reconnecting = false;
    }
    final bound = store.profile['node'] as String?;
    if (bound != null && !same(decode64(bound), found.node)) {
      await radio.close();
      throw const RadioException('Este celular está vinculado a outro rádio.');
    }
    await store.save({
      'device': device,
      'node': encode64(found.node),
      'localRadio': ?radio.activePairing,
    });
    if (!radio.connected) {
      _retry(soon: true);
      return;
    }
    info = found;
    notifyListeners();
    _serviceTimeout?.cancel();
    _serviceTimeout = null;
    if (!_background || defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_platform('start'));
    }
    try {
      if (network != null || changingNetwork) {
        await _sync(triedPairing: pairing);
      } else {
        await _refreshWifi(found, triedPairing: pairing);
      }
    } finally {
      _scheduleNext();
    }
  });

  Future<void> disconnect() async => _run(() async {
    _manualDisconnect = true;
    _timer?.cancel();
    _serviceTimeout?.cancel();
    _serviceTimeout = null;
    unawaited(_platform('stop'));
    await radio.close();
    info = null;
    wifiInfo = null;
    synced = false;
  });

  Future<bool?> restartRadio() => _run(() async {
    await radio.restart();
    return true;
  }, wait: true);

  Future<LoRaPowerInfo?> readLoRaPower() =>
      _run(() => radio.loraPower(), wait: true);

  Future<LoRaPowerInfo?> setLoRaPower(LoRaPowerLevel level, Uint8List node) =>
      _run(() async {
        final current = info;
        if (current == null || !same(current.node, node)) {
          throw const RadioException(
            'Reconecte o rádio para ajustar a potência.',
          );
        }
        return radio.loraPower(level);
      }, wait: true);

  Future<List<WifiAccessPoint>?> scanWifi() => _run(radio.scanWifi, wait: true);

  Future<void> _refreshWifi(RadioInfo current, {String? triedPairing}) async {
    if (!current.supportsWifi) return;
    try {
      final status = await radio.wifiInfo();
      if (!identical(info, current)) return;
      _lastWifi = status.link == WifiLink.connecting ? null : DateTime.now();
      wifiInfo = status;
      if (status.link == WifiLink.connected &&
          current.supportsEvents &&
          !radio.usingWifi) {
        final pairing = await radio.readWifiPairing();
        if (!identical(info, current)) return;
        // The TLS identity can take a moment to initialize on first boot.
        if (pairing == null) {
          _lastWifi = null;
          return;
        }
        final record = encode64(pairing.data);
        if (store.profile['localRadio'] != record) {
          await store.save({'localRadio': record});
        }
        if (!identical(info, current) || record == triedPairing) return;
        await radio.useWifi(pairing);
        _requestSync();
      }
    } catch (_) {
      // Keep the last confirmed Wi-Fi status if the optional read fails.
    }
  }

  Future<WifiInfo?> configureWifi(List<int> ssid, String password) =>
      _run(() async {
        if (radio.usingWifi) {
          // Changing SSID tears down the station interface. Keep the bonded
          // path until the ESP32 confirms association with the new network.
          try {
            final found = await radio.connect(savedDevice!, bonded: true);
            if (!same(found.node, info!.node)) {
              await radio.close();
              throw const RadioException(
                'O rádio encontrado não é o rádio vinculado.',
              );
            }
            info = found;
          } catch (_) {
            info = null;
            _retry(soon: true);
            rethrow;
          }
        }
        final result = await radio.configureWifi(ssid, password);
        if (info != null) wifiInfo = result;
        _lastWifi = null;
        _requestSync();
        return result;
      }, wait: true);

  Future<void> name(String value) async => _run(() async {
    if (changingNetwork) return;
    final name = normalizeParticipantName(value);
    if (name == participantName) return;
    final changes = <String, dynamic>{'name': name, 'challenge': null};
    final net = network;
    if (net != null) {
      if (administrator) {
        final roster = crypto.renameParticipant(
          net,
          store.identity,
          net.roster.admin,
          name,
        );
        changes['roster'] = encode64(roster.encoded);
      } else {
        final revision = (store.profile['nameRevision'] as int? ?? 0) + 1;
        changes['nameRevision'] = ParticipantNameChange(
          revision,
          name,
        ).revision;
      }
    }
    await store.save(changes);
    if (net != null) _requestSync();
  }, wait: true);

  Future<void> createNetwork() async => _run(() async {
    if (network != null || changingNetwork) return;
    final me = self;
    if (me == null) throw const FormatException('Defina seu nome primeiro.');
    if (info?.epoch != 0) {
      throw const RadioException(
        'Conecte um rádio ainda sem credencial de rede.',
      );
    }
    final created = crypto.createNetwork(me, store.identity);
    await store.save(store.networkSettings(created));
    await _sync();
  }, wait: true);

  Future<InviteSession?> offerInvite() => _run(() async {
    final net = network;
    if (net == null || !administrator) {
      throw const FormatException(
        'O administrador pode convidar participantes.',
      );
    }
    return InviteSession.open(crypto, store.identity, net, (request) async {
      if (foregroundBusy) return null;
      final code = await _run(() async {
        final current = network;
        if (current == null ||
            !administrator ||
            !same(net.credentials, current.credentials)) {
          throw const FormatException('A rede mudou. Abra um novo convite.');
        }
        return _issueInvite(current, request);
      }, wait: true);
      if (code == null) throw const FormatException('Convite recusado.');
      return code;
    });
  });

  Future<void> joinInvite(String code) async => _run(() async {
    final me = self;
    final radioStatus = info;
    if (me == null || radioStatus == null) {
      throw const RadioException('Conecte o rádio e defina seu nome.');
    }
    if (changingNetwork) {
      throw const RadioException(
        'Sincronize o rádio para concluir a troca de rede.',
      );
    }
    final offer = InviteOffer.read(code, DateTime.now());
    final current = network;
    if (current != null && same(current.id, offer.networkId)) {
      throw const FormatException('Este celular já está nessa rede.');
    }
    final replace = current != null || radioStatus.epoch != 0;
    if (replace) _checkNetworkReset();
    final updated = await offer.join(crypto, me, store.identity);
    if (replace) {
      await store.save({'networkChange': store.networkSettings(updated)});
    } else {
      await store.save({...store.networkSettings(updated), 'challenge': null});
    }
    await _sync();
  }, wait: true);

  Future<void> leaveNetwork() async => _run(() async {
    _checkNetworkReset();
    await store.save({'networkChange': <String, dynamic>{}});
    await _sync();
  }, wait: true);

  void _checkNetworkReset() {
    final current = info;
    if (current == null) {
      throw const RadioException('Conecte o rádio para alterar a rede.');
    }
    if (!current.storageReady) {
      throw const RadioException('O armazenamento do rádio está indisponível.');
    }
    if (current.epoch != 0 && !current.canClearNetwork) {
      throw const RadioException(
        'Atualize o firmware do rádio para apagar a credencial antiga.',
      );
    }
  }

  Future<RadioInfo> _completeNetworkChange(RadioInfo status) async {
    final replacement = _networkChange!;
    _checkNetworkReset();
    synced = false;
    if (status.epoch != 0) {
      await radio.clearNetwork();
      status = await radio.info();
      info = status;
      if (status.epoch != 0) {
        throw const RadioException('A credencial antiga ainda está no rádio.');
      }
    }
    await store.clearNetworkData();
    await store.save({
      'network': null,
      'roster': null,
      'radioEpoch': null,
      'announced': null,
      'nameQueuedRevision': store.profile['nameRevision'],
      'peerNameRevisions': null,
      'challenge': null,
      'networkChange': null,
      ...replacement,
    });
    return status;
  }

  Future<String?> requestCode() => _run(() async {
    final me = self;
    if (me == null || network != null) {
      throw const FormatException('Conecte o rádio e defina seu nome.');
    }
    final challenge = crypto.random(16);
    final code = crypto.makeRequest(
      me,
      store.identity,
      challenge,
      DateTime.now(),
    );
    await store.save({'challenge': encode64(challenge)});
    return code;
  });

  Future<String?> invite(String code) => _run(() async {
    final net = network;
    if (!administrator || net == null) {
      throw const FormatException(
        'A criação de convites é feita pelo administrador.',
      );
    }
    final request = crypto.readRequest(code, DateTime.now());
    return _issueInvite(net, request);
  });

  Future<String> _issueInvite(Network net, JoinRequest request) async {
    final registered = net.roster.members.any(request.member.matches);
    if (request.member.matches(self!)) {
      throw const FormatException('Use o pedido de outro participante.');
    }
    final roster = registered
        ? net.roster
        : crypto.signRoster(
            net.id,
            store.identity.signing.secretKey,
            net.roster.version + 1,
            [...net.roster.members, request.member],
          );
    final updated = Network(net.id, net.epoch, net.linkKey, roster);
    final invite = crypto.makeInvite(updated, request, store.identity);
    if (!registered) await store.save(store.networkSettings(updated));
    if (!registered) _requestSync();
    return invite;
  }

  Future<void> acceptInvite(String code, String adminCode) async => _run(
    () async {
      final me = self;
      final challenge = store.profile['challenge'] as String?;
      if (me == null || network != null || challenge == null) {
        throw const FormatException('Gere seu pedido de entrada primeiro.');
      }
      final updated = crypto.openInvite(
        code,
        me,
        store.identity,
        decode64(challenge),
        adminCode,
        DateTime.now(),
      );
      await store.save({...store.networkSettings(updated), 'challenge': null});
      if (info != null) await _sync();
    },
  );

  Future<void> revoke(Member member) async => _run(() async {
    final net = network!;
    if (!administrator || member.matches(self!)) {
      throw const FormatException(
        'Somente o administrador pode remover outros membros.',
      );
    }
    if (net.epoch == 0xffffffff) {
      throw const FormatException('Limite de rotações alcançado.');
    }
    final roster = crypto.signRoster(
      net.id,
      store.identity.signing.secretKey,
      net.roster.version + 1,
      net.roster.members.where((m) => !m.matches(member)).toList(),
    );
    final updated = Network(net.id, net.epoch + 1, crypto.random(32), roster);
    await store.save(store.networkSettings(updated));
    synced = false;
    _requestSync();
  });

  String rekeyCode(Member member) {
    final net = network!;
    if (!administrator || !net.roster.members.any(member.matches)) {
      throw const FormatException('Participante fora da rede.');
    }
    return crypto.makeRekey(net, member, store.identity, DateTime.now());
  }

  Future<void> acceptRekey(String code) async => _run(() async {
    final updated = crypto.openRekey(
      code,
      self!,
      store.identity,
      network!,
      DateTime.now(),
    );
    await store.save(store.networkSettings(updated));
    synced = false;
    if (info != null) await _sync();
  });

  Future<List<Room>> rooms() async {
    final rows = await store.db.query('rooms', orderBy: 'rowid DESC');
    return [
      for (final row in rows)
        _room(
          row['id'] as String,
          store.unseal('room:${row['id']}', row['data'] as Uint8List),
        ),
      if (peers.isNotEmpty)
        (
          id: allRoom,
          name: _allRoomName,
          members: peers.map((m) => m.id).toList(),
        ),
      for (final peer in peers) privateRoom(peer),
    ];
  }

  Room _room(String id, Map<String, dynamic> payload) => (
    id: id,
    name: payload['name'] as String,
    members: (payload['members'] as List).cast<String>(),
  );

  Map<String, dynamic> _groupData(Room room) => {
    'name': room.name,
    'members': room.members,
  };

  String _groupId(Map<String, dynamic> data) =>
      'g${hex(crypto.sodium.crypto.genericHash(message: bytes(utf8.encode(jsonEncode(data))), outLen: 16))}';

  Future<Room?> createGroup(
    String name,
    List<Member> members,
  ) => _run(() async {
    final title = name.trim();
    if (utf8.encode(title).length > 48 || title.isEmpty || members.length < 2) {
      throw const FormatException(
        'Use um nome de até 48 bytes e selecione pelo menos dois participantes.',
      );
    }
    final ids = [self!.id, ...members.map((m) => m.id)]..sort();
    final data = {'name': title, 'members': ids};
    final room = _room(_groupId(data), data);
    await _saveRoom(store.db, room);
    return room;
  });

  Future<void> _saveRoom(DatabaseExecutor db, Room room) async {
    await db.insert('rooms', {
      'id': room.id,
      'data': store.seal('room:${room.id}', _groupData(room)),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  static const _messages =
      'SELECT m.*, '
      '(SELECT count(*) FROM outbox WHERE ref=m.id AND uploaded=0) AS waiting, '
      '(SELECT count(*) FROM outbox WHERE ref=m.id AND uploaded=1) AS onradio, '
      '(SELECT count(*) FROM receipts WHERE ref=m.id) AS delivered '
      'FROM messages m ';

  Future<List<Conversation>> conversations() async {
    final rooms = await this.rooms();
    final rows = await store.db.rawQuery(
      '$_messages WHERE m.rowid IN (SELECT (SELECT rowid FROM messages '
      'WHERE room=r.room ORDER BY created DESC, rowid DESC LIMIT 1) '
      'FROM (SELECT DISTINCT room FROM messages) r) ORDER BY m.created DESC, m.rowid DESC',
    );
    final unread = {
      for (final row in await store.db.rawQuery(
        'SELECT room, count(*) AS n FROM messages WHERE unread=1 GROUP BY room',
      ))
        row['room']: row['n'] as int,
    };
    final remaining = {for (final room in rooms) room.id: room};
    final result = <Conversation>[];
    for (final row in rows) {
      final room = remaining.remove(row['room']);
      if (room == null) continue;
      result.add((
        room: room,
        last: _message(row),
        unread: unread[room.id] ?? 0,
      ));
    }
    return [
      ...result,
      for (final room in remaining.values) (room: room, last: null, unread: 0),
    ];
  }

  Future<void> markRead(String room, List<String> ids) async {
    if (_background || ids.isEmpty) return;
    final changed = await store.db.rawUpdate(
      'UPDATE messages SET unread=0 WHERE room=? AND unread=1 AND id IN (${List.filled(ids.length, '?').join(',')})',
      [room, ...ids],
    );
    if (changed > 0) notifyListeners();
  }

  Future<List<ChatMessage>> history(String room) async {
    final rows = await store.db.rawQuery(
      '$_messages WHERE room=? ORDER BY created DESC, m.rowid DESC LIMIT 150',
      [room],
    );
    return rows.map(_message).toList();
  }

  ChatMessage _message(Map<String, Object?> row) {
    final room = row['room'] as String;
    final id = row['id'] as String;
    final payload = store.unseal('message:$id:$room', row['data'] as Uint8List);
    return (
      id: id,
      origin: payload['origin'] as String,
      kind: PayloadKind.values[payload['kind'] as int],
      body: decode64(payload['body'] as String),
      time: DateTime.fromMillisecondsSinceEpoch(row['created'] as int),
      waiting: row['waiting'] as int,
      onRadio: row['onradio'] as int,
      delivered: row['delivered'] as int,
    );
  }

  Future<bool?> send(Room room, PayloadKind kind, Uint8List content) => _run(
    () async {
      final net = network!;
      final me = self!;
      if (content.isEmpty ||
          (kind == PayloadKind.text && content.length > maxTextBytes)) {
        throw const FormatException(
          'Use de 1 a 512 bytes por mensagem de texto.',
        );
      }
      if (kind == PayloadKind.audio && !Voice.valid(content)) {
        throw const FormatException('Formato de áudio incompatível.');
      }
      if (kind == PayloadKind.photo && !await ChatPhoto.valid(content)) {
        throw const FormatException('Formato ou tamanho da foto incompatível.');
      }
      final recipients = recipientsFor(room, peers);
      if (recipients.isEmpty) {
        throw const FormatException('A conversa não tem destinatários ativos.');
      }
      final messageId = hex(crypto.random(16));
      final wire = bytes(
        utf8.encode(
          jsonEncode({
            'data': encode64(content),
            if (room.id == allRoom) 'all': true,
            if (room.id.startsWith('g')) 'group': _groupData(room),
          }),
        ),
      );
      await store.db.transaction((txn) async {
        final queued = Sqflite.firstIntValue(
          await txn.rawQuery('SELECT count(*) FROM outbox'),
        )!;
        if (queued + recipients.length > maxOutbox - maxPending) {
          throw const FormatException(
            'A fila do LoRaWhats está cheia. Sincronize o rádio.',
          );
        }
        await _saveMessage(txn, messageId, room.id, me.id, kind, content);
        for (final recipient in recipients) {
          await _queue(txn, net, recipient, kind, wire, ref: messageId);
        }
      });
      _requestSync();
      return true;
    },
    wait: true,
  );

  Future<bool> _saveMessage(
    DatabaseExecutor db,
    String id,
    String room,
    String origin,
    PayloadKind kind,
    Uint8List body,
  ) async {
    final rowId = await db.insert('messages', {
      'id': id,
      'room': room,
      'unread': origin == self?.id ? 0 : 1,
      'created': DateTime.now().millisecondsSinceEpoch,
      'data': store.seal('message:$id:$room', {
        'origin': origin,
        'kind': kind.index,
        'body': encode64(body),
      }),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return rowId > 0;
  }

  Future<void> _queue(
    DatabaseExecutor db,
    Network net,
    Member recipient,
    PayloadKind kind,
    Uint8List content, {
    String? ref,
    Uint8List? envelopeId,
  }) async {
    final id = envelopeId ?? crypto.random(16);
    final cipher = crypto.encrypt(
      net,
      store.identity,
      Envelope(kind, self!.node, recipient.node, id, content),
      recipient,
    );
    await db.insert('outbox', {
      'id': hex(id),
      'dest': recipient.id,
      'ref': ref,
      'uploaded': 0,
      'packet': bytes([...recipient.node, ...id, ...cipher]),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> synchronize() async {
    _lastWifi = null;
    if (busy) return _requestSync();
    await _drain();
  }

  Future<void> _sync({String? triedPairing}) async {
    if (info == null) {
      throw const RadioException('Conecte o rádio para sincronizar.');
    }
    final status = await radio.info();
    info = status;
    if (_lastWifi == null ||
        DateTime.now().difference(_lastWifi!).inSeconds >=
            (radio.usingWifi ? 30 : 20)) {
      await _refreshWifi(status, triedPairing: triedPairing);
    }
    if (info == null) return;
    final configured = changingNetwork
        ? await _completeNetworkChange(status)
        : status;
    final net = network;
    if (net == null) return;
    if (!configured.storageReady) {
      throw const RadioException('Inicialize o LittleFS do rádio.');
    }
    final provisioning = !synced || configured.epoch != net.epoch;
    if (provisioning) {
      synced = false;
      if (net.epoch != configured.epoch && !configured.canProvision) {
        throw const RadioException(
          'Atualize o firmware do rádio para sincronizar a credencial pelo Bluetooth.',
        );
      }
      await radio.configure(net);
      if (store.profile['radioEpoch'] != net.epoch) {
        await store.db.transaction((txn) async {
          final ids = peers.map((m) => m.id).toList();
          await txn.delete(
            'outbox',
            where: ids.isEmpty
                ? null
                : 'dest NOT IN (${List.filled(ids.length, '?').join(',')})',
            whereArgs: ids.isEmpty ? null : ids,
          );
          await txn.update('outbox', {'uploaded': 0});
        });
        await store.save({'radioEpoch': net.epoch});
      }
      synced = true;
    }
    var received = 0;
    for (var index = 0; index < 4 && index < configured.inbox; index++) {
      final next = await radio.next();
      if (next == null) break;
      final id = hex(next.id);
      final saved = await store.db.transaction((txn) async {
        final existing = await txn.query(
          'pending',
          columns: ['id'],
          where: 'id=?',
          whereArgs: [id],
        );
        if (existing.isNotEmpty) return true;
        final count = Sqflite.firstIntValue(
          await txn.rawQuery('SELECT count(*) FROM pending'),
        )!;
        if (count >= maxPending) return false;
        await txn.insert('pending', {
          'id': id,
          'data': next.data,
          'created': DateTime.now().millisecondsSinceEpoch,
        });
        return true;
      });
      if (!saved) break;
      received++;
      await _processPending();
      notifyListeners();
      await radio.acknowledge(next.id);
    }
    if (received == 0) await _processPending();
    await _queueRoster();
    await _queueParticipantName();
    var slots = 24 - configured.outbox;
    final uploads = await store.db.query(
      'outbox',
      where: 'uploaded=0',
      orderBy: 'ref IS NOT NULL, rowid',
      limit: slots.clamp(0, 4),
    );
    for (final row in uploads) {
      if (slots-- <= 0) break;
      await radio.enqueue(row['packet'] as Uint8List);
      await store.db.update(
        'outbox',
        {'uploaded': 1},
        where: 'id=?',
        whereArgs: [row['id']],
      );
    }
    // Keep a small record of recent controls for replay after a key change.
    await store.db.rawDelete(
      'DELETE FROM outbox WHERE rowid IN (SELECT rowid FROM outbox '
      'WHERE ref IS NULL AND uploaded=1 ORDER BY rowid DESC LIMIT -1 OFFSET ?)',
      [retainedControls],
    );
    if (provisioning || uploads.isNotEmpty || received > 0) {
      info = await radio.info();
      if ((received > 0 && info!.inbox > 0) ||
          (uploads.length == 4 && info!.outbox < 24)) {
        _requestSync();
      }
    }
  }

  Future<void> _queueRoster() async {
    final net = network!;
    if (!administrator || store.profile['announced'] == net.roster.version) {
      return;
    }
    final queued = await store.db.transaction((txn) async {
      final old = await txn.query(
        'outbox',
        columns: ['id', 'packet'],
        where: 'ref IS NULL',
      );
      for (final row in old) {
        if ((row['packet'] as Uint8List)[25] == PayloadKind.roster.index + 1) {
          await txn.delete('outbox', where: 'id=?', whereArgs: [row['id']]);
        }
      }
      final recipients = peers;
      final count = Sqflite.firstIntValue(
        await txn.rawQuery('SELECT count(*) FROM outbox'),
      )!;
      if (count + recipients.length > maxOutbox) return false;
      for (final recipient in recipients) {
        final id = crypto.sodium.crypto.genericHash(
          message: bytes([
            ...utf8.encode('trama-roster-v1'),
            ...net.id,
            ...recipient.node,
            ...u32(net.roster.version),
          ]),
          outLen: 16,
        );
        await _queue(
          txn,
          net,
          recipient,
          PayloadKind.roster,
          net.roster.encoded,
          envelopeId: id,
        );
      }
      return true;
    });
    if (queued) await store.save({'announced': net.roster.version});
  }

  Future<void> _queueParticipantName() async {
    final revision = store.profile['nameRevision'] as int?;
    if (administrator ||
        revision == null ||
        revision == store.profile['nameQueuedRevision']) {
      return;
    }
    final net = network!;
    final me = self!;
    final change = ParticipantNameChange(revision, me.name);
    final id = crypto.sodium.crypto.genericHash(
      message: bytes([
        ...utf8.encode('trama-participant-name-v1'),
        ...net.id,
        ...me.signing,
        ...u32(revision),
      ]),
      outLen: 16,
    );
    final queued = await store.db.transaction((txn) async {
      await txn.delete(
        'outbox',
        where: 'ref IS NULL AND substr(packet, 26, 1) = ? AND id != ?',
        whereArgs: [
          bytes([PayloadKind.participantName.index + 1]),
          hex(id),
        ],
      );
      final count = Sqflite.firstIntValue(
        await txn.rawQuery('SELECT count(*) FROM outbox'),
      )!;
      if (count >= maxOutbox) return false;
      await _queue(
        txn,
        net,
        net.roster.admin,
        PayloadKind.participantName,
        change.encode(),
        envelopeId: id,
      );
      return true;
    });
    if (queued) await store.save({'nameQueuedRevision': revision});
  }

  Future<void> _applyParticipantName(Network net, Envelope envelope) async {
    if (!administrator) return;
    final participant = net.roster.members.singleWhere(
      (member) => same(member.node, envelope.origin),
    );
    if (participant.matches(net.roster.admin)) return;
    final change = ParticipantNameChange.decode(envelope.body);
    final peer = hex(participant.signing);
    final revisions = <String, dynamic>{
      ...?store.profile['peerNameRevisions'] as Map<String, dynamic>?,
    };
    if (change.revision <= (revisions[peer] as int? ?? 0)) return;
    revisions[peer] = change.revision;
    final changes = <String, dynamic>{'peerNameRevisions': revisions};
    if (participant.name != change.name) {
      final roster = crypto.renameParticipant(
        net,
        store.identity,
        participant,
        change.name,
      );
      changes['roster'] = encode64(roster.encoded);
    }
    await store.save(changes);
  }

  Future<void> _processPending() async {
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 7))
        .millisecondsSinceEpoch;
    await store.db.delete('pending', where: 'created<?', whereArgs: [cutoff]);
    final rows = (await store.db.query('pending')).toList();
    rows.sort((a, b) => _priority(a).compareTo(_priority(b)));
    for (final row in rows) {
      final net = network!;
      final me = self!;
      final content = row['data'] as Uint8List;
      if (same(content.sublist(2, 10), net.id) &&
          !net.roster.members.any(
            (m) => same(m.node, content.sublist(10, 18)),
          )) {
        continue;
      }
      try {
        final envelope = crypto.decrypt(net, store.identity, me.node, content);
        if (envelope.kind == PayloadKind.roster) {
          final roster = crypto.readRoster(
            net.id,
            envelope.body,
            trustedAdmin: net.roster.admin.signing,
          );
          if (same(envelope.origin, net.roster.admin.node) &&
              roster.version > net.roster.version &&
              roster.members.any(me.matches) &&
              net.roster.members.every((m) => roster.members.any(m.matches))) {
            await store.save({'roster': encode64(roster.encoded)});
          }
        } else if (envelope.kind == PayloadKind.participantName) {
          await _applyParticipantName(net, envelope);
        } else {
          final notification = await store.db.transaction((txn) async {
            final result = await _acceptPayload(txn, net, me, envelope);
            if (result.processed) {
              await txn.delete(
                'pending',
                where: 'id=?',
                whereArgs: [row['id']],
              );
            }
            return result.notification;
          });
          if (_background && notification != null) {
            unawaited(_platform('message', notification));
          }
          continue;
        }
      } on FormatException {
        // Invalid data is discarded without granting an application receipt.
      } on SodiumException {
        // Authentication or decryption failed.
      } on TypeError {
        // Malformed fields from a peer are discarded.
      }
      await store.db.delete('pending', where: 'id=?', whereArgs: [row['id']]);
    }
  }

  int _priority(Map<String, Object?> row) =>
      (row['data'] as Uint8List)[1] == PayloadKind.roster.index + 1 ? 0 : 1;

  static const _processed = (processed: true, notification: null);

  Future<({bool processed, Map<String, String>? notification})> _acceptPayload(
    DatabaseExecutor db,
    Network net,
    Member me,
    Envelope envelope,
  ) async {
    final id = hex(envelope.id);
    final origin = hex(envelope.origin);
    final sender = net.roster.members.singleWhere((m) => m.id == origin);
    if (envelope.kind == PayloadKind.receipt) {
      if (envelope.body.length != 16) return _processed;
      final original = hex(envelope.body);
      final rows = await db.query(
        'outbox',
        where: 'id=? AND dest=? AND ref IS NOT NULL',
        whereArgs: [original, origin],
      );
      if (rows.isEmpty) return _processed;
      await db.insert('receipts', {
        'id': original,
        'ref': rows.first['ref'],
        'dest': origin,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await db.delete('outbox', where: 'id=?', whereArgs: [original]);
      return _processed;
    }
    final value = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(envelope.body)) as Map,
    );
    final content = decode64(value['data'] as String);
    if (content.isEmpty ||
        (envelope.kind == PayloadKind.text && content.length > maxTextBytes)) {
      return _processed;
    }
    if (envelope.kind == PayloadKind.audio && !Voice.valid(content)) {
      return _processed;
    }
    if (envelope.kind == PayloadKind.photo && !await ChatPhoto.valid(content)) {
      return _processed;
    }
    final preview = switch (envelope.kind) {
      PayloadKind.text => utf8.decode(content),
      PayloadKind.audio => 'Mensagem de voz',
      PayloadKind.photo => 'Foto',
      _ => throw const FormatException('Tipo de mensagem incompatível.'),
    };
    var room = value['all'] == true ? allRoom : origin;
    Room? group;
    if (value['group'] != null) {
      final raw = Map<String, dynamic>.from(value['group'] as Map);
      final candidate = _room('', raw);
      final ids = candidate.members;
      if (ids.length < 3 ||
          ids.length > TramaCrypto.maxMembers ||
          ids.toSet().length != ids.length ||
          !ids.contains(me.id) ||
          !ids.contains(origin) ||
          ids.any((id) => !RegExp(r'^[0-9a-f]{16}$').hasMatch(id)) ||
          candidate.name.isEmpty ||
          utf8.encode(candidate.name).length > 48) {
        return _processed;
      }
      final canonical = _groupData(candidate);
      room = _groupId(canonical);
      group = (id: room, name: candidate.name, members: ids);
    }
    final receiptId = crypto.sodium.crypto.genericHash(
      message: bytes([
        ...utf8.encode('trama-receipt-v1'),
        ...me.node,
        ...envelope.id,
      ]),
      outLen: 16,
    );
    final receipt = await db.query(
      'outbox',
      columns: ['id'],
      where: 'id=?',
      whereArgs: [hex(receiptId)],
    );
    if (receipt.isEmpty) {
      final count = Sqflite.firstIntValue(
        await db.rawQuery('SELECT count(*) FROM outbox'),
      )!;
      if (count >= maxOutbox &&
          await db.rawDelete(
                'DELETE FROM outbox WHERE rowid=(SELECT min(rowid) FROM outbox WHERE ref IS NULL AND uploaded=1)',
              ) ==
              0) {
        return (processed: false, notification: null);
      }
      await _queue(
        db,
        net,
        sender,
        PayloadKind.receipt,
        envelope.id,
        envelopeId: receiptId,
      );
    }
    if (group != null) await _saveRoom(db, group);
    final inserted = await _saveMessage(
      db,
      id,
      room,
      origin,
      envelope.kind,
      content,
    );
    if (!inserted || origin == me.id) return _processed;
    final conversation = group?.name ?? (room == allRoom ? _allRoomName : null);
    return (
      processed: true,
      notification: {
        'id': id,
        'room': room,
        'sender': sender.name,
        'recipient': me.name,
        'body': preview,
        'group': ?conversation,
      },
    );
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _serviceTimeout?.cancel();
    radio.changed = null;
    radio.wifiChanged = null;
    unawaited(_platform('stop'));
    radio.disconnected = null;
    unawaited(radio.close());
    super.dispose();
  }
}
