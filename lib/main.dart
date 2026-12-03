import 'dart:io' show WebSocket;
import 'dart:typed_data';
import 'dart:async';
import 'dart:convert';

import 'lan.dart';

import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'design.dart';

import 'package:flutter/services.dart' show DeviceOrientation, SystemChrome;

import 'store.dart';

import 'package:sqflite/sqflite.dart' show databaseFactory;

import 'reports.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(
    MaterialApp(
      title: 'Votação Escolar',
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      theme: electionTheme(),
      builder: landscapeWindow,
      home: const Election(),
    ),
  );
}

class Election extends StatefulWidget {
  const Election({super.key, this.openStore});
  final Future<Store> Function()? openStore;
  @override
  State<Election> createState() => _ElectionState();
}

enum AccessMode { urn, control }

class _ElectionState extends State<Election> {
  AccessMode? mode;
  Store? store;
  UrnHost? host;
  ControlLink? link;
  WebSocket? events;
  StreamSubscription<void>? hostSub;
  Timer? timer;
  bool busy = false,
      setup = false,
      connected = false,
      connecting = false,
      live = false;
  int page = 0, scanKey = 0, revision = 0;
  int? segment;
  String? error, outstanding;
  RowData? poll, receipt;
  List<RowData> segments = [], polls = [], operators = [];
  List<PollResult> results = [];
  final selected = <int>{};
  bool get admin => link?.user?['admin'] == 1;
  int? get pending =>
      receipt?['status'] == 'pending' ? receipt!['release'] as int : null;
  void redraw() {
    if (mounted) setState(() {});
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      error = e is StateError
          ? e.message
          : 'Não foi possível concluir. Confira a rede e tente novamente.';
    } finally {
      busy = false;
      redraw();
    }
  }

  Future<void> startUrn() async {
    store ??= await (widget.openStore?.call() ?? Store.open(databaseFactory));
    setup = await store!.needsAdmin();
    if (setup) return;
    host = await UrnHost.start(store!);
    hostSub = host!.changes.stream.listen((_) {
      redraw();
    });
    timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (host!.account == null && DateTime.now().isAfter(host!.expiry)) {
        host!.renew();
      }
    });
  }

  Future<void> refresh() async {
    final client = link!;
    final ticket = ++revision;
    final state = await client.call('/state');
    final management = page == 2 && admin ? await client.call('/admin') : null;
    final reports = page == 1 ? await client.call('/reports') : null;
    if (!mounted || ticket != revision || link != client) return;
    final next = state['receipt'];
    if (receipt?['release'] != next?['release'] ||
        poll?['id'] != state['poll']?['id']) {
      outstanding = null;
      segment = null;
    }
    receipt = next;
    live = state['live'] != null;
    poll = state['poll'];
    segments = rows(state['segments']);
    if (!segments.any((r) => r['id'] == segment)) {
      segment = poll?['weighted'] == 1
          ? null
          : segments.firstOrNull?['id'] as int?;
    }
    if (management != null) {
      polls = rows(management['polls']);
      operators = rows(management['operators']);
    }
    if (reports != null) {
      results = [
        for (final r in reports) PollResult(r['poll'], rows(r['segments'])),
      ];
    }
    redraw();
  }

  Future<void> connectEvents() async {
    final client = link;
    if (connecting || events != null || client?.token == null) return;
    connecting = true;
    try {
      await refresh();
      final ws = await client!.watch();
      if (!mounted || link != client) {
        await ws.close();
        return;
      }
      events = ws;
      ws.pingInterval = const Duration(seconds: 4);
      void lost() {
        if (events == ws) {
          events = null;
          connected = false;
          redraw();
        }
      }

      ws.listen(
        (_) async {
          try {
            await refresh();
            if (events == ws) {
              connected = true;
              redraw();
            }
          } catch (_) {
            lost();
            await ws.close();
          }
        },
        onError: (Object _) => lost(),
        onDone: lost,
      );
    } catch (_) {
      connected = false;
    } finally {
      connecting = false;
      redraw();
    }
  }

  Future<void> login(String name, String password) async {
    await link!.pair(name, password);
    timer?.cancel();
    events?.close();
    events = null;
    connected = false;
    revision++;
    page = 0;
    poll = null;
    receipt = null;
    live = false;
    segment = null;
    outstanding = null;
    selected.clear();
    results = [];
    polls = [];
    operators = [];
    timer = Timer.periodic(const Duration(seconds: 3), (_) => connectEvents());
    await connectEvents();
    redraw();
  }

  Future<void> command(String path, Json data) async {
    if (!connected) throw StateError('Aguarde a reconexão com a urna.');
    await link!.call(path, data);
    await refresh();
  }

  Future<void> release() async {
    if (segment == null) return;
    outstanding ??= nonce();
    try {
      await command('/release', {'segment': segment, 'command': outstanding});
    } catch (_) {
      // Se a resposta se perdeu, o estado oficial pode já ter mudado. Sincronize
      // para liberar a mesa, mas preserve o comando para uma repetição segura.
      if (connected) {
        try {
          await refresh();
        } catch (_) {}
      }
      rethrow;
    }
  }

  void reset() {
    timer?.cancel();
    hostSub?.cancel();
    host?.close();
    host = null;
    events?.close();
    events = null;
    link?.close();
    link = null;
    mode = null;
    setup = false;
    connected = false;
    error = null;
    poll = null;
    receipt = null;
    segment = null;
    outstanding = null;
    selected.clear();
    results = [];
    operators = [];
    polls = [];
    page = 0;
    revision++;
    redraw();
  }

  @override
  void dispose() {
    timer?.cancel();
    hostSub?.cancel();
    host?.close();
    events?.close();
    link?.close();
    super.dispose();
  }

  Widget button(String label, VoidCallback job, {bool primary = false}) =>
      primary
      ? FilledButton(onPressed: busy ? null : job, child: Text(label))
      : OutlinedButton(onPressed: busy ? null : job, child: Text(label));

  Future<bool> confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmar'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> edit([int? id]) async {
    final draft = id == null ? null : await link!.call('/draft', {'id': id});
    final data = draft == null
        ? null
        : {
            ...Map<String, Object?>.from(draft['row']),
            'photo': base64Decode(draft['row']['photo']),
          };
    final oldSegments = draft == null ? <RowData>[] : rows(draft['segments']);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PollEditor(
          row: data,
          segments: oldSegments,
          save: (p, c, s) async {
            await link!.call('/save', {
              'id': id,
              'poll': p,
              'name': c['name'],
              'photo': base64Encode(c['photo'] as Uint8List),
              'segments': s,
            });
          },
        ),
      ),
    );
    await refresh();
  }

  Widget adminPage() => columns(
    panel([
      heading('Pleitos'),
      Align(
        alignment: Alignment.centerLeft,
        child: button('Novo pleito', () => run(edit), primary: true),
      ),
      for (final p in polls) ...[
        Card(
          child: ListTile(
            title: Text('${p['title']}'),
            subtitle: Text(
              '${p['venue']} · ${p['day']} · ${['Em preparação', 'Aberto', 'Encerrado'][p['state'] as int]}',
            ),
          ),
        ),
        if (p['state'] != 2)
          Wrap(
            spacing: 8,
            children: [
              if (p['state'] == 0)
                button('Editar', () => run(() => edit(p['id'] as int))),
              if (p['state'] != 2)
                button(
                  p['state'] == 1 ? 'Encerrar' : 'Abrir',
                  () => run(() async {
                    final close = p['state'] == 1;
                    if (!await confirm(
                      close ? 'Encerrar pleito' : 'Abrir pleito',
                      '${p['title']} · ${p['venue']}',
                    )) {
                      return;
                    }
                    await link!.call('/transition', {
                      'id': p['id'],
                      'close': close,
                    });

                    await refresh();
                  }),
                ),
            ],
          ),
      ],
    ]),
    panel([
      heading('Operadores'),
      Align(
        alignment: Alignment.centerLeft,
        child: button(
          'Novo operador',
          () => run(() async {
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('Novo operador')),
                  body: content(
                    columns(
                      identity(
                        'Novo operador',
                        'Administração',
                        emblem: const Icon(
                          Icons.badge_outlined,
                          color: Colors.white70,
                          size: 48,
                        ),
                      ),
                      panel([
                        Credentials(
                          create: true,
                          submit: (name, login, password) async {
                            await link!.call('/operator', {
                              'name': name,
                              'login': login,
                              'password': password,
                            });
                            if (mounted) Navigator.of(context).pop();
                          },
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            );
            await refresh();
          }),
        ),
      ),
      for (final op in operators)
        ListTile(
          title: Text('${op['name']}'),
          subtitle: Text('${op['login']}'),
          trailing: op['active'] == 0
              ? const Text('Inativo')
              : button(
                  'Desativar',
                  () => run(() async {
                    if (await confirm('Desativar operador', '${op['name']}')) {
                      await link!.call('/deactivate', {'id': op['id']});
                      await refresh();
                    }
                  }),
                ),
        ),
    ]),
  );

  Widget desk() {
    final p = poll;
    if (p == null) {
      return panel([
        heading('Mesa de votação'),
        const Text('Nenhum pleito aberto.'),
      ]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading('Mesa de votação'),
        columns(
          identity(
            '${p['title']}',
            '${p['venue']} · ${p['candidate']}',
            school: true,
          ),
          panel([
            heading('Liberação da urna'),
            if (receipt?['status'] == 'recorded')
              const ListTile(
                leading: Icon(Icons.check_circle_outline),
                title: Text('Voto registrado'),
              ),
            const SizedBox(height: 16),
            if (pending != null && !live)
              const Text(
                'Há uma liberação pendente. Retome a votação ou cancele a liberação.',
              ),
            if (pending == null)
              const Text(
                'Confira o comparecimento na lista em papel antes de liberar a urna.',
              ),
            if (pending == null && p['weighted'] == 1)
              DropdownButtonFormField<int>(
                initialValue: segment,
                decoration: const InputDecoration(labelText: 'Segmento'),
                items: [
                  for (final s in segments)
                    DropdownMenuItem(
                      value: s['id'] as int,
                      child: Text('${s['name']}'),
                    ),
                ],
                onChanged: busy || outstanding != null
                    ? null
                    : (value) => setState(() => segment = value),
              ),
            const SizedBox(height: 16),
            if (pending == null)
              FilledButton(
                onPressed: busy || segment == null ? null : () => run(release),
                child: const Text('Liberar urna'),
              ),
            if (pending != null) ...[
              if (live) const Text('Urna liberada para um eleitor.'),
              if (!live)
                button(
                  'Retomar votação',
                  () => run(() => command('/resume', {'id': pending})),
                ),
              button(
                'Cancelar liberação',
                () => run(() async {
                  final id = pending;
                  if (await confirm(
                    'Cancelar liberação',
                    'A cédula deste eleitor será encerrada.',
                  )) {
                    await command('/cancel', {'id': id});
                  }
                }),
              ),
            ],
          ]),
        ),
      ],
    );
  }

  void scan(BarcodeCapture capture) {
    if (link != null || mode != AccessMode.control) return;
    final raw = capture.barcodes.firstOrNull?.rawValue;
    if (raw == null) return;
    try {
      link = ControlLink(Invite.parse(raw));
      error = null;
    } catch (_) {
      error = 'Leia o QR exibido pela urna.';
    }
    redraw();
  }

  Future<void> recover() async {
    final h = host!;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Substituir controle'),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 360,
            child: Credentials(
              label: 'Revogar vínculo',
              submit: (_, name, password) async {
                await h.revoke(name, password);
                if (ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Voltar'),
          ),
        ],
      ),
    );
  }

  Widget urnScreen() {
    if (setup) {
      return panel([
        heading('Cadastrar administrador da urna'),
        Credentials(
          create: true,
          submit: (name, login, password) async {
            await run(() async {
              await store!.createUser(null, name, login, password);
              await startUrn();
            });
          },
        ),
      ]);
    }
    final h = host;
    if (h == null) {
      return panel([
        heading('Preparando a urna'),
        if (!busy) button('Tentar novamente', () => run(startUrn)),
      ]);
    }
    final id = h.ballot;
    if (id != null) {
      return Ballot(
        key: ValueKey(id),
        poll: h.ballotPoll!,
        busy: busy,
        onConfirm: (value) => run(() => h.vote(id, value)),
      );
    }
    if (h.account != null) {
      return panel([
        heading('Aguardando liberação'),
        const Text('Aguarde o mesário liberar a urna para votar.'),
      ]);
    }
    return columns(
      identity(
        'Urna/Mesa',
        'No outro aparelho, escolha Mesário/Administrador e leia o QR.',
        school: true,
      ),
      panel([
        heading('Conectar controle'),
        Center(
          child: QrImageView(
            data: h.invite.code,
            size: 220,
            backgroundColor: Colors.white,
          ),
        ),
        Text('Rede local · ${h.address}', textAlign: TextAlign.center),
      ]),
    );
  }

  Widget controlScreen() {
    final client = link;
    if (client == null) {
      return columns(
        identity(
          'Mesário/Administrador',
          'Aponte a câmera para o QR da urna.',
          emblem: bookMark(light: true),
        ),
        SizedBox(
          height: 280,
          child: MobileScanner(
            key: ValueKey(scanKey),
            onDetect: scan,
            errorBuilder: (ctx, e) => panel([
              const Text(
                'Permita o acesso à câmera nas configurações do aplicativo e tente novamente.',
              ),
              button(
                'Tentar leitura novamente',
                () => setState(() => scanKey++),
              ),
            ]),
          ),
        ),
      );
    }
    if (client.token == null) {
      return panel([
        heading('Entrar no controle'),
        if (client.user == null)
          Credentials(
            submit: (_, name, password) => run(() => login(name, password)),
          )
        else
          const Text('O vínculo foi encerrado. Leia o novo QR da urna.'),
        button('Ler outro QR', () {
          reset();
          setState(() => mode = AccessMode.control);
        }),
      ]);
    }
    if (!connected) {
      return panel([
        heading('Reconectando à urna'),
        const Text('Confira se os aparelhos continuam na mesma rede.'),
        button(
          'Ler novo QR',
          () => run(() async {
            if (await confirm(
              'Trocar de vínculo',
              'Use esta opção se a urna foi reiniciada ou o administrador revogou o vínculo anterior.',
            )) {
              reset();
              setState(() => mode = AccessMode.control);
            }
          }),
        ),
      ]);
    }
    return switch (page) {
      0 => desk(),
      1 => Reports(results: results, selected: selected),
      _ => admin ? adminPage() : desk(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final control = mode == AccessMode.control && link?.token != null;
    return PopScope(
      canPop: mode == null,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              bookMark(),
              const SizedBox(width: 12),
              const Flexible(child: Text('Dona Inês  |  Votação Escolar')),
            ],
          ),
          actions: [
            if (control)
              Tooltip(
                message: connected
                    ? 'Conectado à urna'
                    : 'Sem conexão com a urna',
                child: Icon(
                  connected ? Icons.wifi : Icons.wifi_off,
                  semanticLabel: connected
                      ? 'Conectado à urna'
                      : 'Sem conexão com a urna',
                ),
              ),
            if (mode == AccessMode.urn && host?.account != null)
              IconButton(
                tooltip: 'Substituir controle',
                onPressed: busy ? null : recover,
                icon: const Icon(Icons.lock_outline),
              ),
            if (mode != null && host?.account == null)
              TextButton(
                onPressed: busy
                    ? null
                    : () => run(() async {
                        if (control) await link!.call('/unlink');
                        reset();
                      }),
                child: const Text('Sair'),
              ),
          ],
        ),
        bottomNavigationBar: control && connected
            ? NavigationBar(
                selectedIndex: page < (admin ? 3 : 2) ? page : 0,
                onDestinationSelected: busy
                    ? null
                    : (index) => run(() async {
                        page = index;
                        await refresh();
                      }),
                destinations: [
                  const NavigationDestination(
                    icon: Icon(Icons.how_to_vote_outlined),
                    label: 'Mesa',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.bar_chart),
                    label: 'Relatórios',
                  ),
                  if (admin)
                    const NavigationDestination(
                      icon: Icon(Icons.settings_outlined),
                      label: 'Administração',
                    ),
                ],
              )
            : null,
        body: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            Expanded(
              child: content(switch (mode) {
                null => panel([
                  heading('Como deseja iniciar?'),
                  columns(
                    panel([
                      heading('Urna/Mesa'),
                      const Text('Neste aparelho o eleitor registra o voto.'),
                      button(
                        'Iniciar urna',
                        () => run(() async {
                          mode = AccessMode.urn;
                          await startUrn();
                        }),
                        primary: true,
                      ),
                    ]),
                    panel([
                      heading('Mesário/Administrador'),
                      const Text('Controle uma urna pela rede local.'),
                      button(
                        'Conectar à urna',
                        () => setState(() => mode = AccessMode.control),
                      ),
                    ]),
                  ),
                ]),
                AccessMode.urn => urnScreen(),
                AccessMode.control => controlScreen(),
              }),
            ),
          ],
        ),
      ),
    );
  }
}

