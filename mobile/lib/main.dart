import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'trama_controller.dart';
import 'trama_crypto.dart';
import 'trama_radio.dart';
import 'trama_store.dart';
import 'trama_voice.dart';
import 'trama_wifi_dialog.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TramaApp());
}

class TramaApp extends StatefulWidget {
  const TramaApp({super.key});

  @override
  State<TramaApp> createState() => _TramaAppState();
}

class _TramaAppState extends State<TramaApp> {
  late Future<TramaController> _opening = _open();
  TramaController? _controller;

  Future<TramaController> _open() async {
    await Voice.cleanCache();
    return _controller = TramaController(await TramaStore.open());
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff176252),
      surface: const Color(0xfff7f8f3),
    );
    return MaterialApp(
      title: 'Trama',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: colors,
        appBarTheme: AppBarTheme(
          backgroundColor: colors.surface,
          surfaceTintColor: Colors.transparent,
          titleTextStyle: TextStyle(
            color: colors.onSurface,
            fontSize: 23,
            fontWeight: FontWeight.w700,
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
      home: FutureBuilder(
        future: _opening,
        builder: (context, snapshot) {
          if (snapshot.hasData) return _Home(snapshot.data!);
          return Scaffold(
            appBar: AppBar(title: const Text('Trama')),
            body: Center(
              child: snapshot.hasError
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Não foi possível abrir o armazenamento do Trama.',
                        ),
                        TextButton(
                          onPressed: () => setState(() => _opening = _open()),
                          child: const Text('Tentar novamente'),
                        ),
                      ],
                    )
                  : const CircularProgressIndicator(),
            ),
          );
        },
      ),
    );
  }
}

class _Home extends StatefulWidget {
  const _Home(this.app);
  final TramaController app;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  int _page = 0;
  TramaController get app => widget.app;

  void _chat(Room room) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => _Chat(app, room)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: const Text('Trama'),
        actions: [
          Semantics(
            label: app.info == null
                ? 'Bluetooth desconectado'
                : 'Bluetooth conectado',
            child: IconButton(
              onPressed: () => setState(() => _page = 1),
              icon: Icon(
                app.info == null
                    ? Icons.bluetooth_disabled
                    : Icons.bluetooth_connected,
              ),
              tooltip: 'Abrir rádio',
            ),
          ),
          const SizedBox(width: 12),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(3),
          child: SizedBox(
            height: 3,
            child: app.busy ? const LinearProgressIndicator() : null,
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (app.error case final error?) _Alert(error),
            Expanded(
              child: IndexedStack(
                index: _page,
                children: [
                  _conversations(),
                  _RadioPage(app),
                  _NetworkPage(app),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _page,
        onDestinationSelected: (index) => setState(() => _page = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline),
            selectedIcon: Icon(Icons.chat_bubble),
            label: 'Conversas',
          ),
          NavigationDestination(
            icon: Icon(Icons.cell_tower_outlined),
            selectedIcon: Icon(Icons.cell_tower),
            label: 'Rádio',
          ),
          NavigationDestination(
            icon: Icon(Icons.hub_outlined),
            selectedIcon: Icon(Icons.hub),
            label: 'Rede',
          ),
        ],
      ),
    ),
  );

  Widget _conversations() => FutureBuilder(
    future: app.network == null ? null : app.rooms(),
    builder: (context, snapshot) {
      final rooms = snapshot.data ?? [];
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 30),
        children: [
          _Heading(
            'Conversas',
            action: app.peers.length < 2 || app.busy
                ? null
                : IconButton.filledTonal(
                    tooltip: 'Novo grupo',
                    onPressed: () async {
                      final room = await Navigator.push<Room>(
                        context,
                        MaterialPageRoute(builder: (_) => _GroupForm(app)),
                      );
                      if (room != null && mounted) _chat(room);
                    },
                    icon: const Icon(Icons.group_add_outlined),
                  ),
          ),
          if (snapshot.hasError)
            const _Alert('Não foi possível carregar as conversas.'),
          if (rooms.isEmpty && !snapshot.hasError)
            _Panel(
              icon: Icons.forum_outlined,
              title: app.network == null
                  ? 'Configure sua rede'
                  : 'Convide alguém',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    app.network == null
                        ? 'Conecte seu rádio por Bluetooth para criar uma rede ou entrar por QR Code.'
                        : 'O primeiro convite libera a troca de mensagens offline entre os rádios.',
                  ),
                  const SizedBox(height: 14),
                  FilledButton.tonal(
                    onPressed: () => setState(
                      () => _page = app.info == null && app.network == null
                          ? 1
                          : 2,
                    ),
                    child: Text(
                      app.info == null && app.network == null
                          ? 'Abrir rádio'
                          : 'Abrir rede',
                    ),
                  ),
                ],
              ),
            ),
          for (final room in rooms)
            Card(
              margin: const EdgeInsets.only(bottom: 9),
              elevation: 0,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 4,
                ),
                leading: CircleAvatar(
                  child: Icon(
                    room.id == allRoom
                        ? Icons.campaign_outlined
                        : room.id.startsWith('g')
                        ? Icons.group_outlined
                        : Icons.person_outline,
                  ),
                ),
                title: Text(
                  room.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: room.members.length > 1
                    ? Text('${room.members.length} participantes destinatários')
                    : null,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _chat(room),
              ),
            ),
        ],
      );
    },
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, {this.action});
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        ?action,
      ],
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.icon, required this.title, required this.child});
  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 15),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    ),
  );
}

