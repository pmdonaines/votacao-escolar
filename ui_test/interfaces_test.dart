import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:votacao_escolar/design.dart';
import 'package:votacao_escolar/main.dart';
import 'package:votacao_escolar/store.dart';

class DemoStore extends Fake implements Store {
  bool? voted;
  @override
  Future<bool> needsAdmin() async => false;
  @override
  Future<RowData> login(String name, String password) async => {
    'id': 1,
    'login': 'mesa',
    'admin': 1,
  };
  @override
  Future<RowData?> openPoll(int actor) async => {
    'id': 1,
    'title': 'Eleição escolar',
    'venue': 'Escola Horizonte',
    'candidate': 'Ana Martins',
    'weighted': 0,
    'photo': base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Zl1sAAAAASUVORK5CYII=',
    ),
  };
  @override
  Future<List<RowData>> segments(int actor, int poll) async => [
    {'id': 1, 'name': 'Geral'},
  ];
  @override
  Future<List<RowData>> polls(int actor) async => [];
  @override
  Future<List<RowData>> operators(int actor) async => [];
  @override
  Future<List<PollResult>> results(int actor) async => [];
  @override
  Future<int?> pending(int actor) async => null;
  @override
  Future<int> release(int actor, int segment) async => 1;
  @override
  Future<void> vote(int release, bool approved) async {
    voted = approved;
  }
}

void main() {
  for (final size in [const Size(1100, 700), const Size(700, 1100)]) {
    testWidgets('Telas em paisagem com janela ${size.width} × ${size.height}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = DemoStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: electionTheme(),
          builder: landscapeWindow,
          home: Election(openStore: () async => store),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(String text) async {
        final target = find.text(text).last;
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      expect(tester.getSize(find.byType(Scaffold)), const Size(1100, 700));
      await press('Entrar');
      await press('Administração');
      await press('Novo pleito');
      expect(find.text('Selecionar foto'), findsOneWidget);
      expect(find.textContaining('plano', findRichText: true), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await press('Novo operador');
      expect(find.text('Nome completo'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await press('Relatórios');
      expect(find.text('Apuração'), findsOneWidget);
      await press('Mesa');
      await press('Liberar urna');
      expect(find.text('Ana Martins'), findsOneWidget);
      expect(find.textContaining('plano', findRichText: true), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirmar voto'),
            )
            .onPressed,
        isNull,
      );
      await press('Aprovado');
      await press('Confirmar voto');
      expect(store.voted, true);
      expect(find.text('Voto registrado'), findsOneWidget);
    });
  }
}
