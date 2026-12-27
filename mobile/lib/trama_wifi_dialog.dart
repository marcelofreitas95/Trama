import 'dart:convert';

import 'package:flutter/material.dart';

import 'trama_controller.dart';
import 'trama_radio.dart';

class WifiDialog extends StatefulWidget {
  const WifiDialog(this.app, {super.key});

  final TramaController app;

  @override
  State<WifiDialog> createState() => _WifiDialogState();
}

class _WifiDialogState extends State<WifiDialog> {
  final _ssid = TextEditingController();
  final _password = TextEditingController();
  WifiAccessPoint? _selected;
  List<WifiAccessPoint>? _networks;
  String? _problem;
  String? _progress;

  Future<void> _scan() async {
    setState(() {
      _problem = null;
      _networks = null;
      _progress = 'Buscando redes próximas ao rádio…';
    });
    final found = await widget.app.scanWifi();
    if (!mounted) return;
    setState(() {
      _progress = null;
      _networks = found;
      if (found == null) {
        _problem = widget.app.error ?? 'Aguarde o rádio e tente novamente.';
      } else if (found.isEmpty) {
        _problem = 'Nenhuma rede compatível encontrada. Digite o nome da rede.';
      }
    });
  }

  void _select(WifiAccessPoint network) {
    setState(() {
      _selected = network;
      _ssid.text = network.name;
      _password.clear();
      _networks = null;
      _problem = null;
    });
  }

  Future<void> _connect() async {
    final ssid = _selected?.ssid ?? utf8.encode(_ssid.text);
    final password = _password.text;
    if (_selected?.secured == true && password.isEmpty) {
      setState(() => _problem = 'Informe a senha da rede selecionada.');
      return;
    }
    setState(() {
      _problem = null;
      _networks = null;
      _progress = 'Aguardando a conexão do rádio…';
    });
    final result = await widget.app.configureWifi(ssid, password);
    if (!mounted) return;
    _password.clear();
    if (result?.attempt == WifiAttempt.success) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _progress = null;
      _problem = switch (result?.attempt) {
        WifiAttempt.failed =>
          'O rádio não se conectou. Confira a senha e o sinal da rede de 2,4 GHz.',
        WifiAttempt.storageError =>
          'O rádio se conectou, mas houve falha ao salvar a rede.',
        _ => widget.app.error ?? 'Aguarde o rádio e tente novamente.',
      };
    });
  }

  @override
  void dispose() {
    _ssid.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final working = _progress != null;
    return PopScope(
      canPop: !working,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Configurar Wi-Fi'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Segure o botão GPIO5 por um segundo para abrir a janela de 90 segundos.',
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: working ? null : _scan,
                icon: const Icon(Icons.wifi_find),
                label: const Text('Buscar redes de 2,4 GHz'),
              ),
              if (_networks case final networks? when networks.isNotEmpty)
                SizedBox(
                  height: (networks.length * 52.0).clamp(52.0, 156.0),
                  child: ListView.builder(
                    itemCount: networks.length,
                    itemExtent: 52,
                    padding: EdgeInsets.zero,
                    itemBuilder: (context, index) {
                      final network = networks[index];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          network.secured ? Icons.lock_outline : Icons.wifi,
                        ),
                        title: Text(
                          network.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => _select(network),
                      );
                    },
                  ),
                ),
              TextField(
                controller: _ssid,
                enabled: !working,
                onChanged: (_) => _selected = null,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Nome da rede (SSID)',
                ),
              ),
              TextField(
                controller: _password,
                enabled: !working,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Senha do Wi-Fi',
                  helperText: 'Deixe em branco para uma rede aberta.',
                ),
              ),
              if (_progress case final progress?) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(progress),
              ],
              if (_problem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    problem,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: working ? null : () => Navigator.of(context).pop(),
            child: const Text('Fechar'),
          ),
          FilledButton(
            onPressed: working ? null : _connect,
            child: const Text('Conectar'),
          ),
        ],
      ),
    );
  }
}