class Ballot extends StatefulWidget {
  const Ballot({
    super.key,
    required this.poll,
    required this.busy,
    required this.onConfirm,
  });
  final RowData poll;
  final bool busy;
  final ValueChanged<bool> onConfirm;
  @override
  State<Ballot> createState() => _BallotState();
}

class _BallotState extends State<Ballot> {
  bool? choice;
  @override
  Widget build(BuildContext context) {
    final p = widget.poll;
    final busy = widget.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading('${p['title']}'),
        Text('${p['venue']}'),
        const SizedBox(height: 18),
        columns(
          panel([
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Image.memory(
                  p['photo'] as Uint8List,
                  height: 220,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.person_outline, size: 100),
                ),
              ),
            ),
            heading('${p['candidate']}'),
          ]),
          panel([
            heading(
              choice == null ? 'Qual é a sua decisão?' : 'Revise sua escolha',
            ),
            for (final value in [true, false])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  selected: choice == value,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: value
                          ? const Color(0xff166534)
                          : const Color(0xff991b1b),
                      foregroundColor: Colors.white,
                      iconColor: Colors.white,
                    ),
                    onPressed: busy
                        ? null
                        : () => setState(() => choice = value),
                    child: Row(
                      children: [
                        Icon(
                          choice == value
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                        ),
                        const SizedBox(width: 12),
                        Text(value ? 'Aprovado' : 'Reprovado'),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: busy || choice == null
                  ? null
                  : () => widget.onConfirm(choice!),
              child: const Text('Confirmar voto'),
            ),
          ]),
        ),
      ],
    );
  }
}

