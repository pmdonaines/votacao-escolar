import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';

import 'store.dart';

String nonce() =>
    base64UrlEncode(List.generate(32, (_) => Random.secure().nextInt(256)));
typedef Json = Map<String, dynamic>;
typedef LanInterface = ({String name, List<InternetAddress> addresses});
List<RowData> rows(dynamic list) => List<RowData>.from(list as List);

bool _privateIPv4(InternetAddress address) {
  final parts = address.address.split('.').map(int.tryParse).toList();
  if (parts.length != 4 || parts.any((part) => part == null)) return false;
  final first = parts[0]!, second = parts[1]!;
  return first == 10 ||
      (first == 172 && second >= 16 && second <= 31) ||
      (first == 192 && second == 168);
}

int _networkRank(String name) {
  final value = name.toLowerCase();
  if (value.startsWith('wlan') ||
      value.startsWith('wifi') ||
      value.startsWith('swlan') ||
      value.startsWith('ap') ||
      value.startsWith('softap')) {
    return 0;
  }
  if (value.contains('rmnet') ||
      value.contains('clat') ||
      value.startsWith('ccmni') ||
      value.startsWith('pdp') ||
      value.startsWith('wwan') ||
      value.startsWith('radio')) {
    return 2;
  }
  return 1;
}

/// Escolhe um IPv4 local para o QR, priorizando Wi-Fi/ponto de acesso e
/// endereços privados. Interfaces de dados móveis são ignoradas.
InternetAddress? pickLanAddress(Iterable<LanInterface> networks) {
  final candidates = <({int score, InternetAddress address})>[];
  for (final network in networks) {
    final interfaceRank = _networkRank(network.name);
    if (interfaceRank > 1) continue;
    for (final address in network.addresses) {
      if (address.type != InternetAddressType.IPv4 || address.isLoopback) {
        continue;
      }
      final raw = address.address;
      if (raw == '0.0.0.0' || raw.startsWith('169.254.')) continue;
      candidates.add((
        score: interfaceRank * 2 + (_privateIPv4(address) ? 0 : 1),
        address: address,
      ));
    }
  }
  if (candidates.isEmpty) return null;
  candidates.sort((a, b) => a.score.compareTo(b.score));
  return candidates.first.address;
}

String encode(Object? data) => jsonEncode(
  data,
  toEncodable: (o) => throw FormatException('Dados inválidos.'),
);

(String, String, String) _certificate() {
  final pair = CryptoUtils.generateRSAKeyPair();
  final key = pair.privateKey as RSAPrivateKey;
  final csr = X509Utils.generateRsaCsrPem(
    {'CN': 'Urna escolar'},
    key,
    pair.publicKey as RSAPublicKey,
  );
  // A urna pode ficar ligada por vários dias; a confiança vem do fingerprint
  // exibido no QR, não de uma autoridade certificadora.
  final cert = X509Utils.generateSelfSignedCertificate(key, csr, 365);
  final der = base64Decode(
    const LineSplitter()
        .convert(cert)
        .where((s) => !s.startsWith('--'))
        .join()
        .trim(),
  );
  return (
    cert,
    CryptoUtils.encodeRSAPrivateKeyToPem(key),
    sha256.convert(der).toString(),
  );
}

class Invite {
  Invite(this.host, this.port, this.pin, this.token);
  final String host, pin, token;
  final int port;
  String get code => jsonEncode({
    'v': 1,
    'host': host,
    'port': port,
    'pin': pin,
    'token': token,
  });
  factory Invite.parse(String raw) {
    final j = jsonDecode(raw);
    if (j is! Map ||
        j['v'] != 1 ||
        InternetAddress.tryParse('${j['host']}')?.type !=
            InternetAddressType.IPv4 ||
        j['port'] is! int ||
        j['port'] < 1 ||
        j['port'] > 65535 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch('${j['pin']}') ||
        !RegExp(r'^[A-Za-z0-9_\-]{43}=$').hasMatch('${j['token']}')) {
      throw const FormatException('QR incompatível.');
    }
    return Invite(j['host'], j['port'], j['pin'], j['token']);
  }
}

