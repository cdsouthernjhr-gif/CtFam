import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/utils/l10n_ext.dart';
import '../../../shared/providers/session_controller.dart';
import '../../chat/presentation/chat_download.dart' show fileSaverProvider;
import '../../collections/presentation/collection_providers.dart' show formatRM;
import '../../family_tree/presentation/tree_print_screen.dart' show loadTreePdfFonts;
import '../domain/expense_models.dart';
import 'expense_providers.dart';

/// Saves the month's expenses (with the current filter) as PDF or CSV.
Future<void> exportExpenses(
  BuildContext context,
  WidgetRef ref, {
  required String familyId,
  required ExpenseBook book,
  required DateTime month,
  required ScopeFilter scope,
  required bool pdf,
}) async {
  final l10n = context.l10n;
  final items = filterExpenses(book.expenses, month: month, scope: scope).toList()
    ..sort((a, b) => a.spentOn.compareTo(b.spentOn));
  if (items.isEmpty) {
    context.showMessage(l10n.expExportEmpty, error: true);
    return;
  }
  final names = ref.read(memberNamesProvider(familyId));
  final me = ref.read(currentUserIdProvider);
  String person(String? id) => id == null ? '' : (id == me ? l10n.you : names[id] ?? '?');
  String category(CategoryRef c) => categoryLabel(context, c, book);
  String scopeName(ExpenseScope s) => s == ExpenseScope.family ? l10n.expScopeFamily : l10n.expScopePersonal;
  final stamp = '${month.year}-${month.month.toString().padLeft(2, '0')}';
  final header = [
    l10n.expColDate,
    l10n.expDescription,
    l10n.expCategory,
    l10n.expColAmount,
    l10n.expColType,
    l10n.expPaidBy,
    l10n.collectionNote,
  ];

  late final Uint8List bytes;
  late final String fileName, mime;
  if (pdf) {
    final familyName = ref.read(sessionControllerProvider).activeMembership?.family?.name ?? '';
    final money = {for (final e in items) e.id: formatRM(context, e.amount)};
    final cats = {for (final e in items) e.id: category(e.category)};
    final totals = [for (final (c, v) in totalsByCategory(items)) (category(c), formatRM(context, v))];
    final total = formatRM(context, items.fold<int>(0, (s, e) => s + e.amount));
    final fonts = await loadTreePdfFonts();
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold, fontFallback: fonts.fallback),
    );
    final dateFmt = DateFormat.yMMMd(l10n.localeName);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('${ctx.pageNumber}/${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8)),
        ),
        build: (ctx) => [
          pw.Text(
            l10n.expPdfTitle(DateFormat.yMMMM(l10n.localeName).format(month)),
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(familyName, style: const pw.TextStyle(fontSize: 11)),
          pw.Text(
            l10n.treePdfGenerated(dateFmt.format(DateTime.now())),
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
          if (scope != ScopeFilter.all)
            pw.Text(
              scope == ScopeFilter.family ? l10n.expScopeFamilyLong : l10n.expScopePersonalLong,
              style: const pw.TextStyle(fontSize: 9),
            ),
          pw.SizedBox(height: 12),
          pw.Text(l10n.expPdfSummary, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headers: [l10n.expCategory, l10n.expColAmount],
            data: [
              for (final t in totals) [t.$1, t.$2],
              [l10n.expPdfTotal, total],
            ],
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
            cellStyle: const pw.TextStyle(fontSize: 9),
            cellAlignments: {1: pw.Alignment.centerRight},
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
          ),
          pw.SizedBox(height: 16),
          pw.Text(l10n.expPdfList, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headers: [
              l10n.expColDate,
              l10n.expDescription,
              l10n.expCategory,
              l10n.expColType,
              l10n.expPaidBy,
              l10n.expColAmount,
            ],
            data: [
              for (final e in items)
                [
                  dateFmt.format(e.spentOn),
                  e.description,
                  cats[e.id]!,
                  scopeName(e.scope),
                  e.isPersonal ? '' : person(e.paidBy),
                  money[e.id]!,
                ],
            ],
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellAlignments: {5: pw.Alignment.centerRight},
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
          ),
        ],
      ),
    );
    bytes = await doc.save();
    fileName = 'belanja-$stamp.pdf';
    mime = 'application/pdf';
  } else {
    bytes = Uint8List.fromList(
      utf8.encode(expensesCsv(items, header: header, categoryName: category, personName: person, scopeName: scopeName)),
    );
    fileName = 'belanja-$stamp.csv';
    mime = 'text/csv';
  }
  final saved = await ref.read(fileSaverProvider)(fileName: fileName, bytes: bytes, mimeType: mime);
  if (saved && context.mounted) context.showMessage(l10n.expExported(fileName));
}
