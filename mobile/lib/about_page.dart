part of 'main.dart';

class _AboutButton extends StatelessWidget {
  const _AboutButton();

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Sobre o $_appName',
    icon: const Icon(Icons.info_outline_rounded),
    onPressed: () => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const _AboutPage())),
  );
}

class _AboutPage extends StatelessWidget {
  const _AboutPage();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Sobre o $_appName')),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Créditos', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const SelectableText(
            'Desenvolvido por Marcelo Freitas - marcelofreitas95@gmail.com',
          ),
          const SizedBox(height: 28),
          Text('Licenças', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const _LicenseTile(
            title: 'Licença BSD de 3 cláusulas',
            subtitle: 'Código original do $_appName',
            asset: 'LICENSE',
          ),
          const _LicenseTile(
            title: 'Licença LGPL 2.1',
            subtitle: 'Codec2',
            asset: 'native/codec2/COPYING',
          ),
        ],
      ),
    ),
  );
}

class _LicenseTile extends StatelessWidget {
  const _LicenseTile({
    required this.title,
    required this.subtitle,
    required this.asset,
  });

  final String title;
  final String subtitle;
  final String asset;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(
            top: false,
            child: FutureBuilder<String>(
              future: DefaultAssetBundle.of(context).loadString(asset),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text('Não foi possível carregar a licença.'),
                  );
                }
                if (snapshot.data case final text?) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: SelectableText(text),
                  );
                }
                return const Center(child: CircularProgressIndicator());
              },
            ),
          ),
        ),
      ),
    ),
  );
}