Widget heading(String title) => section(title);

Widget content(Widget child) => ListView(
  padding: const EdgeInsets.all(24),
  children: [
    Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: child,
      ),
    ),
  ],
);

class Credentials extends StatefulWidget {
  const Credentials({
    super.key,
    required this.submit,
    this.cancel,
    this.create = false,
    this.passwordOnly = false,
    this.label,
  });
  final Future<void> Function(String, String, String) submit;
  final Future<void> Function(String)? cancel;
  final bool create, passwordOnly;
  final String? label;
  @override
  State<Credentials> createState() => _CredentialsState();
}

class _CredentialsState extends State<Credentials> {
  final name = TextEditingController(),
      login = TextEditingController(),
      password = TextEditingController();
  bool loading = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    login.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> act({bool cancel = false}) async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      if (cancel) {
        await widget.cancel!(password.text);
      } else {
        await widget.submit(name.text, login.text, password.text);
      }
      if (mounted) password.clear();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is StateError
              ? e.message
              : 'Não foi possível concluir. Confira se o login já existe.',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.create) field(name, 'Nome completo'),
      if (!widget.passwordOnly) field(login, 'Login'),
      field(
        password,
        widget.passwordOnly ? 'Senha do operador' : 'Senha',
        secret: true,
      ),
      if (error != null)
        Text(
          error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      FilledButton(
        onPressed: loading ? null : () => act(),
        child: Text(widget.label ?? (widget.create ? 'Cadastrar' : 'Entrar')),
      ),
      if (widget.cancel != null)
        OutlinedButton(
          onPressed: loading ? null : () => act(cancel: true),
          child: const Text('Cancelar liberação'),
        ),
    ],
  );
}