class _Alert extends StatelessWidget {
  const _Alert(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: Theme.of(context).colorScheme.errorContainer,
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
    ),
  );
}

class _RadioPage extends StatefulWidget {
  const _RadioPage(this.app);
  final TramaController app;

  @override
  State<_RadioPage> createState() => _RadioPageState();
}

class _RadioPageState extends State<_RadioPage> {
  final _nearby = <String, DiscoveredDevice>{};
  StreamSubscription<DiscoveredDevice>? _scan;
  Timer? _timeout;
  String? _problem;
  bool _searching = false;

  Future<void> _stop() async {
    _timeout?.cancel();
    final scan = _scan;
    _scan = null;
    await scan?.cancel();
    if (mounted) setState(() => _searching = false);
  }

  void _search() {
    setState(() {
      _nearby.clear();
      _problem = null;
      _searching = true;
    });
    _scan = widget.app.radio.scan().listen(
      (device) {
        if (mounted) setState(() => _nearby[device.id] = device);
      },
      onError: (Object error) {
        if (mounted) setState(() => _problem = error.toString());
        unawaited(_stop());
      },
    );
    _timeout = Timer(const Duration(seconds: 15), () => unawaited(_stop()));
  }

  Future<void> _connect(String device) async {
    await _stop();
    await widget.app.connect(device);
  }

