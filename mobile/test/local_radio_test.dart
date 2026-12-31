import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trama/local_radio.dart';
import 'package:trama/trama_radio.dart';

void main() {
  test('A potência LoRa só oferece os níveis informados pelo rádio', () {
    final fixed = LoRaPowerInfo.fromBytes(Uint8List.fromList([0, 1]));
    expect(fixed.active, LoRaPowerLevel.standard);
    expect(fixed.options, [LoRaPowerLevel.standard]);

    final adjustable = LoRaPowerInfo.fromBytes(Uint8List.fromList([2, 5]));
    expect(adjustable.active, LoRaPowerLevel.high);
    expect(adjustable.options, [LoRaPowerLevel.standard, LoRaPowerLevel.high]);
  });

  test('A potência ativa precisa ser um dos níveis disponíveis', () {
    for (final invalid in [
      [2],
      [3, 7],
      [1, 1],
      [1, 2],
      [0, 9],
    ]) {
      expect(
        () => LoRaPowerInfo.fromBytes(Uint8List.fromList(invalid)),
        throwsA(isA<RadioException>()),
      );
    }
  });

  late Directory dir;
  late SecurityContext context;
  late Uint8List record;
  final proof = List.generate(32, (i) => i);

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('trama-tls-test-');
    final result = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'ec',
      '-pkeyopt',
      'ec_paramgen_curve:prime256v1',
      '-nodes',
      '-days',
      '1',
      '-subj',
      '/CN=Trama',
      '-keyout',
      'key.pem',
      '-out',
      'cert.pem',
    ], workingDirectory: dir.path);
    expect(
      result.exitCode,
      0,
      reason: 'OpenSSL é necessário para o teste TLS.',
    );
    final der = await Process.run('openssl', [
      'x509',
      '-in',
      'cert.pem',
      '-outform',
      'DER',
      '-out',
      'cert.der',
    ], workingDirectory: dir.path);
    expect(der.exitCode, 0);
    final fingerprint = sha256
        .convert(await File('${dir.path}/cert.der').readAsBytes())
        .bytes;
    record = Uint8List.fromList([127, 0, 0, 1, ...fingerprint, ...proof]);
    context = SecurityContext()
      ..useCertificateChain('${dir.path}/cert.pem')
      ..usePrivateKey('${dir.path}/key.pem');
  });
  tearDownAll(() async => dir.delete(recursive: true));

  test('Uma troca de IP mantém o vínculo e o nome mDNS do rádio', () {
    final original = LocalPairing(record);
    final moved = original.at(InternetAddress('192.168.0.87'));
    expect(moved.host.address, '192.168.0.87');
    expect(moved.hostname, original.hostname);
    expect(moved.hostname, matches(r'^trama-[0-9a-f]{12}\.local$'));
    expect(moved.data.skip(4), original.data.skip(4));
    expect(original.host.address, '127.0.0.1');
  });

  test('Wi-Fi local aceita eventos e respostas TLS fragmentadas', () async {
    final server = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    addTearDown(server.close);
    final accepted = Completer<void>();
    server.listen((client) async {
      final input = <int>[];
      var authenticated = false;
      await for (final chunk in client) {
        input.addAll(chunk);
        if (!authenticated && input.length >= 32) {
          expect(input.take(32), proof);
          input.removeRange(0, 32);
          authenticated = true;
          client.add([1, 0, 1]);
        }
        if (authenticated && input.length >= 4) {
          expect(input, [2, 0, 7, 23]);
          client.add([0]);
          await client.flush();
          await Future<void>.delayed(const Duration(milliseconds: 15));
          client.add([0, 3, 0, 23, 0, 42]);
          accepted.complete();
          break;
        }
      }
      await client.close();
    });
    final connection = await LocalRadio.connect(
      LocalPairing(record),
      port: server.port,
    );
    addTearDown(connection.close);
    var events = 0;
    connection.changed = () => events++;
    expect(await connection.command([7, 23]), [23, 0, 42]);
    expect(events, 1);
    await accepted.future;
  });

  test(
    'Reinício do rádio interrompe o comando e avisa uma única vez',
    () async {
      final server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      addTearDown(server.close);
      server.listen((client) async {
        final input = <int>[];
        await for (final chunk in client) {
          input.addAll(chunk);
          if (input.length == proof.length) {
            expect(input, proof);
            client.add([1, 0, 1]);
          }
          if (input.length >= proof.length + 4) {
            client.destroy();
            return;
          }
        }
      });
      final radio = await LocalRadio.connect(
        LocalPairing(record),
        port: server.port,
      );
      addTearDown(radio.close);
      var disconnects = 0;
      radio.disconnected = () => disconnects++;
      await expectLater(
        radio.command([7, 23]),
        throwsA(isA<SocketException>()),
      );
      await expectLater(
        radio.command([7, 24]),
        throwsA(isA<SocketException>()),
      );
      radio.close();
      expect(disconnects, 1);
    },
  );

  test(
    'Wi-Fi recusa um certificado diferente do recebido no vínculo',
    () async {
      final server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      addTearDown(server.close);
      server.listen((client) => client.destroy(), onError: (Object _) {});
      final wrong = Uint8List.fromList(record);
      wrong[4] ^= 1;
      await expectLater(
        LocalRadio.connect(LocalPairing(wrong), port: server.port),
        throwsA(isA<HandshakeException>()),
      );
    },
  );
}
