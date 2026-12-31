import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'trama_controller.dart';
import 'trama_crypto.dart';
import 'trama_photo.dart';
import 'trama_radio.dart';
import 'trama_store.dart';
import 'trama_voice.dart';
import 'trama_wifi_dialog.dart';

part 'about_page.dart';
part 'conversation_widgets.dart';

const _appName = 'LoRaWhats';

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
    return MaterialApp(
      title: _appName,
      debugShowCheckedModeBanner: false,
      theme: tramaTheme(Brightness.light),
      darkTheme: tramaTheme(Brightness.dark),
      home: FutureBuilder(
        future: _opening,
        builder: (context, snapshot) {
          if (snapshot.hasData) return _Home(snapshot.data!);
          return Scaffold(
            appBar: AppBar(
              title: const _BrandTitle(),
              actions: const [_AboutButton()],
            ),
            body: Center(
              child: snapshot.hasError
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Não foi possível abrir o armazenamento do $_appName.',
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

  Future<void> _newChat() async {
    final result = await _chooseParticipant(context, app, allowGroup: true);
    if (!mounted || result == null) return;
    if (result.id.isEmpty) {
      final group = await Navigator.push<Room>(
        context,
        MaterialPageRoute(builder: (_) => _GroupForm(app)),
      );
      if (group != null && mounted) _chat(group);
    } else {
      _chat(result);
    }
  }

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
        title: const _BrandTitle(),
        actions: [
          _RadioStatus(
            connected: app.info != null,
            reconnecting: app.reconnecting,
            usingWifi: app.radio.usingWifi,
            open: () => setState(() => _page = 1),
          ),
          const _AboutButton(),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: SizedBox(
            height: 2,
            child: app.foregroundBusy ? const LinearProgressIndicator() : null,
          ),
        ),
      ),
      floatingActionButton: _page == 0 && app.peers.isNotEmpty
          ? FloatingActionButton(
              onPressed: _newChat,
              tooltip: 'Nova conversa',
              child: const Icon(Icons.add_comment_rounded),
            )
          : null,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (app.error case final error?) _Alert(error),
            Expanded(
              child: IndexedStack(
                index: _page,
                children: [
                  _Conversations(
                    app,
                    _chat,
                    () => setState(
                      () => _page = app.info == null && app.network == null
                          ? 1
                          : 2,
                    ),
                  ),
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
}

class _Heading extends StatelessWidget {
  const _Heading(this.title);
  final String title;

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
                SizedBox.square(
                  dimension: 38,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      icon,
                      size: 20,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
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

  Future<void> _restart() async {
    final confirmed = await _confirm(
      context,
      'Reiniciar rádio?',
      'A conexão vai cair por alguns segundos. O $_appName tentará reconectar ao rádio salvo.',
    );
    if (!mounted || !confirmed) return;
    final accepted = await widget.app.restartRadio();
    if (!mounted || accepted != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Reinicialização solicitada.')),
    );
  }

  Future<void> _editLoRaPower(Uint8List node) async {
    final power = await widget.app.readLoRaPower();
    if (!mounted || power == null) return;
    final level = await showDialog<LoRaPowerLevel>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Potência de transmissão LoRa'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final option in power.options)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(option.label),
                selected: option == power.active,
                trailing: option == power.active
                    ? const Icon(Icons.check)
                    : null,
                onTap: option == power.active
                    ? null
                    : () => Navigator.pop(context, option),
              ),
            if (power.options.length == 1)
              const Text('Este firmware disponibiliza apenas o nível padrão.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
    if (!mounted || level == null) return;
    final applied = await widget.app.setLoRaPower(level, node);
    if (!mounted || applied == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Potência LoRa salva: ${applied.active.label}.')),
    );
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
            icon: app.savedDevice == null
                ? Icons.bluetooth_searching
                : Icons.cell_tower,
            title: app.reconnecting
                ? 'Reconectando ao rádio salvo'
                : app.savedDevice == null
                ? 'Vincular rádio'
                : 'Rádio salvo',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.savedDevice == null
                      ? 'Ligue o rádio e busque pelo Bluetooth. Depois do primeiro vínculo, o $_appName usa o Wi-Fi quando disponível.'
                      : 'A reconexão prioriza o Wi-Fi local. Se o rádio estiver fora de alcance pela rede, o $_appName tenta o Bluetooth.',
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
              title: Text(device.name.isEmpty ? 'Rádio LoRa' : device.name),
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
                Row(
                  children: [
                    Icon(
                      app.radio.listening ? Icons.bolt : Icons.schedule,
                      size: 20,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        app.radio.usingWifi
                            ? 'Wi-Fi · Conexão local protegida'
                            : app.radio.listening
                            ? 'Bluetooth · Avisos de mensagem'
                            : 'Bluetooth · Sincronização periódica',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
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
                    OutlinedButton.icon(
                      onPressed: app.busy ? null : _restart,
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('Reiniciar rádio'),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          app.busy || !radio.radioReady || !radio.txEnabled
                          ? null
                          : () => _editLoRaPower(radio.node),
                      icon: const Icon(Icons.tune),
                      label: const Text('Potência de transmissão LoRa'),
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
                if (!app.radio.usingWifi &&
                    app.wifiInfo?.link == WifiLink.connected)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      radio!.supportsEvents
                          ? 'O celular ainda está usando Bluetooth. Verifique se os dois estão na mesma rede local e toque em Sincronizar para tentar o Wi-Fi agora.'
                          : 'Atualize o firmware do rádio para trocar mensagens pelo Wi-Fi.',
                    ),
                  ),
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

  Future<void> _editName(BuildContext context) async {
    final name = await _ask(
      context,
      'Nome do participante',
      'Seu nome',
      initial: app.participantName,
      action: 'Salvar',
      validate: (value) {
        try {
          normalizeParticipantName(value);
          return null;
        } on FormatException catch (error) {
          return error.message;
        }
      },
    );
    if (name != null && context.mounted) await app.name(name);
  }

  Future<bool> _ensureName(BuildContext context) async {
    if (app.participantName == null) await _editName(context);
    return context.mounted && app.self != null;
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
    final name = app.participantName;
    final canJoin = !app.busy && app.info != null;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const _Heading('Rede'),
        _Panel(
          icon: Icons.person_outline,
          title: 'Seu nome',
          child: Row(
            children: [
              Expanded(
                child: Text(name ?? 'Defina como você aparece na rede.'),
              ),
              TextButton.icon(
                onPressed: app.changingNetwork
                    ? null
                    : () => _editName(context),
                icon: const Icon(Icons.edit_outlined),
                label: Text(name == null ? 'Definir' : 'Editar'),
              ),
            ],
          ),
        ),
        if (app.changingNetwork)
          const _Alert(
            'Reconecte ou sincronize o rádio para concluir a alteração.',
          )
        else if (network == null)
          _Panel(
            icon: Icons.key_outlined,
            title: 'Entrar na rede',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.info == null
                      ? 'Conecte o rádio para criar uma rede ou aceitar um convite.'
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
                const SizedBox(height: 14),
                if (!app.synced)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 14),
                    child: Text(
                      'Conecte o rádio para sincronizar a credencial.',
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
              leading: _Avatar(privateRoom(member)),
              onTap: () => _openPrivate(context, app, member),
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
                  : const Icon(Icons.chat_bubble_outline_rounded),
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
  String action = 'Continuar',
  String? Function(String)? validate,
}) async {
  final form = GlobalKey<FormState>();
  var value = initial ?? '';
  return showDialog<String>(
    context: context,
    builder: (context) {
      void submit() {
        if (form.currentState!.validate()) Navigator.pop(context, value);
      }

      return AlertDialog(
        title: Text(title),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: initial,
            autofocus: true,
            onChanged: (text) => value = text,
            decoration: InputDecoration(labelText: label),
            validator: validate == null ? null : (_) => validate(value),
            onFieldSubmitted: (_) => submit(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(onPressed: submit, child: Text(action)),
        ],
      );
    },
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
            'A câmera está indisponível. Confira a permissão do $_appName.',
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
  final scroll = ScrollController();
  bool sending = false;
  late final Voice voice = Voice();
  Timer? _cutoff;
  bool _recording = false;
  bool _micBusy = false;
  bool _pickingPhoto = false;
  String? _playing;
  String? _problem;
  Uint8List? _draftAudio;
  Uint8List? _draftPhoto;
  TramaController get app => widget.app;
  Room get room => widget.room;

  Future<void> _chooseEmoji() async {
    final emoji = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => const _EmojiPicker(),
    );
    if (!mounted || emoji == null) return;
    final value = text.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    text.value = TextEditingValue(
      text: value.text.replaceRange(selection.start, selection.end, emoji),
      selection: TextSelection.collapsed(
        offset: selection.start + emoji.length,
      ),
    );
  }

  Future<void> _choosePhoto() async {
    setState(() {
      _pickingPhoto = true;
      _problem = null;
    });
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 320,
        maxHeight: 320,
        requestFullMetadata: false,
      );
      if (photo == null || !mounted) return;
      final thumbnail = await ChatPhoto.compress(await photo.readAsBytes());
      if (mounted) _draftPhoto = thumbnail;
    } on FormatException catch (error) {
      if (mounted) _problem = error.message;
    } on Exception {
      if (mounted) _problem = 'Não foi possível abrir a foto escolhida.';
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
    }
  }

  Future<void> _record() async {
    if (_micBusy) return;
    setState(() {
      _micBusy = true;
      _problem = null;
    });
    try {
      if (_recording) {
        _cutoff?.cancel();
        _draftAudio = await voice.finish();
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
    scroll.dispose();
    text.dispose();
    unawaited(voice.dispose());
    super.dispose();
  }

  Future<void> _send() async {
    if (sending) return;
    final value = text.text.trim();
    final photo = _draftPhoto;
    final audio = _draftAudio;
    if (photo == null && audio == null && value.isEmpty) return;
    final kind = photo != null
        ? PayloadKind.photo
        : audio != null
        ? PayloadKind.audio
        : PayloadKind.text;
    setState(() {
      sending = true;
      _problem = null;
    });
    final sent = await app.send(
      room,
      kind,
      photo ?? audio ?? bytes(utf8.encode(value)),
    );
    if (!mounted) return;
    setState(() {
      sending = false;
      if (sent == true) {
        if (photo != null) {
          _draftPhoto = null;
        } else if (audio != null) {
          _draftAudio = null;
        } else if (text.text.trim() == value) {
          text.clear();
        }
      } else {
        _problem = app.error ?? 'Não foi possível enviar. Tente novamente.';
      }
    });
    if (sent == true && scroll.hasClients) {
      scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _participants() async {
    final target = await _chooseParticipant(context, app, room: room);
    if (mounted && target != null) {
      Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => _Chat(app, target)),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) {
      final c = Theme.of(context).colorScheme;
      final private = isPrivate(room);
      final count = recipientsFor(room, app.peers).length;
      return Scaffold(
        backgroundColor: c.surfaceContainerLow,
        appBar: AppBar(
          titleSpacing: 0,
          title: InkWell(
            onTap: private ? null : _participants,
            child: Row(
              children: [
                _Avatar(room, radius: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        room.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Row(
                        children: [
                          if (private) ...[
                            Icon(
                              Icons.lock_outline_rounded,
                              size: 13,
                              color: c.onSurfaceVariant,
                            ),
                            const SizedBox(width: 3),
                          ],
                          Expanded(
                            child: Text(
                              private
                                  ? 'Conversa privada'
                                  : '${count + 1} participantes · Ver lista',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (!private)
              IconButton(
                tooltip: 'Conversar em particular',
                onPressed: _participants,
                icon: const Icon(Icons.person_outline_rounded),
              ),
            IconButton(
              tooltip: 'Sincronizar',
              onPressed: app.info == null ? null : app.synchronize,
              icon: const Icon(Icons.sync_rounded),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (_problem ?? app.error case final warning?) _Alert(warning),
              if (app.info == null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  color: c.surfaceContainerHigh,
                  child: const Text(
                    'Sem rádio. As mensagens ficam na fila até reconectar.',
                    textAlign: TextAlign.center,
                  ),
                ),
              Expanded(
                child: FutureBuilder(
                  future: app.history(room.id),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Center(
                        child: Text('O histórico está indisponível.'),
                      );
                    }
                    final messages = snapshot.data ?? <ChatMessage>[];
                    if (messages.isEmpty) {
                      return Center(
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                private
                                    ? Icons.lock_outline_rounded
                                    : Icons.forum_outlined,
                                color: c.primary,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                private
                                    ? 'Somente você e ${room.name} podem ler as mensagens desta conversa.'
                                    : 'Envie uma mensagem ao grupo. Para conversar em particular, toque no nome de alguém.',
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (snapshot.connectionState == ConnectionState.done) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted &&
                            ModalRoute.of(context)?.isCurrent == true &&
                            (!scroll.hasClients || scroll.offset < 80)) {
                          unawaited(
                            app.markRead(room.id, [
                              for (final m in messages) m.id,
                            ]),
                          );
                        }
                      });
                    }
                    return NotificationListener<ScrollEndNotification>(
                      onNotification: (notice) {
                        if (notice.metrics.pixels < 80) {
                          unawaited(
                            app.markRead(room.id, [
                              for (final m in messages) m.id,
                            ]),
                          );
                        }
                        return false;
                      },
                      child: ListView.builder(
                        controller: scroll,
                        reverse: true,
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final message = messages[index];
                          final first =
                              index + 1 == messages.length ||
                              !DateUtils.isSameDay(
                                messages[index + 1].time,
                                message.time,
                              );
                          return Column(
                            children: [
                              if (first)
                                Container(
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.surface,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Text(
                                    _day(message.time),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelMedium,
                                  ),
                                ),
                              _bubble(message),
                            ],
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
              if (count == 0)
                const _Alert('Esta conversa não tem destinatários ativos.')
              else
                _composer(c),
            ],
          ),
        ),
      );
    },
  );

  Widget _composer(ColorScheme c) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
    child: ValueListenableBuilder(
      valueListenable: text,
      builder: (context, value, _) {
        final audio = _draftAudio != null;
        final photo = _draftPhoto;
        final hasMessage =
            photo != null || audio || value.text.trim().isNotEmpty;
        final controlsDisabled = sending || _micBusy || _pickingPhoto;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Material(
                color: c.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(26),
                  side: BorderSide(color: c.outlineVariant),
                ),
                child: photo != null
                    ? Row(
                        children: [
                          IconButton(
                            onPressed: sending
                                ? null
                                : () => setState(() => _draftPhoto = null),
                            tooltip: 'Descartar foto',
                            icon: const Icon(Icons.delete_outline),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(0, 6, 10, 6),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: _PhotoThumbnail(photo, maxSide: 88),
                              ),
                            ),
                          ),
                        ],
                      )
                    : audio
                    ? Row(
                        children: [
                          IconButton(
                            onPressed: sending
                                ? null
                                : () => setState(() => _draftAudio = null),
                            tooltip: 'Descartar áudio',
                            icon: const Icon(Icons.delete_outline),
                          ),
                          const Expanded(
                            child: Text('Áudio pronto para enviar'),
                          ),
                        ],
                      )
                    : _recording
                    ? const Padding(
                        padding: EdgeInsets.all(15),
                        child: Text('Gravando · até 10 segundos'),
                      )
                    : TextField(
                        controller: text,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          filled: false,
                          border: InputBorder.none,
                          hintText: 'Mensagem',
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 13,
                          ),
                          prefixIcon: IconButton(
                            onPressed: controlsDisabled ? null : _chooseEmoji,
                            tooltip: 'Inserir emoji',
                            icon: const Icon(
                              Icons.sentiment_satisfied_alt_outlined,
                            ),
                          ),
                          suffixIcon: IconButton(
                            onPressed: controlsDisabled ? null : _choosePhoto,
                            tooltip: 'Escolher foto da galeria',
                            icon: const Icon(Icons.photo_outlined),
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 7),
            IconButton.filled(
              style: IconButton.styleFrom(
                minimumSize: const Size.square(50),
                backgroundColor: _recording ? c.error : c.primary,
              ),
              onPressed: controlsDisabled
                  ? null
                  : _recording
                  ? _record
                  : hasMessage
                  ? _send
                  : _record,
              tooltip: _recording
                  ? 'Encerrar gravação'
                  : _pickingPhoto
                  ? 'Preparando foto'
                  : photo != null
                  ? 'Enviar foto'
                  : audio
                  ? 'Enviar áudio'
                  : hasMessage
                  ? 'Enviar mensagem'
                  : 'Gravar áudio',
              icon: sending || _pickingPhoto
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      _recording
                          ? Icons.stop_rounded
                          : hasMessage
                          ? Icons.send_rounded
                          : Icons.mic_rounded,
                    ),
            ),
          ],
        );
      },
    ),
  );

  Widget _bubble(ChatMessage message) {
    final own = message.origin == app.self?.id;
    final c = Theme.of(context).colorScheme;
    final sender = app.peers.where((m) => m.id == message.origin).firstOrNull;
    const corner = Radius.circular(16);
    const tip = Radius.circular(4);
    return Align(
      alignment: own ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: (MediaQuery.sizeOf(context).width * .81).clamp(0, 580),
        ),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(12, 7, 12, 5),
        decoration: BoxDecoration(
          color: own ? c.secondaryContainer : c.surface,
          borderRadius: BorderRadius.only(
            topLeft: own ? corner : tip,
            topRight: own ? tip : corner,
            bottomLeft: corner,
            bottomRight: corner,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x14000000),
              offset: Offset(0, 1),
              blurRadius: 1.5,
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!own && !isPrivate(room))
              Semantics(
                button: true,
                label: 'Conversar em particular',
                child: GestureDetector(
                  onTap: sender == null
                      ? null
                      : () => _openPrivate(context, app, sender),
                  child: Padding(
                    padding: const EdgeInsets.only(
                      top: 3,
                      bottom: 6,
                      right: 16,
                    ),
                    child: Text(
                      sender?.name ?? 'Ex-participante',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: c.primary,
                      ),
                    ),
                  ),
                ),
              ),
            if (message.kind == PayloadKind.text)
              SelectableText(
                utf8.decode(message.body),
                style: const TextStyle(fontSize: 16, height: 1.3),
              )
            else if (message.kind == PayloadKind.photo)
              _PhotoThumbnail(message.body)
            else
              TextButton.icon(
                onPressed: _recording ? null : () => _play(message),
                icon: Icon(
                  _playing == message.id
                      ? Icons.stop_circle
                      : Icons.play_circle_fill,
                  size: 30,
                ),
                label: Text(
                  _playing == message.id ? 'Parar áudio' : 'Ouvir áudio',
                ),
              ),
            const SizedBox(height: 3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _clock(message.time),
                  style: TextStyle(color: c.onSurfaceVariant, fontSize: 11),
                ),
                if (own) ...[const SizedBox(width: 5), _Delivery(message)],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