Widget field(
  TextEditingController controller,
  String label, {
  int lines = 1,
  bool secret = false,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 12),
  child: TextField(
    controller: controller,
    obscureText: secret,
    maxLines: lines,
    decoration: InputDecoration(labelText: label),
  ),
);

class PollEditor extends StatefulWidget {
  const PollEditor({
    super.key,
    required this.row,
    required this.segments,
    required this.save,
  });
  final RowData? row;
  final List<RowData> segments;
  final Future<void> Function(RowData, RowData, List<RowData>) save;
  @override
  State<PollEditor> createState() => _PollEditorState();
}

class _PollEditorState extends State<PollEditor> {
  late final title = controller('title'),
      venue = controller('venue'),
      candidate = controller('candidate');
  late final weights = TextEditingController(
    text: widget.segments
        .where((_) => weighted)
        .map((s) => "${s['name']} = ${(s['weight'] as int) / 100}")
        .join('\n'),
  );
  late bool weighted = widget.row?['weighted'] == 1;
  late String kind = widget.row?['kind'] as String? ?? 'Eleição escolar';
  late DateTime date =
      DateTime.tryParse(widget.row?['day'] as String? ?? '') ?? DateTime.now();
  late Uint8List? photo = widget.row?['photo'] as Uint8List?;
  String? error;
  bool working = false;

