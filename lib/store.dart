import 'dart:math';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart';
import 'package:sqflite_common/sqlite_api.dart';

typedef RowData = Map<String, Object?>;

class Store {
  Store(this.db);
  final Database db;

  static Future<Store> open(
    DatabaseFactory factory, {
    String? databasePath,
  }) async => Store(
    await factory.openDatabase(
      databasePath ?? join(await factory.getDatabasesPath(), 'pleitos.sqlite'),
      options: OpenDatabaseOptions(
        version: 2,
        onUpgrade: (db, old, next) => createReceipts(db),
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          for (final sql in [
            'CREATE TABLE users(id INTEGER PRIMARY KEY, name TEXT NOT NULL, login TEXT UNIQUE NOT NULL, salt TEXT NOT NULL, hash TEXT NOT NULL, admin INTEGER NOT NULL, active INTEGER NOT NULL DEFAULT 1)',
            'CREATE TABLE polls(id INTEGER PRIMARY KEY, title TEXT NOT NULL, kind TEXT NOT NULL, venue TEXT NOT NULL, day TEXT NOT NULL, state INTEGER NOT NULL DEFAULT 0, weighted INTEGER NOT NULL)',
            'CREATE UNIQUE INDEX one_open ON polls(state) WHERE state = 1',
            'CREATE TABLE candidates(poll INTEGER PRIMARY KEY REFERENCES polls(id), name TEXT NOT NULL, plan TEXT NOT NULL)',
            'CREATE TABLE media(poll INTEGER NOT NULL REFERENCES candidates(poll) ON DELETE CASCADE, kind TEXT NOT NULL, part INTEGER NOT NULL, bytes BLOB NOT NULL, PRIMARY KEY(poll,kind,part))',
            'CREATE TABLE segments(id INTEGER PRIMARY KEY, poll INTEGER NOT NULL REFERENCES polls(id), name TEXT NOT NULL, weight INTEGER NOT NULL, yes INTEGER NOT NULL DEFAULT 0, no INTEGER NOT NULL DEFAULT 0, UNIQUE(poll,name))',
            'CREATE TABLE releases(id INTEGER PRIMARY KEY AUTOINCREMENT, single INTEGER UNIQUE NOT NULL DEFAULT 1 CHECK(single=1), segment INTEGER NOT NULL REFERENCES segments(id))',
            'CREATE TABLE history(id INTEGER PRIMARY KEY, poll INTEGER NOT NULL REFERENCES polls(id), actor INTEGER NOT NULL REFERENCES users(id), action TEXT NOT NULL, occurred TEXT NOT NULL)',
          ]) {
            await db.execute(sql);
          }
          await createReceipts(db);
        },
      ),
    ),
  );

  static Future<void> createReceipts(Database db) async {
    await db.execute(
      'CREATE TABLE receipts(release INTEGER PRIMARY KEY, command TEXT UNIQUE, segment INTEGER NOT NULL, poll INTEGER NOT NULL, status TEXT NOT NULL)',
    );
    await db.execute(
      "INSERT INTO receipts(release,segment,poll,status) SELECT r.id,r.segment,s.poll,'pending' FROM releases r JOIN segments s ON s.id=r.segment",
    );
  }

  Future<RowData?> lastReceipt(int poll) async => (await db.query(
    'receipts',
    columns: ['release', 'status'],
    where: 'poll=?',
    whereArgs: [poll],
    orderBy: 'release DESC',
    limit: 1,
  )).firstOrNull;

  Future<bool> needsAdmin() async =>
      (await db.query('users', limit: 1)).isEmpty;

  Future<String> digest(String password, String salt) async {
    final key =
        await Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: 600000,
          bits: 256,
        ).deriveKey(
          secretKey: SecretKey(utf8.encode(password)),
          nonce: base64Decode(salt),
        );
    return base64Encode(await key.extractBytes());
  }

  Future<RowData> login(String name, String password) async {
    final rows = await db.query(
      'users',
      where: 'login=? AND active=1',
      whereArgs: [name.trim().toLowerCase()],
    );
    if (rows.isEmpty) throw StateError('Credenciais inválidas.');
    final user = rows.single;
    final actual = await digest(password, user['salt'] as String);
    final expected = user['hash'] as String;
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ actual.codeUnitAt(i);
    }
    if (diff != 0) throw StateError('Credenciais inválidas.');
    return user;
  }

  Future<void> requireUser(
    DatabaseExecutor tx,
    int actor, {
    bool admin = false,
  }) async {
    final users = await tx.query(
      'users',
      where: 'id=? AND active=1',
      whereArgs: [actor],
    );
    if (users.isEmpty || (admin && users.single['admin'] != 1)) {
      throw StateError('Operação sem permissão.');
    }
  }

  Future<void> createUser(
    int? actor,
    String name,
    String login,
    String password,
  ) async {
    if (name.trim().isEmpty || login.trim().isEmpty || password.length < 8) {
      throw StateError(
        'Informe nome, login e senha com pelo menos 8 caracteres.',
      );
    }
    final random = Random.secure();
    final salt = base64Encode(List.generate(16, (_) => random.nextInt(256)));
    final hash = await digest(password, salt);
    await db.transaction((tx) async {
      if (actor == null) {
        if ((await tx.query('users', limit: 1)).isNotEmpty) {
          throw StateError('Administrador já cadastrado.');
        }
      } else {
        await requireUser(tx, actor, admin: true);
      }
      await tx.insert('users', {
        'name': name.trim(),
        'login': login.trim().toLowerCase(),
        'salt': salt,
        'hash': hash,
        'admin': actor == null ? 1 : 0,
      });
    });
  }

  Future<List<RowData>> operators(int actor) async {
    await requireUser(db, actor, admin: true);
    return db.query(
      'users',
      columns: ['id', 'name', 'login', 'active'],
      where: 'admin=0',
      orderBy: 'name',
    );
  }

  Future<void> deactivate(int actor, int id) => db.transaction((tx) async {
    await requireUser(tx, actor, admin: true);
    await tx.update(
      'users',
      {'active': 0},
      where: 'id=? AND admin=0',
      whereArgs: [id],
    );
  });

  Future<List<RowData>> polls(int actor) async {
    await requireUser(db, actor, admin: true);
    return db.query('polls', orderBy: 'day DESC, id DESC');
  }

  Future<RowData?> openPoll(int actor) async {
    await requireUser(db, actor);
    final list = await db.rawQuery(
      'SELECT p.*, c.name AS candidate FROM polls p JOIN candidates c ON c.poll=p.id WHERE p.state=1',
    );
    return list.isEmpty ? null : withMedia(list.single);
  }

  Future<List<RowData>> segments(int actor, int poll) async {
    await requireUser(db, actor);
    return db.query(
      'segments',
      columns: ['id', 'name', 'weight'],
      where: 'poll=?',
      whereArgs: [poll],
      orderBy: 'id',
    );
  }

  Future<RowData> draft(int actor, int id) async {
    await requireUser(db, actor, admin: true);
    return withMedia(
      (await db.rawQuery(
        'SELECT p.*, c.name AS candidate FROM polls p JOIN candidates c ON c.poll=p.id WHERE p.id=? AND p.state=0',
        [id],
      )).single,
    );
  }

  Future<RowData> withMedia(RowData row) async {
    final output = {...row};
    final parts = await db.query(
      'media',
      columns: ['part'],
      where: 'poll=? AND kind=?',
      whereArgs: [row['id'], 'photo'],
      orderBy: 'part',
    );
    final bytes = BytesBuilder(copy: false);
    for (final part in parts) {
      final chunk = await db.query(
        'media',
        columns: ['bytes'],
        where: 'poll=? AND kind=? AND part=?',
        whereArgs: [row['id'], 'photo', part['part']],
      );
      bytes.add(chunk.single['bytes'] as Uint8List);
    }
    output['photo'] = bytes.isEmpty ? null : bytes.takeBytes();
    return output;
  }

  Future<void> save(
    int actor,
    int? id,
    RowData poll,
    RowData candidate,
    List<RowData> segments,
  ) => db.transaction((tx) async {
    await requireUser(tx, actor, admin: true);
    final int key;
    if (id == null) {
      key = await tx.insert('polls', poll);
    } else {
      if (await tx.update(
            'polls',
            poll,
            where: 'id=? AND state=0',
            whereArgs: [id],
          ) !=
          1) {
        throw StateError('Pleito já foi aberto.');
      }
      key = id;
      await tx.update(
        'candidates',
        {'name': candidate['name']},
        where: 'poll=?',
        whereArgs: [key],
      );
      await tx.delete(
        'media',
        where: 'poll=? AND kind=?',
        whereArgs: [key, 'photo'],
      );
      await tx.delete('segments', where: 'poll=?', whereArgs: [key]);
    }

    if (id == null) {
      await tx.insert('candidates', {
        'poll': key,
        'name': candidate['name'],
        'plan': '', // Required by the original database schema.
      });
    }
    final bytes = candidate['photo'] as Uint8List?;
    if (bytes != null) {
      const chunk = 256 * 1024;
      for (var i = 0; i < bytes.length; i += chunk) {
        await tx.insert('media', {
          'poll': key,
          'kind': 'photo',
          'part': i ~/ chunk,
          'bytes': Uint8List.sublistView(
            bytes,
            i,
            min(i + chunk, bytes.length),
          ),
        });
      }
    }
    for (final segment in segments) {
      await tx.insert('segments', {...segment, 'poll': key});
    }
  });

  Future<void> transition(int actor, int id, {required bool close}) =>
      db.transaction((tx) async {
        await requireUser(tx, actor, admin: true);
        if (close && (await tx.query('releases')).isNotEmpty) {
          throw StateError('Resolva a liberação pendente na mesa.');
        }
        if (!close && (await tx.query('polls', where: 'state=1')).isNotEmpty) {
          throw StateError('Já existe um pleito aberto.');
        }
        final segments = await tx.query(
          'segments',
          where: 'poll=?',
          whereArgs: [id],
        );
        if (!close &&
            (segments.isEmpty ||
                segments.any((s) => (s['weight'] as int) <= 0) ||
                segments.fold(0, (n, s) => n + (s['weight'] as int)) !=
                    10000)) {
          throw StateError('Os pesos positivos devem somar 100%.');
        }
        if (await tx.update(
              'polls',
              {'state': close ? 2 : 1},
              where: 'id=? AND state=?',
              whereArgs: [id, close ? 1 : 0],
            ) !=
            1) {
          throw StateError('Situação do pleito mudou.');
        }
        await tx.insert('history', {
          'poll': id,
          'actor': actor,
          'action': close ? 'Encerramento' : 'Abertura',
          'occurred': DateTime.now().toUtc().toIso8601String(),
        });
      });

  Future<int?> pending(int actor) async {
    await requireUser(db, actor);
    return (await db.query('releases')).firstOrNull?['id'] as int?;
  }

  Future<int> release(int actor, int segment, {String? command}) =>
      db.transaction((tx) async {
        await requireUser(tx, actor);
        if (command != null) {
          final old = (await tx.query(
            'receipts',
            where: 'command=?',
            whereArgs: [command],
          )).firstOrNull;
          if (old != null) {
            if (old['segment'] != segment) {
              throw StateError('Comando de liberação divergente.');
            }
            return old['release'] as int;
          }
        }
        if ((await tx.rawQuery(
          'SELECT s.id FROM segments s JOIN polls p ON p.id=s.poll WHERE s.id=? AND p.state=1',
          [segment],
        )).isEmpty) {
          throw StateError('Selecione um segmento do pleito aberto.');
        }
        if ((await tx.query('releases')).isNotEmpty) {
          throw StateError('Já existe uma liberação pendente.');
        }
        final id = await tx.insert('releases', {'segment': segment});
        await tx.rawInsert(
          "INSERT INTO receipts(release,command,segment,poll,status) SELECT ?,?,id,poll,'pending' FROM segments WHERE id=?",
          [id, command, segment],
        );
        return id;
      });

  Future<void> cancel(int actor, int release) => db.transaction((tx) async {
    await requireUser(tx, actor);
    if ((await tx.update(
          'receipts',
          {'status': 'cancelled'},
          where: "release=? AND status='pending'",
          whereArgs: [release],
        )) !=
        1) {
      throw StateError('Liberação encerrada.');
    }
    await tx.delete('releases', where: 'id=?', whereArgs: [release]);
  });

  Future<void> vote(int release, bool approved) => db.transaction((tx) async {
    final rows = await tx.rawQuery(
      'SELECT r.segment FROM releases r JOIN segments s ON s.id=r.segment JOIN polls p ON p.id=s.poll WHERE r.id=? AND p.state=1',
      [release],
    );
    if (rows.isEmpty) throw StateError('Liberação encerrada.');
    final column = approved ? 'yes' : 'no';
    await tx.rawUpdate('UPDATE segments SET $column=$column+1 WHERE id=?', [
      rows.single['segment'],
    ]);
    await tx.update(
      'receipts',
      {'status': 'recorded'},
      where: 'release=?',
      whereArgs: [release],
    );
    await tx.delete('releases', where: 'id=?', whereArgs: [release]);
  });

  Future<List<PollResult>> results(int actor) => db.transaction((tx) async {
    await requireUser(tx, actor);
    final polls = await tx.rawQuery(
      'SELECT p.*, c.name AS candidate FROM polls p JOIN candidates c ON c.poll=p.id WHERE p.state=2 ORDER BY p.day DESC, p.id DESC',
    );
    return [
      for (final poll in polls)
        PollResult(
          poll,
          await tx.query(
            'segments',
            where: 'poll=?',
            whereArgs: [poll['id']],
            orderBy: 'id',
          ),
        ),
    ];
  });
}