  @override
  void dispose() {
    _timeout?.cancel();
    unawaited(_scan?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final radio = app.info;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const _Heading('Rádio'),
        if (radio == null)
          _Panel(
            icon: Icons.bluetooth_searching,
            title: 'Conectar por Bluetooth',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Ligue o rádio e selecione-o na busca. Confirme o pareamento se o celular pedir.',
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: app.busy
                          ? null
                          : _searching
                          ? _stop
                          : _search,
                      icon: Icon(_searching ? Icons.stop : Icons.search),
                      label: Text(_searching ? 'Parar busca' : 'Buscar rádios'),
                    ),
                    if (app.savedDevice case final device?)
                      OutlinedButton(
                        onPressed: app.busy ? null : () => _connect(device),
                        child: const Text('Reconectar'),
                      ),
                  ],
                ),
                if (_problem case final problem?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(problem),
                  ),
              ],
            ),
          ),
        if (radio == null)
          for (final device in _nearby.values)
            ListTile(
              leading: const Icon(Icons.cell_tower),
              title: Text(device.name.isEmpty ? 'Rádio Trama' : device.name),
              subtitle: Text('Bluetooth · ${device.rssi} dBm'),
              trailing: const Icon(Icons.chevron_right),
              enabled: !app.busy,
              onTap: () => _connect(device.id),
            ),
        if (radio != null)
          _Panel(
            icon: Icons.cell_tower,
            title: 'E220-900M${radio.model}S',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Nó ${hex(radio.node).toUpperCase()}'),
                Text(
                  'LoRa ${radio.radioReady ? 'inicializado' : 'indisponível'}',
                ),
                Text(
                  'Transmissão RF ${radio.txEnabled ? 'habilitada' : 'desabilitada'}',
                ),
                Text(
                  'LittleFS ${radio.storageReady ? 'disponível' : 'indisponível'}',
                ),
                Text(
                  'Fila no rádio · ${radio.inbox} recebidas · ${radio.outbox} a transmitir',
                ),
                Text(
                  'Credencial no rádio · ${radio.epoch == 0 ? 'pendente' : 'época ${radio.epoch}'}',
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: app.busy ? null : app.synchronize,
                      icon: const Icon(Icons.sync),
                      label: const Text('Sincronizar'),
                    ),
                    OutlinedButton(
                      onPressed: app.busy ? null : app.disconnect,
                      child: const Text('Desconectar'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (radio?.supportsWifi == true)
          _Panel(
            icon: Icons.wifi,
            title: 'Wi-Fi do rádio',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (app.wifiInfo?.link) {
                  WifiLink.off => 'Nenhuma rede Wi-Fi configurada',
                  WifiLink.connecting => 'Conectando à rede Wi-Fi',
                  WifiLink.connected => 'Conectado ao Wi-Fi',
                  WifiLink.disconnected => 'Rede salva · Wi-Fi desconectado',
                  null => 'Consultando o estado do Wi-Fi',
                }),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: app.busy
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          barrierDismissible: false,
                          builder: (_) => WifiDialog(app),
                        ),
                  icon: const Icon(Icons.settings_outlined),
                  label: Text(
                    app.wifiInfo?.saved == true
                        ? 'Alterar rede Wi-Fi'
                        : 'Configurar Wi-Fi',
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _NetworkPage extends StatelessWidget {
  const _NetworkPage(this.app);
  final TramaController app;

  Future<bool> _ensureName(BuildContext context) async {
    if (app.self != null) return true;
    final name = await _ask(context, 'Nome na rede', 'Seu nome');
    if (name == null || !context.mounted) return false;
    await app.name(name);
    return app.self != null;
  }

  Future<void> _join(BuildContext context) async {
    if (!await _ensureName(context) || !context.mounted) return;
    if (app.network != null || (app.info?.epoch ?? 0) != 0) {
      final confirmed = await _confirm(
        context,
        'Trocar de rede?',
        'A entrada na nova rede apaga as conversas locais e a fila de mensagens do seu rádio.',
      );
      if (!confirmed || !context.mounted) return;
    }
    final code = await _scanQr(context, 'Escanear QR de convite');
    if (code != null) await app.joinInvite(code);
  }

  Future<void> _offer(BuildContext context) async {
    final session = await app.offerInvite();
    if (session == null) return;
    try {
      if (!context.mounted) return;
      await _showQr(
        context,
        'QR de convite',
        session.offer.code,
        footer:
            'No outro celular, abra Rede → Escanear QR. Mantenha esta tela aberta e os dois celulares no mesmo Wi-Fi.',
      );
    } finally {
      await session.close();
    }
  }

  Future<void> _leave(BuildContext context) async {
    final confirmed = await _confirm(
      context,
      'Apagar a rede deste celular?',
      'Isso apaga as conversas locais e a credencial e a fila de mensagens do seu rádio.',
    );
    if (confirmed && context.mounted) await app.leaveNetwork();
  }

  @override
  Widget build(BuildContext context) {
    final network = app.network;
    final me = app.self;
    final canJoin = !app.busy && app.info != null;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const _Heading('Rede'),
        if (app.changingNetwork)
          const _Alert(
            'Reconecte ou sincronize o rádio para concluir a alteração.',
          )
        else if (network == null)
          _Panel(
            icon: Icons.key_outlined,
            title: me == null ? 'Sua identidade' : me.name,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.info == null
                      ? 'Conecte o rádio e escolha o nome que aparecerá para os participantes.'
                      : 'Crie uma rede ou escaneie o QR de convite de outra pessoa.',
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: !canJoin
                          ? null
                          : () async {
                              if (await _ensureName(context)) {
                                await app.createNetwork();
                              }
                            },
                      child: const Text('Criar rede'),
                    ),
                    OutlinedButton.icon(
                      onPressed: canJoin ? () => _join(context) : null,
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('Escanear QR'),
                    ),
                    if ((app.info?.epoch ?? 0) != 0)
                      TextButton(
                        onPressed: canJoin ? () => _leave(context) : null,
                        child: const Text('Apagar rede do rádio'),
                      ),
                  ],
                ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Convite de versão anterior'),
                  children: [
                    OutlinedButton(
                      onPressed: !canJoin
                          ? null
                          : () async {
                              if (!await _ensureName(context) ||
                                  !context.mounted) {
                                return;
                              }
                              final code = await app.requestCode();
                              if (code != null && context.mounted) {
                                await _showQr(
                                  context,
                                  'Pedido de entrada',
                                  code,
                                );
                              }
                            },
                      child: const Text('Mostrar pedido'),
                    ),
                    OutlinedButton(
                      onPressed:
                          app.busy || app.store.profile['challenge'] == null
                          ? null
                          : () async {
                              final fingerprint = await _ask(
                                context,
                                'Confirmar administrador',
                                'Código de 16 caracteres',
                              );
                              if (fingerprint == null || !context.mounted) {
                                return;
                              }
                              final code = await _scanQr(
                                context,
                                'Escanear convite',
                              );
                              if (code != null) {
                                await app.acceptInvite(code, fingerprint);
                              }
                            },
                      child: const Text('Receber convite'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (network != null) ...[
          _Panel(
            icon: Icons.verified_user_outlined,
            title: 'Rede de ${network.roster.admin.name}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${hex(network.id).substring(0, 8).toUpperCase()} · '
                  '${network.roster.members.length} de 8 participantes · época ${network.epoch}',
                ),
                Text('Seu nome: ${me!.name}'),
                const SizedBox(height: 14),
                if (!app.synced)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 14),
                    child: Text(
                      'Conecte o rádio por Bluetooth para sincronizar a credencial.',
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (app.administrator)
                      FilledButton.icon(
                        onPressed: app.busy ? null : () => _offer(context),
                        icon: const Icon(Icons.qr_code),
                        label: const Text('Mostrar QR de convite'),
                      )
                    else
                      FilledButton.tonalIcon(
                        onPressed: app.busy
                            ? null
                            : () async {
                                final code = await _scanQr(
                                  context,
                                  'Escanear nova credencial',
                                );
                                if (code != null) await app.acceptRekey(code);
                              },
                        icon: const Icon(Icons.key),
                        label: const Text('Atualizar chave da rede'),
                      ),
                    OutlinedButton.icon(
                      onPressed: canJoin ? () => _join(context) : null,
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('Escanear QR'),
                    ),
                    TextButton(
                      onPressed: canJoin ? () => _leave(context) : null,
                      child: Text(
                        app.administrator ? 'Excluir rede' : 'Sair da rede',
                      ),
                    ),
                  ],
                ),
                if (app.administrator)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Convite de versão anterior'),
                    children: [
                      OutlinedButton.icon(
                        onPressed: app.busy
                            ? null
                            : () async {
                                final request = await _scanQr(
                                  context,
                                  'Escanear pedido',
                                );
                                if (request == null || !context.mounted) return;
                                final scanned = app.crypto.readRequest;
                                String? name;
                                try {
                                  name = scanned(
                                    request,
                                    DateTime.now(),
                                  ).member.name;
                                } catch (_) {
                                  await app.invite(request);
                                  return;
                                }
                                if (!context.mounted) return;
                                final confirmed = await _confirm(
                                  context,
                                  'Convidar $name?',
                                  'Esse participante poderá usar a malha.',
                                );
                                if (!confirmed || !context.mounted) return;
                                final invite = await app.invite(request);
                                if (invite != null && context.mounted) {
                                  await _showQr(
                                    context,
                                    'Convite para $name',
                                    invite,
                                    footer:
                                        'Código do administrador ${app.crypto.adminCode(network.roster.admin)}',
                                  );
                                }
                              },
                        icon: const Icon(Icons.person_add_alt_outlined),
                        label: const Text('Escanear pedido'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          for (final member in app.peers)
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
              title: Text(member.name),
              subtitle: Text(
                member.matches(network.roster.admin)
                    ? 'Administrador'
                    : member.id.toUpperCase(),
              ),
              trailing: app.administrator
                  ? PopupMenuButton<String>(
                      enabled: !app.busy,
                      onSelected: (action) async {
                        if (action == 'key') {
                          await _showQr(
                            context,
                            'Nova credencial para ${member.name}',
                            app.rekeyCode(member),
                          );
                          return;
                        }
                        if (await _confirm(
                          context,
                          'Remover ${member.name}?',
                          'A chave da rede será trocada. Cada integrante restante precisará ler seu QR e sincronizar o rádio.',
                        )) {
                          await app.revoke(member);
                        }
                      },
                      itemBuilder: (_) => [
                        if (network.epoch > 1)
                          const PopupMenuItem(
                            value: 'key',
                            child: Text('Mostrar nova credencial'),
                          ),
                        const PopupMenuItem(
                          value: 'remove',
                          child: Text('Remover e trocar chave'),
                        ),
                      ],
                    )
                  : null,
            ),
        ],
      ],
    );
  }
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String detail,
) async =>
    (await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    )) ??
    false;

Future<String?> _ask(
  BuildContext context,
  String title,
  String label, {
  String? initial,
}) async {
  var value = initial ?? '';
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextFormField(
        initialValue: initial,
        autofocus: true,
        onChanged: (text) => value = text,
        decoration: InputDecoration(labelText: label),
        onFieldSubmitted: (_) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, value),
          child: const Text('Continuar'),
        ),
      ],
    ),
  );
}

