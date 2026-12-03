import 'dart:typed_data';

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

class _ElectionState extends State<Election> {
  Store? store;
  RowData? user;
  RowData? poll;
  List<RowData> segments = [];
  List<RowData> polls = [];
  List<RowData> operators = [];
  List<PollResult> results = [];
  final selected = <int>{};
  int? segment, pending, ballot;
  bool? choice;
  bool setup = false, busy = false, ready = false, recorded = false;
  int page = 0;
  int get actor => user!['id'] as int;
  bool get admin => user?['admin'] == 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => run(() async {
        store = await (widget.openStore?.call() ?? Store.open(databaseFactory));
        setup = await store!.needsAdmin();
        ready = true;
      }),
    );
  }

  Future<void> run(Future<void> Function() job) async {
    if (busy || !mounted) return;
    setState(() => busy = true);
    try {
      await job();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is StateError
                  ? e.message
                  : 'Falha na operação. Confira os dados e tente novamente.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    poll = await store!.openPoll(actor);
    pending = await store!.pending(actor);
    segments = poll == null
        ? []
        : await store!.segments(actor, poll!['id'] as int);
    if (!segments.any((s) => s['id'] == segment)) {
      segment = poll?['weighted'] == 1
          ? null
          : segments.firstOrNull?['id'] as int?;
    }
    if (admin) {
      polls = await store!.polls(actor);
      operators = await store!.operators(actor);
    }
    results = await store!.results(actor);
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
    final data = id == null ? null : await store!.draft(actor, id);
    final oldSegments = id == null
        ? <RowData>[]
        : await store!.segments(actor, id);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PollEditor(
          row: data,
          segments: oldSegments,
          save: (p, c, s) => store!.save(actor, id, p, c, s),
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
                    await store!.transition(
                      actor,
                      p['id'] as int,
                      close: close,
                    );
                    recorded = false;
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
                            await store!.createUser(
                              actor,
                              name,
                              login,
                              password,
                            );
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
                      await store!.deactivate(actor, op['id'] as int);
                      await refresh();
                    }
                  }),
                ),
        ),
    ]),
  );

  Future<void> authorize(String password) async {
    final current = actor;
    final verified = await store!.login(user!['login'] as String, password);
    if (user?['id'] != current || verified['id'] != current) {
      throw StateError('Credenciais inválidas.');
    }
  }

  Future<void> deskAction(Future<void> Function() action) async {
    if (busy) throw StateError('Aguarde a operação em andamento.');
    setState(() => busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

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
            if (recorded)
              const ListTile(
                leading: Icon(Icons.check_circle_outline),
                title: Text('Voto registrado'),
              ),
            const SizedBox(height: 16),
            if (pending != null)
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
                onChanged: busy
                    ? null
                    : (value) => setState(() => segment = value),
              ),
            const SizedBox(height: 16),
            Credentials(
              key: ValueKey((pending, recorded, ballot)),
              passwordOnly: true,
              label: pending == null ? 'Liberar urna' : 'Retomar votação',
              cancel: pending == null
                  ? null
                  : (password) => deskAction(() async {
                      await authorize(password);
                      await store!.cancel(actor, pending!);
                      await refresh();
                    }),
              submit: (_, _, password) => deskAction(() async {
                await authorize(password);
                if (pending == null && segment == null) {
                  throw StateError('Selecione o segmento do eleitor.');
                }
                ballot = pending ?? await store!.release(actor, segment!);
                pending = ballot;
                recorded = false;
                choice = null;
              }),
            ),
          ]),
        ),
      ],
    );
  }

  Widget ballotPage() {
    final p = poll!;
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
                  : () => run(() async {
                      await store!.vote(ballot!, choice!);
                      ballot = null;
                      pending = null;
                      choice = null;
                      recorded = true;
                      if (poll?['weighted'] == 1) segment = null;
                    }),
              child: const Text('Confirmar voto'),
            ),
          ]),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final inBallot = ballot != null;
    return PopScope(
      canPop: !inBallot,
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
            if (user != null && !inBallot)
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        user = null;
                        selected.clear();
                        recorded = false;
                        page = 0;
                      }),
                child: const Text('Sair'),
              ),
          ],
        ),
        bottomNavigationBar: user == null || inBallot
            ? null
            : NavigationBar(
                selectedIndex: page,
                onDestinationSelected: busy
                    ? null
                    : (index) => setState(() => page = index),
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
              ),
        body: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: content(
                !ready
                    ? const Center(child: Text('Abrindo banco de dados…'))
                    : user == null
                    ? columns(
                        identity(
                          'Votação Escolar',
                          'Dona Inês · Paraíba',
                          emblem: bookMark(light: true),
                        ),
                        panel([
                          heading(setup ? 'Cadastrar administrador' : 'Entrar'),
                          Credentials(
                            create: setup,
                            key: ValueKey(setup),
                            submit: (name, login, password) async {
                              if (setup) {
                                await store!.createUser(
                                  null,
                                  name,
                                  login,
                                  password,
                                );
                              }
                              final account = await store!.login(
                                login,
                                password,
                              );
                              user = account;
                              try {
                                await refresh();
                              } catch (_) {
                                user = null;
                                rethrow;
                              }
                              if (mounted) setState(() => setup = false);
                            },
                          ),
                        ]),
                      )
                    : inBallot
                    ? ballotPage()
                    : switch (page) {
                        0 => desk(),
                        1 => Reports(results: results, selected: selected),
                        _ => adminPage(),
                      },
              ),
            ),
          ],
        ),
      ),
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