class UrnHost {
  UrnHost._(this.store, this.server, this.pin, this.address);
  final Store store;
  final HttpServer server;
  final String pin, address;
  final changes = StreamController<void>.broadcast();
  String _invite = nonce();
  DateTime expiry = DateTime.now().add(const Duration(minutes: 5));
  String? _session;
  RowData? account, ballotPoll;
  int? ballot;
  WebSocket? _socket;
  bool closed = false;
  Future<void> _tail = Future.value();
  Invite get invite => Invite(address, server.port, pin, _invite);
  static Future<UrnHost> start(Store store, {InternetAddress? address}) async {
    var selected = address;
    if (selected == null) {
      final networks = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      selected = pickLanAddress([
        for (final network in networks)
          (name: network.name, addresses: network.addresses),
      ]);
    }
    if (selected == null) {
      throw StateError('Conecte a urna ao Wi-Fi ou ative o ponto de acesso.');
    }
    final cert = await Isolate.run(_certificate);
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(cert.$1))
      ..usePrivateKeyBytes(utf8.encode(cert.$2));
    final server = await HttpServer.bindSecure(selected, 0, context);
    final host = UrnHost._(store, server, cert.$3, selected.address);
    server.listen(host._handle);
    return host;
  }

  Future<T> serial<T>(Future<T> Function() fn) {
    final work = _tail.then((_) => fn());
    _tail = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }

  void notify() {
    if (closed) return;
    changes.add(null);
    _socket?.add('atualizar');
  }

  void renew() {
    _invite = nonce();
    expiry = DateTime.now().add(const Duration(minutes: 5));
    notify();
  }

  void _unlink() {
    _session = null;
    account = null;
    ballot = null;
    ballotPoll = null;
    _socket?.close();
    _socket = null;
    renew();
  }

  Future<void> revoke(String login, String password) => serial(() async {
    final u = await store.login(login, password);
    if (u['admin'] != 1) throw StateError('Informe a conta do administrador.');
    _unlink();
  });
  Future<void> vote(int id, bool choice) => serial(() async {
    if (id != ballot) throw StateError('Liberação encerrada.');
    await store.vote(id, choice);
    ballot = null;
    ballotPoll = null;
    notify();
  });

  Future<void> _handle(HttpRequest req) async {
    try {
      if (req.uri.path == '/events' &&
          WebSocketTransformer.isUpgradeRequest(req)) {
        await serial(() async {
          await _authorize(req);
          final socket = await WebSocketTransformer.upgrade(req);
          _socket?.close();
          _socket = socket;
          socket.pingInterval = const Duration(seconds: 5);
          socket.listen(
            (_) {},
            onError: (Object _) {},
            onDone: () {
              if (identical(_socket, socket)) _socket = null;
            },
          );
          socket.add('atualizar');
        });
        return;
      }
      if (req.method != 'POST') throw StateError('Método inválido.');
      if (req.uri.path != '/pair') await _authorize(req);
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in req.timeout(const Duration(seconds: 30))) {
        if (buffer.length + chunk.length > 30 * 1024 * 1024) {
          throw StateError('Arquivo muito grande.');
        }
        buffer.add(chunk);
      }
      final data = jsonDecode(utf8.decode(buffer.takeBytes())) as Json;
      final result = await serial(() async {
        if (closed) throw StateError('Sessão encerrada.');
        if (req.uri.path == '/pair') {
          if (account != null ||
              data['token'] != _invite ||
              DateTime.now().isAfter(expiry)) {
            throw StateError('Convite expirado ou utilizado.');
          }
          final u = await store.login(data['login'], data['password']);
          if (DateTime.now().isAfter(expiry) || data['token'] != _invite) {
            throw StateError('Convite expirado.');
          }
          account = {'id': u['id'], 'name': u['name'], 'admin': u['admin']};
          _session = nonce();
          notify();
          return {'session': _session, 'user': account};
        }
        final actor = await _authorize(req);
        return _command(req.uri.path, actor, data);
      });
      req.response.headers.contentType = ContentType.json;
      req.response.write(encode(result));
    } catch (e) {
      req.response.statusCode = e is _Unauthorized ? 401 : 400;
      req.response.write(
        jsonEncode({
          'error': e is StateError ? e.message : 'Solicitação inválida.',
        }),
      );
    } finally {
      await req.response.close();
    }
  }

  Future<int> _authorize(HttpRequest r) async {
    if (_session == null ||
        r.headers.value('Authorization') != 'Bearer $_session') {
      throw _Unauthorized();
    }
    final actor = account!['id'] as int;
    await store.requireUser(store.db, actor);
    return actor;
  }

  Future<dynamic> _command(String path, int actor, Json d) async {
    switch (path) {
      case '/state':
        final poll = (await store.db.rawQuery(
          'SELECT p.id,p.title,p.venue,p.weighted,c.name AS candidate FROM polls p JOIN candidates c ON c.poll=p.id WHERE p.state=1',
        )).firstOrNull;
        final id = poll?['id'] as int?;
        return {
          'poll': poll,
          'segments': id == null ? [] : await store.segments(actor, id),
          'receipt': id == null ? null : await store.lastReceipt(id),
          'live': ballot,
        };
      case '/release':
        final command = d['command'] as String;
        if (command.length != 44) throw StateError('Identificador inválido.');
        final id = await store.release(actor, d['segment'], command: command);
        if (await store.pending(actor) == id) {
          ballotPoll = await store.openPoll(actor);
          ballot = id;
        }
        break;
      case '/resume':
        final id = d['id'] as int;
        if (await store.pending(actor) != id) {
          throw StateError('Liberação encerrada.');
        }
        ballotPoll = await store.openPoll(actor);
        ballot = id;
        break;
      case '/cancel':
        await store.cancel(actor, d['id']);
        ballot = null;
        ballotPoll = null;
        break;
      case '/unlink':
        _unlink();
        return null;
      case '/admin':
        return {
          'polls': await store.polls(actor),
          'operators': await store.operators(actor),
        };
      case '/reports':
        return [
          for (final r in await store.results(actor))
            {'poll': r.poll, 'segments': r.segments},
        ];
      case '/draft':
        final p = await store.draft(actor, d['id']);
        return {
          'row': {...p, 'photo': base64Encode(p['photo'] as Uint8List)},
          'segments': await store.segments(actor, d['id']),
        };
      case '/save':
        await store.requireUser(store.db, actor, admin: true);
        final p = d['poll'] as Json;
        final groups = rows(d['segments']);
        final photo = base64Decode(d['photo']);
        if (photo.isEmpty ||
            photo.length > 20 * 1024 * 1024 ||
            groups.isEmpty ||
            groups.any(
              (s) => s['name'] is! String || (s['weight'] as int) <= 0,
            ) ||
            groups.fold<int>(0, (n, s) => n + (s['weight'] as int)) != 10000) {
          throw StateError('Candidatura ou segmentos inválidos.');
        }
        await store.save(
          actor,
          d['id'],
          {
            for (final key in ['title', 'kind', 'venue', 'day', 'weighted'])
              key: p[key],
          },
          {'name': d['name'], 'photo': photo},
          [
            for (final s in groups) {'name': s['name'], 'weight': s['weight']},
          ],
        );
        break;
      case '/transition':
        await store.transition(actor, d['id'], close: d['close']);
        break;
      case '/operator':
        await store.createUser(actor, d['name'], d['login'], d['password']);
        break;
      case '/deactivate':
        await store.deactivate(actor, d['id']);
        break;
      default:
        throw StateError('Operação desconhecida.');
    }
    notify();
    return null;
  }

  Future<void> close() async {
    closed = true;
    await server.close(force: true);
    await _tail;
    await _socket?.close();
    await changes.close();
  }
}