Future<void> _showQr(
  BuildContext context,
  String title,
  String code, {
  String? footer,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (context) => Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 470),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                QrImageView(
                  data: code,
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.all(16),
                  semanticsLabel: title,
                  errorCorrectionLevel: QrErrorCorrectLevel.L,
                ),
                const SizedBox(height: 14),
                const Text(
                  'QR válido por até 15 minutos.',
                  textAlign: TextAlign.center,
                ),
                if (footer != null)
                  SelectableText(footer, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    ),
  ),
);

Future<String?> _scanQr(BuildContext context, String title) =>
    Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => _Scanner(title)),
    );

class _Scanner extends StatefulWidget {
  const _Scanner(this.title);
  final String title;

  @override
  State<_Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<_Scanner> {
  bool _done = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: MobileScanner(
      errorBuilder: (context, error) => const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'A câmera está indisponível. Confira a permissão do Trama.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
      onDetect: (capture) {
        if (_done) return;
        for (final barcode in capture.barcodes) {
          final raw = barcode.rawValue;
          if (raw == null || !raw.startsWith('trama:')) continue;
          _done = true;
          Navigator.pop(context, raw);
          break;
        }
      },
    ),
  );
}

class _GroupForm extends StatefulWidget {
  const _GroupForm(this.app);
  final TramaController app;

