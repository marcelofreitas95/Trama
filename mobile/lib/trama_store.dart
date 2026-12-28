import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sodium_libs/sodium_libs.dart';
import 'package:sqflite/sqflite.dart';

import 'trama_crypto.dart';

final class TramaStore {
  TramaStore._(this.crypto, this.identity, this.db, this.profile);

  static const _keys = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  final TramaCrypto crypto;
  final Identity identity;
  final Database db;
  Map<String, dynamic> profile;
  static Future<TramaStore> open() async {
    final crypto = TramaCrypto(await SodiumInit.init());
    final sodium = crypto.sodium;
    final stored = await _keys.read(key: 'identity-v1');
    final Identity identity;
    if (stored == null) {
      identity = Identity.create(sodium);
      final signing = identity.signing.secretKey.extractBytes();
      final box = identity.box.secretKey.extractBytes();
      final local = identity.localKey.extractBytes();
      try {
        await _keys.write(
          key: 'identity-v1',
          value: jsonEncode([
            encode64(identity.signing.publicKey),
            encode64(signing),
            encode64(identity.box.publicKey),
            encode64(box),
            encode64(local),
          ]),
        );
      } finally {
        for (final key in [signing, box, local]) {
          key.fillRange(0, key.length, 0);
        }
      }
    } else {
      final values = (jsonDecode(stored) as List).cast<String>();
      SecureKey restore(String value) {
        final raw = decode64(value);
        try {
          return sodium.secureCopy(raw);
        } finally {
          raw.fillRange(0, raw.length, 0);
        }
      }

      identity = Identity(
        KeyPair(publicKey: decode64(values[0]), secretKey: restore(values[1])),
        KeyPair(publicKey: decode64(values[2]), secretKey: restore(values[3])),
        restore(values[4]),
      );
    }
    final settings = await _keys.read(key: 'profile-v1');
    final db = await openDatabase(
      '${await getDatabasesPath()}/trama-v1.sqlite',
      version: 2,
      onUpgrade: (db, from, _) async {
        if (from < 2) {
          await db.execute(
            'ALTER TABLE messages ADD COLUMN unread INTEGER NOT NULL DEFAULT 0',
          );
        }
      },
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE messages (id TEXT PRIMARY KEY, room TEXT NOT NULL, '
          'created INTEGER NOT NULL, data BLOB NOT NULL, unread INTEGER NOT NULL DEFAULT 0)',
        );
        await db.execute(
          'CREATE INDEX messages_room ON messages(room, created)',
        );
        await db.execute(
          'CREATE TABLE outbox (id TEXT PRIMARY KEY, ref TEXT, dest TEXT NOT NULL, '
          'uploaded INTEGER NOT NULL, packet BLOB NOT NULL)',
        );
        await db.execute('CREATE INDEX outbox_ref ON outbox(ref)');
        await db.execute(
          'CREATE TABLE pending (id TEXT PRIMARY KEY, data BLOB NOT NULL, created INTEGER NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE receipts (id TEXT PRIMARY KEY, ref TEXT NOT NULL, dest TEXT NOT NULL)',
        );
        await db.execute('CREATE INDEX receipts_ref ON receipts(ref)');
        await db.execute(
          'CREATE TABLE rooms (id TEXT PRIMARY KEY, data BLOB NOT NULL)',
        );
      },
    );
    return TramaStore._(
      crypto,
      identity,
      db,
      settings == null
          ? {}
          : Map<String, dynamic>.from(jsonDecode(settings) as Map),
    );
  }

  Future<void> save(Map<String, dynamic> changes) async {
    final updated = {...profile, ...changes};
    await _keys.write(key: 'profile-v1', value: jsonEncode(updated));
    profile = updated;
  }

  Member? get self {
    final node = profile['node'] as String?;
    final name = profile['name'] as String?;
    return node == null || name == null
        ? null
        : identity.member(decode64(node), name);
  }

  Network? get network {
    final credentials = profile['network'] as String?;
    if (credentials == null) return null;
    final raw = decode64(credentials);
    final id = raw.sublist(0, 8);
    return Network(
      id,
      read32(raw, 8),
      raw.sublist(12),
      crypto.readRoster(id, decode64(profile['roster'] as String)),
    );
  }

  Map<String, String> networkSettings(Network network) => {
    'network': encode64(network.credentials),
    'roster': encode64(network.roster.encoded),
  };

  Future<void> clearNetworkData() => db.transaction((txn) async {
    for (final table in [
      'outbox',
      'pending',
      'receipts',
      'messages',
      'rooms',
    ]) {
      await txn.delete(table);
    }
  });

  Uint8List seal(String context, Map<String, dynamic> value) {
    final box = crypto.sodium.crypto.aeadXChaCha20Poly1305IETF;
    final nonce = crypto.random(box.nonceBytes);
    return bytes([
      ...nonce,
      ...box.encrypt(
        message: bytes(utf8.encode(jsonEncode(value))),
        nonce: nonce,
        key: identity.localKey,
        additionalData: bytes(utf8.encode(context)),
      ),
    ]);
  }

  Map<String, dynamic> unseal(String context, Uint8List value) {
    final box = crypto.sodium.crypto.aeadXChaCha20Poly1305IETF;
    final decoded = box.decrypt(
      cipherText: Uint8List.sublistView(value, box.nonceBytes),
      nonce: Uint8List.sublistView(value, 0, box.nonceBytes),
      key: identity.localKey,
      additionalData: bytes(utf8.encode(context)),
    );
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(decoded)) as Map);
  }
}
