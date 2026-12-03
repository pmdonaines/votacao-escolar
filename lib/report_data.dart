import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'store.dart';

const summaryHeaders = [
  'Pleito',
  'Escola ou evento',
  'Data',
  'Candidato',
  'Participantes',
  'Aprovado',
  'Reprovado',
  'Aprovação (%)',
  'Resultado',
];
const detailHeaders = [
  'Pleito',
  'Escola ou evento',
  'Segmento',
  'Peso (%)',
  'Aprovado',
  'Reprovado',
  'Participantes',
  'Contribuição (p.p.)',
];

List<Object?> summary(PollResult r) => [
  r.poll['title'],
  r.poll['venue'],
  r.poll['day'],
  r.poll['candidate'],
  r.yes + r.no,
  r.yes,
  r.no,
  r.percentage,
  r.status,
];

List<Object?> detail(PollResult r, RowData s) => [
  r.poll['title'],
  r.poll['venue'],
  s['name'],
  (s['weight'] as int) / 100,
  s['yes'],
  s['no'],
  PollResult.total(s),
  PollResult.contribution(s),
];

String display(Object? value) => switch (value) {
  null => '-',
  double v => v.toStringAsFixed(2).replaceAll('.', ','),
  _ => value.toString(),
};

Uint8List excelReport(List<PollResult> results) {
  final file = Excel.createExcel();
  file.rename('Sheet1', 'Resumo');
  final main = file['Resumo'], segments = file['Detalhamento'];
  void append(Sheet sheet, List<Object?> values) => sheet.appendRow([
    for (final value in values)
      switch (value) {
        null => null,
        int v => IntCellValue(v),
        double v => DoubleCellValue(double.parse(v.toStringAsFixed(2))),
        _ => TextCellValue(value.toString()),
      },
  ]);
  append(main, summaryHeaders);
  append(segments, detailHeaders);
  for (final result in results) {
    append(main, summary(result));
    for (final s in result.segments) {
      append(segments, detail(result, s));
    }
  }
  return Uint8List.fromList(file.encode()!);
}

Future<Uint8List> pdfReport(List<PollResult> results) async {
  final doc = pw.Document(title: 'Apuração escolar de Dona Inês');
  doc.addPage(
    pw.MultiPage(
      maxPages: 1000,
      pageFormat: PdfPageFormat.a4.landscape,
      header: (_) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 16),
        child: pw.Text(
          'Apuração escolar | Dona Inês - PB',
          style: pw.TextStyle(fontSize: 19, fontWeight: pw.FontWeight.bold),
        ),
      ),
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('${ctx.pageNumber}/${ctx.pagesCount}'),
      ),
      build: (_) => [
        pw.TableHelper.fromTextArray(
          headers: summaryHeaders,
          data: results.map((r) => summary(r).map(display).toList()).toList(),
          cellStyle: const pw.TextStyle(fontSize: 9),
        ),
        for (final r in results) ...[
          pw.SizedBox(height: 18),
          pw.Text(
            '${r.poll['title']} | ${r.poll['venue']} | ${r.status}',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          ),
          pw.Text('Aprovado ${r.yes}   |   Reprovado ${r.no}'),
          if (r.yes + r.no > 0)
            pw.SizedBox(
              height: 12,
              width: 300,
              child: pw.Row(
                children: [
                  if (r.yes > 0)
                    pw.Expanded(
                      flex: r.yes,
                      child: pw.Container(color: PdfColors.teal700),
                    ),
                  if (r.no > 0)
                    pw.Expanded(
                      flex: r.no,
                      child: pw.Container(color: PdfColors.orange700),
                    ),
                ],
              ),
            ),
          if (r.weighted)
            pw.TableHelper.fromTextArray(
              headers: detailHeaders.sublist(2),
              data: [
                for (final s in r.segments)
                  detail(r, s).skip(2).map(display).toList(),
              ],
            ),
          if (r.weighted && r.missing)
            pw.Text('Sem votos: ${missingSegments(r)}'),
        ],
      ],
    ),
  );
  return doc.save();
}

String missingSegments(PollResult r) => r.segments
    .where((s) => PollResult.total(s) == 0)
    .map((s) => s['name'])
    .join(', ');