class PollResult {
  PollResult(this.poll, this.segments);
  final RowData poll;
  final List<RowData> segments;
  int get yes => segments.fold(0, (n, s) => n + (s['yes'] as int));
  int get no => segments.fold(0, (n, s) => n + (s['no'] as int));
  bool get weighted => poll['weighted'] == 1;
  static int total(RowData s) => (s['yes'] as int) + (s['no'] as int);
  static double? contribution(RowData s) => total(s) == 0
      ? null
      : (s['weight'] as int) * (s['yes'] as int) / total(s) / 100;
  bool get missing => segments.any((s) => total(s) == 0);
  (BigInt, BigInt)? get ratio {
    if (weighted && missing || yes + no == 0) return null;
    if (!weighted) return (BigInt.from(yes), BigInt.from(yes + no));
    var n = BigInt.zero;
    var d = BigInt.one;
    for (final s in segments) {
      final divisor = BigInt.from(total(s)) * BigInt.from(10000);
      n =
          n * divisor +
          d * BigInt.from(s['weight'] as int) * BigInt.from(s['yes'] as int);
      d *= divisor;
      final gcd = n.gcd(d);
      n ~/= gcd;
      d ~/= gcd;
    }
    return (n, d);
  }

  double? get percentage {
    if (!weighted) return yes + no == 0 ? null : 100 * yes / (yes + no);
    if (missing) return null;
    return segments.fold<double>(0.0, (n, s) => n + contribution(s)!);
  }

  String get status {
    final exact = ratio;
    if (exact == null) return weighted ? 'Inconclusivo' : 'Sem resultado';
    final order = (exact.$1 * BigInt.from(2)).compareTo(exact.$2);
    return order == 0
        ? 'Empate'
        : order > 0
        ? 'Aprovado'
        : 'Reprovado';
  }
}