  @override
  State<_GroupForm> createState() => _GroupFormState();
}

class _GroupFormState extends State<_GroupForm> {
  final _name = TextEditingController();
  final _members = <Member>{};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.app,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('Novo grupo')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (widget.app.error case final error?) _Alert(error),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Nome do grupo'),
          ),
          const SizedBox(height: 14),
          for (final member in widget.app.peers)
            CheckboxListTile(
              title: Text(member.name),
              value: _members.any(member.matches),
              onChanged: (selected) => setState(() {
                if (selected == true) {
                  _members.add(member);
                } else {
                  _members.removeWhere(member.matches);
                }
              }),
            ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: widget.app.busy || _members.length < 2
                ? null
                : () async {
                    final room = await widget.app.createGroup(
                      _name.text,
                      _members.toList(),
                    );
                    if (room != null && context.mounted) {
                      Navigator.pop(context, room);
                    }
                  },
            child: const Text('Criar grupo'),
          ),
        ],
      ),
    ),
  );
}

class _Chat extends StatefulWidget {
  const _Chat(this.app, this.room);
  final TramaController app;
  final Room room;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  final text = TextEditingController();
  late final Voice voice = Voice();
  Timer? _cutoff;
  bool _recording = false;
  bool _micBusy = false;
  String? _playing;
  String? _problem;
  List<int>? _draft;
  TramaController get app => widget.app;
  Room get room => widget.room;

  Future<void> _record() async {
    if (_micBusy) return;
    setState(() {
      _micBusy = true;
      _problem = null;
    });
    try {
      if (_recording) {
        _cutoff?.cancel();
        _draft = await voice.finish();
        _recording = false;
      } else {
        await voice.start();
        _recording = true;
        _cutoff = Timer(Voice.duration, () => unawaited(_record()));
      }
    } on FormatException catch (error) {
      _recording = false;
      _problem = error.message;
    } catch (_) {
      _recording = false;
      _problem = 'Não foi possível gravar o áudio.';
    } finally {
      if (mounted) setState(() => _micBusy = false);
    }
  }

  Future<void> _play(ChatMessage message) async {
    if (_playing == message.id) {
      await voice.stopPlayback();
      return;
    }
    if (_playing != null) return;
    setState(() {
      _problem = null;
      _playing = message.id;
    });
    try {
      await voice.play(message.body);
    } catch (_) {
      _problem = 'Não foi possível reproduzir o áudio.';
    } finally {
      if (mounted) setState(() => _playing = null);
    }
  }

