part of 'main.dart';

ThemeData tramaTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xff5541c3),
    brightness: brightness,
    primary: dark ? const Color(0xffc9bcff) : const Color(0xff503ab4),
    onPrimary: dark ? const Color(0xff29176d) : Colors.white,
    surface: dark ? const Color(0xff19162a) : const Color(0xfffdfbff),
    surfaceContainerLow: dark
        ? const Color(0xff211d35)
        : const Color(0xfff3f0fa),
    secondaryContainer: dark
        ? const Color(0xff392c64)
        : const Color(0xffebe3ff),
    onSecondaryContainer: dark
        ? const Color(0xffeee7ff)
        : const Color(0xff291b54),
    tertiaryContainer: dark ? const Color(0xff20483f) : const Color(0xffd4f6eb),
    onTertiaryContainer: dark
        ? const Color(0xffbcf4e1)
        : const Color(0xff164c3f),
  );
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: colors.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      elevation: 0,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surface,
      elevation: 0,
      height: 68,
      indicatorColor: colors.secondaryContainer,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      elevation: 2,
      backgroundColor: colors.primary,
      foregroundColor: colors.onPrimary,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceContainerLow,
      border: OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.circular(18),
      ),
    ),
  );
}

class _BrandTitle extends StatelessWidget {
  const _BrandTitle();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Image.asset('assets/trama.png', width: 34, excludeFromSemantics: true),
        const SizedBox(width: 9),
        Flexible(
          child: FittedBox(
            alignment: Alignment.centerLeft,
            fit: BoxFit.scaleDown,
            child: Text(
              _appName,
              style: TextStyle(
                color: colors.onSurface,
                fontSize: 23,
                fontWeight: FontWeight.w800,
                letterSpacing: -.75,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RadioStatus extends StatelessWidget {
  const _RadioStatus({
    required this.connected,
    required this.reconnecting,
    required this.usingWifi,
    required this.open,
  });

  final bool connected;
  final bool reconnecting;
  final bool usingWifi;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (icon, label) = switch ((connected, reconnecting, usingWifi)) {
      (true, _, true) => (Icons.wifi_rounded, 'Wi-Fi'),
      (true, _, false) => (Icons.bluetooth_connected_rounded, 'Bluetooth'),
      (false, true, _) => (Icons.sync_rounded, 'Reconectando'),
      _ => (Icons.portable_wifi_off_rounded, 'Sem rádio'),
    };
    return TextButton.icon(
      onPressed: open,
      style: TextButton.styleFrom(
        backgroundColor: connected
            ? colors.tertiaryContainer
            : colors.surfaceContainerHigh,
        foregroundColor: connected
            ? colors.onTertiaryContainer
            : colors.onSurfaceVariant,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        minimumSize: const Size(0, 34),
        iconSize: 17,
      ),
      icon: Icon(icon),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

String _clock(DateTime date) =>
    '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
String _day(DateTime date, {bool compact = false}) {
  final now = DateTime.now();
  if (DateUtils.isSameDay(date, now)) return compact ? _clock(date) : 'Hoje';
  if (DateUtils.isSameDay(date, DateTime(now.year, now.month, now.day - 1))) {
    return 'Ontem';
  }
  final short =
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}';
  return now.year == date.year ? short : '$short/${date.year}';
}

class _Avatar extends StatelessWidget {
  const _Avatar(this.room, {this.radius = 25});
  final Room room;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (!isPrivate(room)) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: colors.secondaryContainer,
        foregroundColor: colors.onSecondaryContainer,
        child: Icon(
          room.id == allRoom ? Icons.hub_rounded : Icons.groups_rounded,
          size: radius * 1.1,
        ),
      );
    }
    final words = room.name.trim().split(RegExp(r'\s+'));
    final initials = [
      words.first,
      if (words.length > 1) words.last,
    ].map((word) => word.characters.take(1)).join().toUpperCase();
    const palette = [
      Color(0xff5550a1),
      Color(0xff286573),
      Color(0xff923d65),
      Color(0xff744494),
      Color(0xff985126),
    ];
    return CircleAvatar(
      radius: radius,
      backgroundColor:
          palette[room.id.codeUnits.fold<int>(0, (a, b) => a + b) %
              palette.length],
      child: Text(
        initials,
        style: TextStyle(
          color: Colors.white,
          fontSize: radius * .72,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _Delivery extends StatelessWidget {
  const _Delivery(this.message);
  final ChatMessage message;
  @override
  Widget build(BuildContext context) {
    final total = message.waiting + message.onRadio + message.delivered;
    final delivered = total > 0 && message.delivered == total;
    final label = total == 0
        ? 'Sem destino ativo'
        : delivered
        ? 'Entregue'
        : message.waiting == total
        ? 'Na fila'
        : total == 1
        ? 'No rádio'
        : '${message.delivered} de $total entregues';
    return Tooltip(
      message: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            total == 0
                ? Icons.error_outline
                : delivered
                ? Icons.done_all_rounded
                : message.waiting == total
                ? Icons.schedule_rounded
                : Icons.done_rounded,
            size: 17,
            color: delivered
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          if (total > 1 && !delivered)
            Text(
              ' ${message.delivered}/$total',
              style: Theme.of(context).textTheme.labelSmall,
            ),
        ],
      ),
    );
  }
}

void _openPrivate(BuildContext context, TramaController app, Member peer) {
  Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => _Chat(app, privateRoom(peer))),
  );
}

Future<Room?> _chooseParticipant(
  BuildContext context,
  TramaController app, {
  Room? room,
  bool allowGroup = false,
}) {
  final people = room == null ? app.peers : recipientsFor(room, app.peers);
  return showModalBottomSheet<Room>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .8,
    ),
    builder: (sheet) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 16, 14),
            child: Text(
              allowGroup ? 'Nova conversa' : 'Conversar em particular',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          if (allowGroup && people.length >= 2)
            ListTile(
              leading: const CircleAvatar(
                child: Icon(Icons.group_add_outlined),
              ),
              title: const Text('Novo grupo'),
              onTap: () =>
                  Navigator.pop(sheet, (id: '', name: '', members: <String>[])),
            ),
          for (final peer in people)
            ListTile(
              leading: _Avatar(privateRoom(peer), radius: 21),
              title: Text(peer.name),
              subtitle: Text(
                'Privada · ${peer.id.substring(0, 8).toUpperCase()}',
              ),
              trailing: const Icon(Icons.lock_outline_rounded, size: 18),
              onTap: () => Navigator.pop(sheet, privateRoom(peer)),
            ),
          if (people.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text('Nenhum participante ativo nesta conversa.'),
            ),
        ],
      ),
    ),
  );
}

