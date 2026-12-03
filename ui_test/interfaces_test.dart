import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:votacao_escolar/design.dart';
import 'package:votacao_escolar/main.dart';
import 'package:votacao_escolar/store.dart';

class NewUrn extends Fake implements Store {
  @override
  Future<bool> needsAdmin() async => true;
}

void main() {
  for (final size in [const Size(1100, 700), const Size(700, 1100)]) {
    testWidgets(
      'Escolha de modo, primeiro administrador e cédula em ${size.width} × ${size.height}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var opened = 0;
        Widget app(Widget child) => MaterialApp(
          theme: electionTheme(),
          builder: landscapeWindow,
          home: child,
        );
        await tester.pumpWidget(
          app(
            Election(
              openStore: () async {
                opened++;
                return NewUrn();
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(opened, 0);
        expect(find.text('Mesário/Administrador'), findsOneWidget);
        expect(tester.getSize(find.byType(Scaffold)), const Size(1100, 700));
        await tester.tap(find.text('Iniciar urna'));
        await tester.pumpAndSettle();
        expect(opened, 1);
        expect(find.text('Cadastrar administrador da urna'), findsOneWidget);
        expect(find.text('Relatórios'), findsNothing);
        bool? voted;
        await tester.pumpWidget(
          app(
            Scaffold(
              body: content(
                Ballot(
                  poll: {
                    'title': 'Eleição escolar',
                    'venue': 'Escola Horizonte',
                    'candidate': 'Ana Martins',
                    'photo': base64Decode(
                      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Zl1sAAAAASUVORK5CYII=',
                    ),
                  },
                  busy: false,
                  onConfirm: (value) => voted = value,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Ana Martins'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Confirmar voto'),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.text('Aprovado'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirmar voto'));
        expect(voted, true);
        expect(find.text('Administração'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
