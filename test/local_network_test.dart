import 'dart:convert';
import 'dart:io';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';
import 'package:votacao_escolar/lan.dart';
import 'package:votacao_escolar/store.dart';

void main() {
  test('Seleção de rede prefere ponto de acesso e ignora dados móveis', () {
    LanInterface network(String name, List<String> addresses) => (
      name: name,
      addresses: [for (final value in addresses) InternetAddress(value)],
    );

    expect(
      pickLanAddress([
        network('rmnet_data0', ['10.20.30.40']),
        network('ap0', ['192.168.43.1']),
      ])?.address,
      '192.168.43.1',
    );
    expect(
      pickLanAddress([
        network('rmnet_data0', ['10.20.30.40']),
      ]),
      isNull,
    );
    expect(
      pickLanAddress([
        network('wlan0', ['169.254.10.2', '192.168.0.10']),
      ])?.address,
      '192.168.0.10',
    );
  });

  test('Migração do esquema 1 preserva contas, fotos, pleito encerrado, relatório e liberação pendente', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp('urna-migration-');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/pleitos.sqlite';
    var store = await Store.open(databaseFactoryFfi, databasePath: path);
    await store.createUser(null, 'Administrador', 'admin', 'senha-admin');
    await store.save(
      1,
      null,
      {
        'title': 'Pleito encerrado',
        'kind': 'Evento',
        'venue': 'Local',
        'day': '2026-11-30',
        'weighted': 0,
      },
      {'name': 'Candidatura encerrada', 'photo': base64Decode('BAUG')},
      [
        {'name': 'Geral', 'weight': 10000},
      ],
    );
    final closed = (await store.polls(1)).single['id'] as int;
    final closedSegment = (await store.segments(1, closed)).single['id'] as int;
    await store.transition(1, closed, close: false);
    await store.vote(await store.release(1, closedSegment), true);
    await store.transition(1, closed, close: true);

    await store.save(
      1,
      null,
      {
        'title': 'Legado',
        'kind': 'Evento',
        'venue': 'Local',
        'day': '2026-12-01',
        'weighted': 0,
      },
      {'name': 'Candidatura', 'photo': base64Decode('AQID')},
      [
        {'name': 'Geral', 'weight': 10000},
      ],
    );
    final open =
        (await store.polls(1))
                .firstWhere((poll) => poll['title'] == 'Legado')['id']
            as int;
    final openSegment = (await store.segments(1, open)).single['id'] as int;
    await store.transition(1, open, close: false);
    await store.vote(await store.release(1, openSegment), true);
    final pending = await store.release(1, openSegment);
    // Reproduce the persisted v1 layout, including a pre-existing release.
    await store.db.execute('DROP TABLE receipts');
    await store.db.setVersion(1);
    await store.db.close();
    store = await Store.open(databaseFactoryFfi, databasePath: path);
    addTearDown(store.db.close);
    expect((await store.login('admin', 'senha-admin'))['id'], 1);
    expect((await store.openPoll(1))!['photo'], [1, 2, 3]);
    expect(await store.lastReceipt(open), {
      'release': pending,
      'status': 'pending',
    });
    final preserved = (await store.results(1)).single;
    expect(preserved.poll['id'], closed);
    expect([preserved.yes, preserved.no], [1, 0]);
    await store.vote(pending, false);
    await store.transition(1, open, close: true);
    final results = await store.results(1);
    expect(results, hasLength(2));
    final oldResult = results.firstWhere((r) => r.poll['id'] == closed);
    final currentResult = results.firstWhere((r) => r.poll['id'] == open);
    expect([oldResult.yes, oldResult.no], [1, 0]);
    expect([currentResult.yes, currentResult.no], [1, 1]);
  });
  test(
    'Pareamento TLS, autorização, voto offline, repetição, retomada e apuração',
    () async {
      sqfliteFfiInit();
      final store = await Store.open(
        databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      addTearDown(store.db.close);
      await store.createUser(null, 'Admin', 'admin', 'senha-admin');
      Future<UrnHost> start() =>
          UrnHost.start(store, address: InternetAddress.loopbackIPv4);
      var urn = await start();
      addTearDown(() => urn.close());
      ControlLink client(Invite i) {
        final c = ControlLink(Invite.parse(i.code));
        addTearDown(c.close);
        return c;
      }

      final invite = urn.invite;
      final wrong = client(
        Invite(invite.host, invite.port, '0' * 64, invite.token),
      );
      await expectLater(wrong.pair('admin', 'senha-admin'), throwsStateError);
      final admin = client(invite);
      urn.expiry = DateTime.now().subtract(const Duration(seconds: 1));
      await expectLater(admin.pair('admin', 'senha-admin'), throwsStateError);
      urn.renew();
      final c = client(urn.invite);
      await expectLater(c.pair('admin', 'incorreta'), throwsStateError);
      await c.pair('admin', 'senha-admin');
      await expectLater(
        client(urn.invite).pair('admin', 'senha-admin'),
        throwsStateError,
      );
      final ws = await c.watch();
      expect(await ws.first, 'atualizar');
      await ws.close();
      await c.call('/operator', {
        'name': 'Mesário',
        'login': 'mesa',
        'password': 'senha-mesa',
      });
      await c.call('/save', {
        'poll': {
          'title': 'Pleito',
          'venue': 'Escola',
          'kind': 'Eleição escolar',
          'day': '2026-12-03',
          'weighted': 0,
        },
        'name': 'Ana',
        'photo': base64Encode([1, 2, 3]),
        'segments': [
          {'name': 'Geral', 'weight': 10000},
        ],
      });
      final poll = (await c.call('/admin'))['polls'][0]['id'];
      expect((await c.call('/draft', {'id': poll}))['row']['photo'], 'AQID');
      await c.call('/transition', {'id': poll, 'close': false});
      await c.call('/unlink');
      await expectLater(c.call('/state'), throwsStateError);
      final desk = client(urn.invite);
      await desk.pair('mesa', 'senha-mesa');
      await expectLater(desk.call('/admin'), throwsStateError);
      await expectLater(desk.call('/vote'), throwsStateError);
      final state = await desk.call('/state');
      expect(state['segments'][0].containsKey('yes'), false);
      expect(await desk.call('/reports'), isEmpty);
      final id = state['segments'][0]['id'];
      final command = {'segment': id, 'command': nonce()};
      await desk.call('/release', command);
      final release = urn.ballot!;
      final token = desk.token;
      desk.close();
      await urn.vote(release, true);
      final resumed = client(urn.invite)..token = token;
      expect((await resumed.call('/state'))['receipt']['status'], 'recorded');
      await resumed.call('/release', command);
      expect(urn.ballot, isNull);
      await resumed.call('/release', {'segment': id, 'command': nonce()});
      final pending = urn.ballot!;
      await urn.close();
      urn = await start();
      final controller = client(urn.invite);
      await controller.pair('admin', 'senha-admin');
      expect((await controller.call('/state'))['live'], isNull);
      await controller.call('/resume', {'id': pending});
      await controller.call('/cancel', {'id': pending});
      await expectLater(urn.vote(pending, true), throwsStateError);
      await controller.call('/release', {'segment': id, 'command': nonce()});
      final racing = urn.ballot!;
      Future<bool> accepted(Future<dynamic> op) async {
        try {
          await op;
          return true;
        } on StateError {
          return false;
        }
      }

      final decisions = await Future.wait([
        accepted(urn.vote(racing, false)),
        accepted(controller.call('/cancel', {'id': racing})),
      ]);
      expect(decisions.where((ok) => ok).length, 1);
      await controller.call('/transition', {'id': poll, 'close': true});
      final totals = (await controller.call('/reports'))[0]['segments'][0];
      expect([totals['yes'], totals['no']], [1, decisions.first ? 1 : 0]);

      final staleInvite = urn.invite;
      await urn.revoke('admin', 'senha-admin');
      expect(urn.invite.code, isNot(staleInvite.code));
      await expectLater(controller.call('/state'), throwsStateError);
      await expectLater(
        client(staleInvite).pair('admin', 'senha-admin'),
        throwsStateError,
      );
      final replacement = client(urn.invite);
      await replacement.pair('admin', 'senha-admin');
      expect((await replacement.call('/state'))['poll'], isNull);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
