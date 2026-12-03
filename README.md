# Votação Escolar de Dona Inês – PB

Aplicativo Flutter para votação presencial e offline em um tablet Android. O banco SQLite e os anexos ficam no armazenamento privado do aplicativo.

## Executar

Com o Flutter e o SDK Android instalados, execute:

```sh
flutter pub get
flutter run
flutter analyze
dart test
```

Para gerar um APK de teste, use `flutter build apk --debug`.

## Operar

1. Cadastre o administrador na primeira abertura. Na área **Administração**, cadastre os operadores e prepare o pleito.
2. Cadastre uma foto e o nome completo da candidatura. Para contagem ponderada, informe um segmento por linha, por exemplo `Responsáveis = 60,00` e `Servidores = 40,00`.
3. Abra o pleito. Na **Mesa**, use a lista em papel para conferir o comparecimento, escolha o segmento quando aplicável e digite a senha para liberar a urna. Aguarde **Voto registrado** para confirmar o comparecimento.
4. Depois de resolver qualquer liberação pendente, o administrador pode encerrar o pleito. Na área **Relatórios**, selecione um ou mais pleitos e salve ou compartilhe um PDF ou Excel.

Preserve a instalação e os dados do aplicativo no tablet durante o pleito. Os relatórios exportados contêm a apuração para arquivo e conferência.

## Conferência no tablet

Em modo avião, teste a retomada da liberação após encerrar o aplicativo, o registro com toque duplo e a abertura das duas exportações. Confira os totais com a lista em papel e compare a apuração do aplicativo com os arquivos exportados.

## Baixar o aplicativo

Abra a [release mais recente](https://github.com/pmdonaines/votacao-escolar/releases/latest) e escolha o APK compatível com o aparelho. Use `arm64-v8a` em tablets ARM de 64 bits, `armeabi-v7a` em tablets ARM de 32 bits e `x86_64` em emuladores dessa arquitetura. A versão 1.0.0 usa a chave de depuração do projeto.

## Testar a interface e gerar uma release

```sh
flutter test ui_test/interfaces_test.dart
flutter build apk --release --split-per-abi
```

Os APKs são gerados em `build/app/outputs/flutter-apk/`.
