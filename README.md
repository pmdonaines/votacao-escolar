# Votação Escolar de Dona Inês – PB

Aplicativo Flutter para votação presencial e offline em dois dispositivos Android em paisagem. A urna guarda o banco SQLite e as fotos em seu armazenamento privado. O controle opera pela rede local.

## Executar

Com o Flutter e o SDK Android instalados, execute:

```sh
flutter pub get
flutter run
flutter analyze
dart test
```

Para gerar um APK de teste, use `flutter build apk --debug`.

## Preparar os dois aparelhos

1. Conecte ambos ao mesmo Wi-Fi ou ao ponto de acesso de um dos aparelhos. A rede deve permitir comunicação entre clientes. A internet é dispensável. Mantenha apenas uma rede local ativa na urna (Wi-Fi ou ponto de acesso) para que o QR aponte para a interface correta. Mantenha a urna em primeiro plano e os aparelhos carregados.
2. Escolha **Urna/Mesa** no aparelho do eleitor. Em uma instalação nova, cadastre o primeiro administrador ali. Uma atualização da v1.0.1 aproveita contas, pleitos, fotos e resultados existentes.
3. No segundo aparelho, escolha **Mesário/Administrador**, permita o uso da câmera, leia o QR da urna e entre com sua conta. O QR é renovado a cada cinco minutos enquanto a urna aguarda. O vínculo aceita um controle por vez.
4. Na administração remota, cadastre operadores e prepare o pleito com nome e foto da candidatura. Para contagem ponderada, informe um segmento por linha, como `Responsáveis = 60,00` e `Servidores = 40,00`. Abra o pleito.

## Operar e recuperar a conexão

- Confira o eleitor na lista em papel, escolha o segmento quando aplicável e toque em **Liberar urna** no controle. Marque o comparecimento quando o controle indicar **Voto registrado**. A escolha individual fica na urna e apenas incrementa o total do segmento.
- Se o Wi-Fi cair após a liberação, o eleitor pode terminar seu voto. O controle recupera o estado quando a conexão voltar. Com a urna reiniciada, leia o novo QR e retome ou cancele uma liberação pendente.
- Para trocar de controle, use **Sair** no aparelho pareado. Se ele estiver indisponível, use o cadeado **Substituir controle** na urna com credencial de administrador. Se o aplicativo do controle for encerrado ou o aparelho reiniciar, o vínculo continua na urna e também deve ser revogado pelo cadeado antes de ler o novo QR. Caso o endereço da rede mude, reinicie a urna na nova rede e faça o pareamento novamente.
- Depois de resolver qualquer liberação pendente, o administrador pode encerrar o pleito. Em **Relatórios**, consulte os pleitos encerrados e salve ou compartilhe a apuração em PDF ou Excel no controle.

## Conferência nos tablets

Antes de usar em um pleito, faça uma votação de teste com os dois aparelhos na rede local sem internet. Teste a leitura do QR, a abertura da cédula, a queda do Wi-Fi após a liberação, o reinício com liberação pendente e as exportações. Confira os totais com a lista em papel. Preserve a instalação e os dados da urna durante o pleito.

## Baixar o aplicativo

Abra a [release mais recente](https://github.com/pmdonaines/votacao-escolar/releases/latest) e escolha o APK compatível com o aparelho. Use `arm64-v8a` em tablets ARM de 64 bits, `armeabi-v7a` em tablets ARM de 32 bits e `x86_64` em emuladores dessa arquitetura. Enquanto não houver uma chave de distribuição configurada, os APKs são assinados com a chave de depuração do projeto.

## Testar a interface e gerar uma release

```sh
flutter test ui_test/interfaces_test.dart
flutter build apk --release --split-per-abi
```

Os APKs são gerados em `build/app/outputs/flutter-apk/`.
