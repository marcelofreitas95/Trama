# Trama para Android e iOS

Veja as instruções de [montagem, gravação e pareamento](../README.md). O app usa Flutter 3.41.6 e Dart 3.11.4. O Codec2 é compilado pelo hook Dart a partir de `native/codec2`.

## Conexão na versão 1.2.0+5

- **Vínculo inicial**. O celular pareado por BLE cifrado obtém o IPv4 do rádio, a impressão SHA-256 do certificado e um segredo específico do dispositivo. O rádio mantém sua identidade no NVS e o celular guarda o vínculo no armazenamento seguro. Atualizações de rádios antigos precisam de uma conexão BLE após a gravação para obter esses dados.
- **Uso normal**. O app abre uma conexão TLS com o ESP32 na porta TCP 49731. Se o IP salvo falhar, tenta resolver o nome `trama-<12 dígitos hexadecimais>.local` via mDNS. A validação do certificado continua obrigatória antes de enviar a credencial. O app encerra o BLE quando o Wi-Fi assume a conexão.
- **Eventos**. O envio inicia a sincronização imediatamente. O rádio avisa quando completa uma mensagem ou libera uma vaga de saída. O app também consulta o estado a cada 25 segundos para recuperar avisos perdidos, sem polling HTTP. Na retomada, sincroniza ou reconecta. O rádio encerra sessões ociosas após 75 segundos.
- **Sem rede local**. O celular tenta o rádio vinculado por BLE. O firmware 1.2.0 envia avisos pela característica de eventos, inclusive ao iniciar o canal Wi-Fi. Com firmware antigo ou sem assinatura de eventos, há consultas BLE a cada 2 segundos. A aba Rádio mostra qual canal está ativo.
- **Segundo plano**. O Android usa um serviço `connectedDevice` enquanto o app está ativo com o rádio conectado. Uma desconexão inicia uma janela de reconexão de dois minutos para o serviço. O sistema pode limitar o processo. O iOS permite eventos da central Bluetooth em certas condições e pode suspender o socket Wi-Fi. Não há servidor de push. A notificação local não expõe o texto. O recebimento após encerrar o aplicativo depende de reabri-lo e de haver espaço na fila do rádio.
- **Privacidade**. Cada mensagem privada tem um único destinatário escolhido entre os integrantes ativos. O envelope é cifrado com a chave do destinatário. Os demais rádios podem encaminhar o pacote e ver metadados de roteamento. A chave de enlace do grupo é distinta das chaves de conteúdo.

O protocolo local transmite uma prova de 32 bytes dentro de TLS, seguida de uma confirmação de um byte de valor 1 com prefixo de tamanho. Depois, cada requisição e resposta começa pelo tamanho em dois bytes little-endian, com até 1024 bytes de conteúdo. Tamanho zero indica evento, sem texto nem identidade do remetente. Os comandos de leitura e escrita usam o mesmo formato do BLE. O comando 14 só é aceito no canal BLE vinculado.

## Android no Windows

Com Flutter, Android SDK e Android NDK instalados, coloque a pasta `mobile` em um caminho curto com caracteres ASCII, como `D:\Dev\trama\mobile`. Rode os comandos dentro dela.

```powershell
flutter pub get
./tool/prepare_android.ps1
flutter analyze
flutter build apk --release
```

O script prepara a biblioteca Libsodium e verifica o SHA-512 do pacote. O APK sai em `build/app/outputs/flutter-apk/app-release.apk`. O projeto usa a chave de desenvolvimento do Android SDK para essa compilação de teste.

## iOS no macOS

Use um Mac com Xcode e Flutter 3.41.6 configurados. Rode os comandos dentro de `mobile`. O Flutter integra os plugins ao projeto com Swift Package Manager.

```bash
flutter config --enable-swift-package-manager
flutter pub get
dart tool/prepare_ios.dart
flutter build ios --simulator --debug
```

O app para o simulador fica em `build/ios/iphonesimulator/Runner.app`.

Para instalar no iPhone, abra `ios/Runner.xcworkspace` no Xcode. Em **Signing & Capabilities** do target `Runner`, selecione sua equipe e use um identificador disponível nela. Mantenha o entitlement do Keychain, selecione o iPhone e clique em **Run**. Use a SuperMini física para testar o pareamento e a configuração de Wi-Fi por Bluetooth.

Para gerar um IPA para TestFlight, use uma equipe inscrita no Apple Developer Program e o identificador cadastrado para o app. Com a assinatura configurada no Xcode, rode `flutter build ipa --release`. O IPA fica em `build/ios/ipa/` e o arquivo do Xcode em `build/ios/archive/`.

## iOS pelo Codemagic

Conecte o repositório do Trama ao Codemagic e selecione a configuração YAML da [raiz do projeto](../codemagic.yaml). Os dois workflows usam um Mac M2 com Flutter 3.41.6 e Xcode 26.6.

1. Execute `validate`. O workflow roda a análise e os testes Flutter e disponibiliza `Trama-iOS-simulador.zip`. No Mac, extraia o ZIP e arraste `Runner.app` para o simulador aberto.
2. Para instalar num iPhone registrado, cadastre `app.trama.trama` na sua equipe Apple Developer. Em **Code signing identities** do Codemagic, adicione o certificado Apple Development com chave privada e o perfil iOS App Development do Trama com o iPhone incluído.
3. Execute `ios-development` e baixe o `.ipa` nos artefatos da build. Instale a IPA pelo Xcode ou Apple Configurator e teste o pareamento e a configuração de Wi-Fi com a SuperMini física.

## Testes e licenças

`flutter test` executa os testes de criptografia, roteamento privado e protocolo local. O teste TLS requer o executável `openssl` no PATH para criar um certificado temporário. No Windows, configure `TRAMA_LIBSODIUM` com o caminho da DLL nativa do Libsodium de acordo com a arquitetura do Dart. O [código-fonte do Codec2](native/codec2/src) e o [texto da licença LGPL](native/codec2/COPYING) acompanham o projeto.

Para reproduzir os ícones Android e iOS e a marca do app, execute `python tool/marca.py` com Pillow instalado.
