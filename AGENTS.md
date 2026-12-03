# Orientações para contribuir

O aplicativo Flutter atende à votação presencial e offline em tablets Android. Mantenha as telas em português do Brasil e em orientação paisagem.

- A interface e o tema ficam em `lib/main.dart` e `lib/design.dart`. Os recursos visuais ficam em `assets/identidade/`.
- A persistência SQLite e as regras de autorização, liberação e voto ficam em `lib/store.dart`. Preserve a compatibilidade com pleitos cadastrados e a atomicidade do registro do voto.
- Antes de publicar alterações, execute `flutter analyze`, `dart test` e `flutter test ui_test/interfaces_test.dart`.
- Para distribuir, confira a versão em `pubspec.yaml`, gere os APKs por arquitetura com o comando do README e publique os binários como anexos da release.