  @override
  void dispose() {
    _cutoff?.cancel();
    text.dispose();
    unawaited(voice.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: Text(room.name),
        actions: [
          IconButton(
            onPressed: app.busy || app.info == null ? null : app.synchronize,
            tooltip: 'Sincronizar',
            icon: const Icon(Icons.sync),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (app.error case final error?) _Alert(error),
            if (_problem case final problem?) _Alert(problem),
            if (app.busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: FutureBuilder(
                future: app.history(room.id),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(
                      child: Text('O histórico está indisponível.'),
                    );
                  }
                  final messages = snapshot.data ?? [];
                  if (messages.isEmpty) {
                    return const Center(child: Text('Ainda não há mensagens.'));
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    reverse: true,
                    itemCount: messages.length,
                    itemBuilder: (context, index) => _bubble(messages[index]),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
              child: _draft != null
                  ? Row(
                      children: [
                        const Expanded(child: Text('Áudio pronto para enviar')),
                        IconButton(
                          onPressed: () => setState(() => _draft = null),
                          tooltip: 'Descartar áudio',
                          icon: const Icon(Icons.close),
                        ),
                        IconButton.filled(
                          onPressed: app.busy
                              ? null
                              : () async {
                                  if (await app.send(
                                            room,
                                            PayloadKind.audio,
                                            bytes(_draft!),
                                          ) ==
                                          true &&
                                      mounted) {
                                    setState(() => _draft = null);
                                    if (app.info != null) {
                                      unawaited(app.synchronize());
                                    }
                                  }
                                },
                          tooltip: 'Enviar áudio',
                          icon: const Icon(Icons.send),
                        ),
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: _recording
                              ? const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: Text('Gravando · até 10 segundos'),
                                )
                              : TextField(
                                  controller: text,
                                  minLines: 1,
                                  maxLines: 4,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  decoration: const InputDecoration(
                                    hintText: 'Mensagem',
                                    isDense: true,
                                  ),
                                ),
                        ),
                        IconButton(
                          onPressed: _micBusy ? null : _record,
                          tooltip: _recording
                              ? 'Encerrar gravação'
                              : 'Gravar áudio',
                          icon: Icon(
                            _recording
                                ? Icons.stop_circle_outlined
                                : Icons.mic_none,
                          ),
                        ),
                        if (!_recording)
                          IconButton.filled(
                            onPressed: app.busy
                                ? null
                                : () async {
                                    final value = text.text.trim();
                                    if (value.isEmpty) return;
                                    if (await app.send(
                                          room,
                                          PayloadKind.text,
                                          bytes(utf8.encode(value)),
                                        ) ==
                                        true) {
                                      if (mounted &&
                                          text.text.trim() == value) {
                                        text.clear();
                                      }
                                      if (app.info != null) {
                                        unawaited(app.synchronize());
                                      }
                                    }
                                  },
                            tooltip: 'Enviar mensagem',
                            icon: const Icon(Icons.send),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _bubble(ChatMessage message) {
    final own = message.origin == app.self?.id;
    final colors = Theme.of(context).colorScheme;
    final total = message.waiting + message.onRadio + message.delivered;
    final status = total == 0
        ? 'Sem destino ativo'
        : total > 1
        ? '${message.delivered}/$total entregues'
        : message.delivered == 1
        ? 'Entregue'
        : message.onRadio == 1
        ? 'No rádio'
        : 'Na fila';
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(message.time),
      alwaysUse24HourFormat: true,
    );
    final name =
        app.peers
            .where((member) => member.id == message.origin)
            .firstOrNull
            ?.name ??
        'Participante';
    return Align(
      alignment: own ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: (MediaQuery.sizeOf(context).width * .82).clamp(0, 580),
        ),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(13, 8, 13, 8),
        decoration: BoxDecoration(
          color: own ? colors.primaryContainer : colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!own && room.id != message.origin)
              Text(
                name,
                style: TextStyle(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (message.kind == PayloadKind.text)
              SelectableText(utf8.decode(message.body))
            else
              TextButton.icon(
                onPressed: _recording ? null : () => _play(message),
                icon: Icon(
                  _playing == message.id ? Icons.stop : Icons.play_arrow,
                ),
                label: Text(
                  _playing == message.id ? 'Parar áudio' : 'Ouvir áudio',
                ),
              ),
            Text(
              own ? '$time · $status' : time,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }
}
