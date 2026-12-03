import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:test/test.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:votacao_escolar/report_data.dart';
import 'package:votacao_escolar/store.dart';

void main() {
  test('permissões, retomada, voto único, ponderação e exportação', () async {
    sqfliteFfiInit();

    final directory = await Directory.systemTemp.createTemp('votacao-test-');
    final path = '${directory.path}/pleitos.sqlite';
    addTearDown(() => directory.delete(recursive: true));
    var store = await Store.open(databaseFactoryFfi, databasePath: path);
    addTearDown(() => store.db.close());
    await store.createUser(null, 'Admin', 'admin', 'senha-admin');
    final admin = (await store.login('admin', 'senha-admin'))['id'] as int;
    await store.createUser(admin, 'Mesa', 'mesa', 'senha-mesa');
    final mesa = (await store.login('mesa', 'senha-mesa'))['id'] as int;
    final photo = Uint8List(3 * 1024 * 1024)..last = 12;
    Future<int> create(
      String title,
      List<RowData> groups,
      bool weighted,
    ) async {
      await store.save(
        admin,
        null,
        {
          'title': title,
          'kind': 'Eleição escolar',
          'venue': 'Escola São José',
          'day': '2026-12-02',
          'weighted': weighted ? 1 : 0,
        },
        {'name': 'Candidata', 'photo': photo},
        groups,
      );
      return (await store.polls(admin)).first['id'] as int;
    }

    final weighted = await create('Ponderado', [
      {'name': 'A', 'weight': 6000},
      {'name': 'B', 'weight': 4000},
    ], true);
    final empty = await create('Simples', [
      {'name': 'Geral', 'weight': 10000},
    ], false);
    await expectLater(
      store.transition(mesa, weighted, close: false),
      throwsStateError,
    );
    await store.transition(admin, weighted, close: false);
    await expectLater(
      store.transition(admin, empty, close: false),
      throwsStateError,
    );
    final groups = await store.segments(mesa, weighted);
    final a = groups[0]['id'] as int, b = groups[1]['id'] as int;
    final active = await store.openPoll(mesa);
    expect((active!['photo'] as Uint8List).last, 12);
    final first = await store.release(mesa, a);
    expect(await store.results(mesa), isEmpty);
    await expectLater(
      store.transition(admin, weighted, close: true),
      throwsStateError,
    );
    await store.db.close();
    store = await Store.open(databaseFactoryFfi, databasePath: path);
    expect(await store.pending(mesa), first);
    final outcomes = await Future.wait([
      for (var i = 0; i < 2; i++)
        store.vote(first, true).then((_) => true, onError: (Object _) => false),
    ]);
    expect(outcomes.where((v) => v), hasLength(1));
    for (final (segment, vote) in [
      (a, true),
      (a, true),
      (a, false),
      (b, true),
      (b, false),
      (b, false),
      (b, false),
    ]) {
      await store.vote(await store.release(mesa, segment), vote);
    }
    await store.transition(admin, weighted, close: true);
    await store.transition(admin, empty, close: false);
    await store.transition(admin, empty, close: true);
    final results = await store.results(mesa);
    expect(results.first.status, 'Sem resultado');
    expect(results.last.percentage, 55);
    expect(results.last.yes, 4);
    expect(results.last.status, 'Aprovado');
    final book = Excel.decodeBytes(excelReport(results));
    expect(book.tables.keys, containsAll(['Resumo', 'Detalhamento']));
    expect(book['Resumo'].rows[2][7]?.value.toString(), '55');
    expect(String.fromCharCodes((await pdfReport(results)).take(4)), '%PDF');
    await store.deactivate(admin, mesa);
    await expectLater(store.results(mesa), throwsStateError);
  });

  test('empate, reprovação e segmento ausente', () {
    expect(
      PollResult(
        {'weighted': 0},
        [
          {'yes': 1, 'no': 1},
        ],
      ).status,
      'Empate',
    );
    expect(
      PollResult(
        {'weighted': 0},
        [
          {'yes': 1, 'no': 2},
        ],
      ).status,
      'Reprovado',
    );
    expect(
      PollResult(
        {'weighted': 1},
        [
          {'weight': 5000, 'yes': 2, 'no': 0},
          {'weight': 5000, 'yes': 0, 'no': 0},
        ],
      ).status,
      'Inconclusivo',
    );
  });
}
