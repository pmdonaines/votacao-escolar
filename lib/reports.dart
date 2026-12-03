import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'store.dart';
import 'design.dart';
import 'report_data.dart';

class Reports extends StatefulWidget {
  const Reports({super.key, required this.results, required this.selected});
  final List<PollResult> results;
  final Set<int> selected;
  @override
  State<Reports> createState() => _ReportsState();
}

class _ReportsState extends State<Reports> {
  bool exporting = false;

  Future<void> export(List<PollResult> reports, bool pdf, bool share) async {
    if (exporting) return;
    setState(() => exporting = true);
    try {
      final data = pdf ? await pdfReport(reports) : excelReport(reports);
      final extension = pdf ? 'pdf' : 'xlsx';
      final filename = 'apuracao-dona-ines.$extension';
      if (share) {
        await Share.shareXFiles(
          [
            XFile.fromData(
              data,
              mimeType: pdf ? 'application/pdf' : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            ),
          ],
          fileNameOverrides: [filename],
        );
      } else {
        await FilePicker.saveFile(
          fileName: filename,
          type: FileType.custom,
          allowedExtensions: [extension],
          bytes: data,
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível exportar o relatório.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reports = widget.results
        .where((r) => widget.selected.contains(r.poll['id']))
        .toList();
    return panel([
      section('Apuração'),
      const SizedBox(height: 12),
      Text(
        widget.results.isEmpty
            ? 'Nenhum pleito encerrado.'
            : 'Selecione os pleitos que deseja consultar ou exportar.',
      ),
      for (final r in widget.results)
        CheckboxListTile(
          title: Text('${r.poll['title']}'),
          subtitle: Text('${r.poll['venue']} · ${r.poll['day']}'),
          value: widget.selected.contains(r.poll['id']),
          onChanged: exporting
              ? null
              : (checked) => setState(() {
                  final id = r.poll['id'] as int;
                  if (checked!) {
                    widget.selected.add(id);
                  } else {
                    widget.selected.remove(id);
                  }
                }),
        ),
      if (reports.isNotEmpty) ...[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final pdf in [true, false])
              for (final share in [false, true])
                OutlinedButton(
                  onPressed: exporting
                      ? null
                      : () => export(reports, pdf, share),
                  child: Text(
                    '${share ? 'Compartilhar' : 'Salvar'} ${pdf ? 'PDF' : 'Excel'}',
                  ),
                ),
          ],
        ),
        table(summaryHeaders, reports.map(summary)),
        for (final r in reports)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${r.poll['title']} · ${r.poll['venue']}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text('${r.poll['candidate']} · ${r.status}'),
                  const SizedBox(height: 12),
                  Text(
                    'Aprovado ${r.yes} · Reprovado ${r.no} · Participantes ${r.yes + r.no}',
                  ),
                  if (r.yes + r.no > 0)
                    LinearProgressIndicator(
                      value: r.yes / (r.yes + r.no),
                      color: blue,
                      backgroundColor: gold,
                      minHeight: 12,
                      semanticsLabel: 'Votos de aprovação e reprovação',
                    ),
                  if (r.weighted)
                    table(
                      detailHeaders.sublist(2),
                      r.segments.map((s) => detail(r, s).skip(2).toList()),
                    ),
                  if (r.weighted && r.missing)
                    Text('Sem votos: ${missingSegments(r)}'),
                ],
              ),
            ),
          ),
      ],
    ]);
  }

  Widget table(List<String> headers, Iterable<List<Object?>> rows) =>
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: [for (final h in headers) DataColumn(label: Text(h))],
          rows: [
            for (final row in rows)
              DataRow(
                cells: [for (final cell in row) DataCell(Text(display(cell)))],
              ),
          ],
        ),
      );
}