  TextEditingController controller(String key) =>
      TextEditingController(text: widget.row?[key] as String?);

  @override
  void dispose() {
    for (final c in [title, venue, candidate, weights]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> act(Future<void> Function() action) async {
    if (working) return;
    setState(() {
      error = null;
      working = true;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is StateError
              ? e.message
              : 'Não foi possível concluir a operação.',
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> pickPhoto() => act(() async {
    final files = await FilePicker.pickFiles(
      type: FileType.image,
      withData: true,
    );
    final bytes = files?.files.single.bytes;
    if (bytes == null) return;
    if (bytes.length > 20 * 1024 * 1024) {
      throw StateError('Selecione um arquivo de até 20 MB.');
    }
    final image = await decodeImageFromList(bytes);
    image.dispose();
    photo = bytes;
  });

  Future<void> save() => act(() async {
    if ([title, venue, candidate].any((c) => c.text.trim().isEmpty) ||
        photo == null) {
      throw StateError('Preencha título, local, nome e foto.');
    }
    final segments = <RowData>[];
    if (weighted) {
      final names = <String>{};
      for (final line
          in weights.text.split('\n').where((line) => line.trim().isNotEmpty)) {
        final match = RegExp(
          r'^\s*([^=]+?)\s*=\s*(\d{1,3})(?:[.,](\d{1,2}))?\s*$',
        ).firstMatch(line);
        if (match == null) {
          throw StateError(
            'Informe um segmento por linha, no formato Nome = 60,00.',
          );
        }
        final name = match[1]!.trim();
        final weight =
            int.parse(match[2]!) * 100 +
            int.parse((match[3] ?? '').padRight(2, '0'));
        if (name.isEmpty ||
            !names.add(name.toLowerCase()) ||
            weight <= 0 ||
            weight > 10000) {
          throw StateError('Use nomes distintos e pesos entre 0,01% e 100%.');
        }
        segments.add({'name': name, 'weight': weight});
      }
    } else {
      segments.add({'name': 'Geral', 'weight': 10000});
    }
    await widget.save(
      {
        'title': title.text.trim(),
        'venue': venue.text.trim(),
        'kind': kind,
        'day': date.toIso8601String().substring(0, 10),
        'weighted': weighted ? 1 : 0,
      },
      {'name': candidate.text.trim(), 'photo': photo},
      segments,
    );
    if (mounted) Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.row == null ? 'Novo pleito' : 'Editar pleito'),
    ),
    body: content(
      columns(
        panel([
          heading('Dados do pleito'),
          field(title, 'Título'),
          DropdownButtonFormField<String>(
            initialValue: kind,
            items: [
              for (final type in ['Eleição escolar', 'Evento'])
                DropdownMenuItem(value: type, child: Text(type)),
            ],
            onChanged: working
                ? null
                : (value) => setState(() => kind = value!),
          ),
          const SizedBox(height: 12),
          field(venue, kind == 'Evento' ? 'Nome do evento' : 'Nome da escola'),
          OutlinedButton.icon(
            onPressed: working
                ? null
                : () => act(() async {
                    final value = await showDatePicker(
                      context: context,
                      initialDate: date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (value != null) date = value;
                  }),
            icon: const Icon(Icons.calendar_today),
            label: Text(
              MaterialLocalizations.of(context).formatCompactDate(date),
            ),
          ),
        ]),
        panel([
          heading('Candidatura'),
          field(candidate, 'Nome completo'),
          if (photo != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Image.memory(photo!, height: 100),
            ),
          OutlinedButton(
            onPressed: working ? null : pickPhoto,
            child: Text(photo == null ? 'Selecionar foto' : 'Trocar foto'),
          ),
          SwitchListTile(
            title: const Text('Contagem ponderada'),
            value: weighted,
            onChanged: working
                ? null
                : (value) {
                    final current = weights;
                    setState(() {
                      weighted = value;
                      if (!value && widget.row?['weighted'] != 1) {
                        current.clear();
                      }
                    });
                  },
          ),
          if (weighted)
            field(
              weights,
              'Segmentos e pesos · um por linha (Nome = 60,00)',
              lines: 5,
            ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          FilledButton(
            onPressed: working ? null : save,
            child: const Text('Salvar pleito'),
          ),
        ]),
      ),
    ),
  );
}
