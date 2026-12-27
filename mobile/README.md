# Trama para Android e iOS

Veja as instruções de [montagem, gravação e pareamento](../README.md). O app usa Flutter 3.41.6 e Dart 3.11.4. O Codec2 é compilado pelo hook Dart a partir de `native/codec2`.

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
flutter pub get --enforce-lockfile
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

`flutter test` executa os testes de criptografia. No Windows, disponibilize no `PATH` a DLL nativa do Libsodium de acordo com a arquitetura do Dart. O [código-fonte do Codec2](native/codec2/src) e o [texto da licença LGPL](native/codec2/COPYING) acompanham o projeto.