class _Unauthorized extends StateError {
  _Unauthorized() : super('Sessão encerrada. Leia o QR novamente.');
}

class ControlLink {
  ControlLink(this.invite)
    : http = HttpClient(context: SecurityContext(withTrustedRoots: false)) {
    http.findProxy = (_) => 'DIRECT';
    http.connectionTimeout = const Duration(seconds: 5);
    http.badCertificateCallback = (cert, host, port) =>
        host == invite.host &&
        port == invite.port &&
        sha256.convert(cert.der).toString() == invite.pin;
  }
  final Invite invite;
  final HttpClient http;
  String? token;
  RowData? user;
  Uri uri(String path) =>
      Uri(scheme: 'https', host: invite.host, port: invite.port, path: path);
  Future<dynamic> call(String path, [Json? data]) async {
    try {
      final req = await http.postUrl(uri(path));
      req.followRedirects = false;
      if (token != null) req.headers.set('Authorization', 'Bearer $token');
      req.headers.contentType = ContentType.json;
      req.write(encode(data ?? {}));
      final response = await req.close().timeout(const Duration(seconds: 30));
      final value = jsonDecode(
        await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 30)),
      );
      if (response.statusCode == 401) {
        token = null;
        throw _Unauthorized();
      }
      if (response.statusCode != 200) {
        throw StateError(value['error'] ?? 'Falha na urna.');
      }
      return value;
    } on IOException {
      throw StateError('Sem conexão com a urna. Confira a rede local.');
    } on TimeoutException {
      throw StateError('A urna não respondeu. Confira a conexão.');
    }
  }

  Future<void> pair(String login, String password) async {
    final result = await call('/pair', {
      'token': invite.token,
      'login': login,
      'password': password,
    });
    token = result['session'];
    user = result['user'];
  }

  Future<WebSocket> watch() => WebSocket.connect(
    uri('/events').replace(scheme: 'wss').toString(),
    headers: {'Authorization': 'Bearer $token'},
    customClient: http,
  ).timeout(const Duration(seconds: 8));
  void close() => http.close(force: true);
}