class _Conversations extends StatefulWidget {
  const _Conversations(this.app, this.onChat, this.onSetup);
  final TramaController app;
  final ValueChanged<Room> onChat;
  final VoidCallback onSetup;
  @override
  State<_Conversations> createState() => _ConversationsState();
}

class _ConversationsState extends State<_Conversations> {
  int filter = 0;
  final search = TextEditingController();
  late Future<List<Conversation>> entries = widget.app.conversations();
  @override
  void didUpdateWidget(_Conversations oldWidget) {
    super.didUpdateWidget(oldWidget);
    entries = widget.app.conversations();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final c = Theme.of(context).colorScheme;
    final setup = app.network == null;
    if (setup || app.peers.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(34, 20, 34, 38),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/trama.png',
                width: 90,
                excludeFromSemantics: true,
              ),
              const SizedBox(height: 24),
              Text(
                setup ? 'Converse sem internet' : 'Convide alguém',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.6,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                setup
                    ? app.info == null
                          ? 'Conecte seu rádio. Depois, crie uma rede ou leia um convite por QR Code.'
                          : 'Seu rádio está conectado. Crie uma rede ou leia um convite por QR Code.'
                    : 'Compartilhe seu QR Code para começar uma conversa pela rede LoRa.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.5,
                  color: c.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: widget.onSetup,
                icon: Icon(
                  setup && app.info == null
                      ? Icons.bluetooth
                      : Icons.qr_code_rounded,
                ),
                label: Text(
                  setup && app.info == null ? 'Conectar rádio' : 'Abrir rede',
                ),
              ),
            ],
          ),
        ),
      );
    }
    const labels = ['Todas', 'Não lidas', 'Privadas', 'Grupos'];
    return FutureBuilder(
      future: entries,
      builder: (context, snapshot) {
        final query = search.text.trim().toLowerCase();
        final items = (snapshot.data ?? <Conversation>[]).where((item) {
          final last = item.last;
          if (!item.room.name.toLowerCase().contains(query) &&
              !(last != null &&
                  last.kind == PayloadKind.text &&
                  utf8.decode(last.body).toLowerCase().contains(query))) {
            return false;
          }
          return switch (filter) {
            1 => item.unread > 0,
            2 => isPrivate(item.room),
            3 => !isPrivate(item.room),
            _ => true,
          };
        }).toList();
        return ListView(
          padding: const EdgeInsets.only(bottom: 94),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: TextField(
                controller: search,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Buscar conversas',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(30),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Limpar busca',
                          onPressed: () => setState(search.clear),
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  for (int i = 0; i < labels.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: ChoiceChip(
                        label: Text(labels[i]),
                        selected: filter == i,
                        onSelected: (_) => setState(() => filter = i),
                        showCheckmark: false,
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        visualDensity: VisualDensity.compact,
                        backgroundColor: c.surfaceContainerLow,
                        selectedColor: c.secondaryContainer,
                        labelStyle: TextStyle(
                          fontWeight: filter == i
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: filter == i
                              ? c.onSecondaryContainer
                              : c.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (snapshot.hasError)
              const _Alert('Não foi possível carregar as conversas.')
            else if (items.isEmpty &&
                snapshot.connectionState == ConnectionState.done)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Center(
                  child: Text(
                    filter == 1 && query.isEmpty
                        ? 'Todas as conversas estão em dia.'
                        : 'Nenhuma conversa encontrada.',
                  ),
                ),
              ),
            for (final item in items)
              Card(
                margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                elevation: 0,
                color: item.unread > 0 ? c.surfaceContainerLow : c.surface,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: c.outlineVariant),
                ),
                child: _ConversationTile(
                  item,
                  app.self!.id,
                  () => widget.onChat(item.room),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _EmojiPicker extends StatelessWidget {
  const _EmojiPicker();

  static const _emojis = [
    '😀',
    '😊',
    '😂',
    '🤣',
    '😉',
    '😍',
    '🥰',
    '😎',
    '🤔',
    '😅',
    '🙃',
    '😮',
    '😢',
    '😭',
    '😡',
    '😴',
    '👍',
    '👎',
    '👋',
    '🙌',
    '👏',
    '🙏',
    '🤝',
    '💪',
    '❤️',
    '💚',
    '🎉',
    '🔥',
    '✨',
    '💯',
    '✅',
    '❌',
    '📍',
    '📻',
    '👀',
    '🆘',
  ];

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Center(
        child: Wrap(
          alignment: WrapAlignment.center,
          children: [
            for (final emoji in _emojis)
              TextButton(
                onPressed: () => Navigator.pop(context, emoji),
                style: TextButton.styleFrom(
                  minimumSize: const Size.square(48),
                  padding: EdgeInsets.zero,
                ),
                child: Text(emoji, style: const TextStyle(fontSize: 25)),
              ),
          ],
        ),
      ),
    ),
  );
}

class _PhotoThumbnail extends StatelessWidget {
  const _PhotoThumbnail(this.body, {this.maxSide = 160});
  final Uint8List body;
  final double maxSide;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxSide, maxHeight: maxSide),
      child: Image.memory(
        body,
        fit: BoxFit.contain,
        semanticLabel: 'Foto',
        errorBuilder: (_, _, _) => const Text('Foto indisponível'),
      ),
    ),
  );
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile(this.item, this.self, this.open);
  final Conversation item;
  final String self;
  final VoidCallback open;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final last = item.last;
    final room = item.room;
    final unread = item.unread > 0;
    final preview = last == null
        ? isPrivate(room)
              ? 'Conversa privada'
              : room.id == allRoom
              ? 'Mensagem para todos'
              : '${room.members.length} participantes'
        : switch (last.kind) {
            PayloadKind.text => utf8.decode(last.body).replaceAll('\n', ' '),
            PayloadKind.audio => 'Mensagem de voz',
            PayloadKind.photo => 'Foto',
            _ => '',
          };
    return ListTile(
      minVerticalPadding: 12,
      horizontalTitleGap: 14,
      leading: _Avatar(room),
      title: Text(
        room.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 17,
          fontWeight: unread ? FontWeight.w700 : FontWeight.w600,
        ),
      ),
      subtitle: Row(
        children: [
          if (last != null && last.origin == self) ...[
            _Delivery(last),
            const SizedBox(width: 4),
          ],
          if (last?.kind == PayloadKind.audio) ...[
            const Icon(Icons.mic_rounded, size: 16),
            const SizedBox(width: 3),
          ],
          if (last?.kind == PayloadKind.photo) ...[
            const Icon(Icons.photo_outlined, size: 16),
            const SizedBox(width: 3),
          ],
          if (last == null && isPrivate(room)) ...[
            const Icon(Icons.lock_outline, size: 14),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                color: unread ? colors.onSurface : colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
      trailing: last == null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  _day(last.time, compact: true),
                  style: TextStyle(
                    color: unread ? colors.primary : colors.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                if (unread) ...[
                  const SizedBox(height: 4),
                  Badge.count(
                    count: item.unread,
                    backgroundColor: colors.primary,
                    textColor: colors.onPrimary,
                  ),
                ],
              ],
            ),
      onTap: open,
    );
  }
}
