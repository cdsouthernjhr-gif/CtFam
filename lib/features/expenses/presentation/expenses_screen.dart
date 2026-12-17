import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../core/widgets/dialogs.dart';
import '../../../core/widgets/state_views.dart';
import '../../../shared/providers/session_controller.dart';
import '../../collections/presentation/collection_providers.dart' show formatRM;
import '../data/expense_repository.dart';
import '../domain/expense_models.dart';
import 'expense_charts.dart';
import 'expense_export.dart';
import 'expense_form.dart';
import 'expense_providers.dart';

/// Belanja Keluarga: the month's spending, budgets, trend and list.
class ExpensesScreen extends ConsumerWidget {
  const ExpensesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final familyId = ref.watch(activeFamilyIdProvider);
    if (familyId == null) return const Scaffold(body: LoadingView());
    final month = ref.watch(expenseMonthProvider);
    final query = (familyId: familyId, month: month);
    final book = ref.watch(expenseBookProvider(query));
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.expensesTitle),
        actions: [
          IconButton(
            key: const Key('exp.balances'),
            tooltip: l10n.expBalancesTitle,
            icon: const Icon(Icons.swap_horiz),
            onPressed: () => context.push(Routes.expenseBalances),
          ),
          IconButton(
            key: const Key('exp.settings'),
            tooltip: l10n.expSettingsTitle,
            icon: const Icon(Icons.tune),
            onPressed: () => context.push(Routes.expenseSettings),
          ),
          PopupMenuButton<String>(
            key: const Key('exp.export'),
            tooltip: l10n.expExport,
            icon: const Icon(Icons.ios_share),
            enabled: book.hasValue,
            onSelected: (v) => exportExpenses(
              context,
              ref,
              familyId: familyId,
              book: book.requireValue,
              month: month,
              scope: ref.read(expenseScopeFilterProvider),
              pdf: v == 'pdf',
            ),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'pdf',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.picture_as_pdf_outlined),
                  title: Text(l10n.expExportPdf),
                ),
              ),
              PopupMenuItem(
                value: 'csv',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.table_chart_outlined),
                  title: Text(l10n.expExportCsv),
                ),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('exp.add'),
        icon: const Icon(Icons.add),
        label: Text(l10n.expAdd),
        onPressed: book.hasValue ? () => showExpenseForm(context, familyId: familyId, book: book.requireValue) : null,
      ),
      body: AsyncValueView(
        value: book,
        onRetry: () => ref.invalidate(expenseBookProvider(query)),
        data: (b) => RefreshIndicator(
          onRefresh: () => ref.refresh(expenseBookProvider(query).future),
          child: _Body(familyId: familyId, book: b, month: month),
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.familyId, required this.book, required this.month});

  final String familyId;
  final ExpenseBook book;
  final DateTime month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scope = ref.watch(expenseScopeFilterProvider);
    final withCollections = ref.watch(includeCollectionSpendsProvider) && scope != ScopeFilter.personal;
    final items = filterExpenses(book.expenses, month: month, scope: scope).toList();
    final spends = withCollections
        ? book.collectionSpends.where((s) => inMonth(s.spentOn, month)).toList()
        : const <CollectionSpend>[];
    final byCategory = totalsByCategory(items);
    final spendTotal = spends.fold<int>(0, (s, e) => s + e.amount);
    final total = items.fold<int>(0, (s, e) => s + e.amount) + spendTotal;
    final now = monthOf(DateTime.now());
    final trend = monthlyTotals(book.expenses, month, scope: scope);
    final budgets = book.budgets.where((b) => b.category.customId == null || book.custom(b.category.customId) != null);

    // list grouped by day, newest first
    final rows = <(DateTime, Object)>[for (final e in items) (e.spentOn, e), for (final s in spends) (s.spentOn, s)]
      ..sort((a, b) => b.$1.compareTo(a.$1));

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, 96),
      children: [
        Row(
          children: [
            IconButton(
              key: const Key('exp.prevMonth'),
              tooltip: l10n.expPrevMonth,
              icon: const Icon(Icons.chevron_left),
              onPressed: () => ref.read(expenseMonthProvider.notifier).shift(-1),
            ),
            Expanded(
              child: Text(
                DateFormat.yMMMM(l10n.localeName).format(month),
                key: const Key('exp.month'),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              key: const Key('exp.nextMonth'),
              tooltip: l10n.expNextMonth,
              icon: const Icon(Icons.chevron_right),
              onPressed: month.isBefore(now) ? () => ref.read(expenseMonthProvider.notifier).shift(1) : null,
            ),
          ],
        ),
        SegmentedButton<ScopeFilter>(
          key: const Key('exp.scope'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: ScopeFilter.all, label: Text(l10n.expScopeAll)),
            ButtonSegment(
              value: ScopeFilter.family,
              icon: const Icon(Icons.groups_outlined),
              label: Text(l10n.expScopeFamily),
            ),
            ButtonSegment(
              value: ScopeFilter.personal,
              icon: const Icon(Icons.lock_outline),
              label: Text(l10n.expScopePersonal),
            ),
          ],
          selected: {scope},
          onSelectionChanged: (s) => ref.read(expenseScopeFilterProvider.notifier).set(s.first),
        ),
        if (scope != ScopeFilter.personal)
          Align(
            alignment: Alignment.centerLeft,
            child: FilterChip(
              key: const Key('exp.includeCollections'),
              avatar: const Icon(Icons.payments_outlined, size: 18),
              label: Text(l10n.expIncludeCollections),
              selected: withCollections,
              onSelected: (v) => ref.read(includeCollectionSpendsProvider.notifier).set(v),
            ),
          ),
        const SizedBox(height: AppSpacing.sm),

        // ------------------------------------------------ summary
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                DonutChart(
                  slices: [
                    for (final (c, v) in byCategory) (v, categoryColor(c)),
                    if (spendTotal > 0) (spendTotal, collectionSpendColor),
                  ],
                  centre: Padding(
                    padding: const EdgeInsets.all(20),
                    child: FittedBox(
                      child: Text(
                        formatRM(context, total),
                        key: const Key('exp.total'),
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: total == 0
                      ? Text(l10n.expNoneThisMonth, style: theme.textTheme.bodyMedium)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final (c, v) in byCategory.take(6))
                              _Legend(
                                color: categoryColor(c),
                                label: categoryLabel(context, c, book),
                                value: formatRM(context, v),
                              ),
                            if (byCategory.length > 6)
                              _Legend(
                                color: theme.colorScheme.outline,
                                label: l10n.expMoreCategories(byCategory.length - 6),
                                value: formatRM(context, byCategory.skip(6).fold(0, (s, e) => s + e.$2)),
                              ),
                            if (spendTotal > 0)
                              _Legend(
                                color: collectionSpendColor,
                                label: l10n.expFromCollections,
                                value: formatRM(context, spendTotal),
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),

        // ------------------------------------------------ budgets
        if (budgets.isNotEmpty && scope != ScopeFilter.personal) ...[
          const SizedBox(height: AppSpacing.sm),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.expBudgetsThisMonth, style: theme.textTheme.titleSmall),
                  const SizedBox(height: AppSpacing.sm),
                  for (final b in budgets)
                    _BudgetBar(
                      key: Key('exp.budget-${b.category.key}'),
                      label: categoryLabel(context, b.category, book),
                      spent: familySpent(book.expenses, b.category, month),
                      budget: b.amount,
                    ),
                ],
              ),
            ),
          ),
        ],

        // ------------------------------------------------ trend
        const SizedBox(height: AppSpacing.sm),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.expTrend, style: theme.textTheme.titleSmall),
                const SizedBox(height: AppSpacing.sm),
                BarChart(
                  values: [for (final t in trend) t.$2],
                  labels: [for (final t in trend) DateFormat.MMM(l10n.localeName).format(t.$1)],
                  highlight: trend.length - 1,
                ),
              ],
            ),
          ),
        ),

        // ------------------------------------------------ list
        const SizedBox(height: AppSpacing.md),
        if (rows.isEmpty)
          MessageView(
            icon: Icons.account_balance_wallet_outlined,
            title: l10n.expEmptyTitle,
            message: l10n.expEmptyBody,
          )
        else
          for (final (i, r) in rows.indexed) ...[
            if (i == 0 || !DateUtils.isSameDay(rows[i - 1].$1, r.$1))
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xs),
                child: Text(
                  DateFormat.MMMEd(l10n.localeName).format(r.$1),
                  style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
                ),
              ),
            if (r.$2 case final Expense e)
              ExpenseTile(expense: e, book: book, familyId: familyId)
            else if (r.$2 case final CollectionSpend s)
              ListTile(
                key: Key('exp.collection-${s.id}'),
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(
                  backgroundColor: collectionSpendColor,
                  foregroundColor: Colors.white,
                  child: Icon(Icons.payments_outlined),
                ),
                title: Text(s.description, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  l10n.expCollectionSpend(s.collectionTitle),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Text(formatRM(context, s.amount), style: theme.textTheme.titleSmall),
                onTap: () => context.push(Routes.collection(s.collectionId)),
              ),
          ],
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label, required this.value});

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        Text(value, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
      ],
    ),
  );
}

class _BudgetBar extends StatelessWidget {
  const _BudgetBar({required this.label, required this.spent, required this.budget, super.key});

  final String label;
  final int spent;
  final int budget;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final ratio = budget == 0 ? 0.0 : spent / budget;
    final color = ratio >= 1
        ? theme.colorScheme.error
        : ratio >= 0.8
        ? const Color(0xFFEF6C00)
        : theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
              Text(
                '${formatRM(context, spent)} / ${formatRM(context, budget)}',
                style: theme.textTheme.bodySmall?.copyWith(color: color, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio.clamp(0, 1),
              minHeight: 8,
              color: color,
              backgroundColor: color.withValues(alpha: 0.15),
            ),
          ),
          if (ratio >= 1)
            Text(
              l10n.expOverBudget(formatRM(context, spent - budget)),
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            )
          else
            Text(l10n.expBudgetLeft(formatRM(context, budget - spent)), style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// One expense in the list; tap for details.
class ExpenseTile extends ConsumerWidget {
  const ExpenseTile({required this.expense, required this.book, required this.familyId, super.key});

  final Expense expense;
  final ExpenseBook book;
  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final e = expense;
    final names = ref.watch(memberNamesProvider(familyId));
    final color = categoryColor(e.category);
    final sub = [
      categoryLabel(context, e.category, book),
      if (!e.isPersonal && e.paidBy != null) l10n.expPaidByName(names[e.paidBy] ?? '?'),
    ].join(' · ');
    return ListTile(
      key: Key('exp-${e.id}'),
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: 0.15),
        foregroundColor: color,
        child: Icon(categoryIcon(e.category, book)),
      ),
      title: Row(
        children: [
          Flexible(child: Text(e.description, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (e.isPersonal) _badge(theme, Icons.lock_outline, l10n.expScopePersonal),
          if (e.isSplit) _badge(theme, Icons.call_split, l10n.expSplit),
          if (e.recurringId != null) _badge(theme, Icons.repeat, l10n.expRecurring),
          if (e.receiptPaths.isNotEmpty) _badge(theme, Icons.receipt_outlined, l10n.receipt),
        ],
      ),
      subtitle: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Text(formatRM(context, e.amount), style: theme.textTheme.titleSmall),
      onTap: () => showExpenseDetail(context, expense: e, book: book, familyId: familyId),
    );
  }

  Widget _badge(ThemeData theme, IconData icon, String tooltip) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Tooltip(
      message: tooltip,
      child: Icon(icon, size: 16, color: theme.colorScheme.outline),
    ),
  );
}

Future<void> showExpenseDetail(
  BuildContext context, {
  required Expense expense,
  required ExpenseBook book,
  required String familyId,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) => _ExpenseDetail(expense: expense, book: book, familyId: familyId, parent: context),
);

class _ExpenseDetail extends ConsumerWidget {
  const _ExpenseDetail({required this.expense, required this.book, required this.familyId, required this.parent});

  /// The screen under the sheet (the edit form opens from it).
  final BuildContext parent;
  final Expense expense;
  final ExpenseBook book;
  final String familyId;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final ok = await confirmDialog(
      context,
      title: l10n.expDeleteTitle,
      message: l10n.expDeleteMessage,
      confirmLabel: l10n.actionDelete,
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref.read(expenseRepositoryProvider).delete(expense.id);
      refreshExpenses(ref);
      if (context.mounted) {
        context.showMessage(l10n.expDeleted);
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (context.mounted) context.showError(e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final e = expense;
    final names = ref.watch(memberNamesProvider(familyId));
    final canEdit = ref.watch(canEditExpenseProvider(e));
    final recurring = book.recurring.where((r) => r.id == e.recurringId).firstOrNull;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
      children: [
        Text(e.description, style: theme.textTheme.titleLarge),
        Text(
          formatRM(context, e.amount),
          key: const Key('exp.detail.amount'),
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: AppSpacing.sm),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(categoryIcon(e.category, book), color: categoryColor(e.category)),
          title: Text(categoryLabel(context, e.category, book)),
          subtitle: Text(context.formatDate(e.spentOn)),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(e.isPersonal ? Icons.lock_outline : Icons.groups_outlined),
          title: Text(e.isPersonal ? l10n.expScopePersonalLong : l10n.expScopeFamilyLong),
          subtitle: Text(
            [
              if (!e.isPersonal && e.paidBy != null) l10n.expPaidByName(names[e.paidBy] ?? '?'),
              l10n.expRecordedBy(names[e.createdBy] ?? '?'),
            ].join(' · '),
          ),
        ),
        if (recurring != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.repeat),
            title: Text(repeatLabel(context, recurring.every)),
            subtitle: Text(l10n.expNextOn(context.formatDate(recurring.nextOn))),
          ),
        if (e.isSplit) ...[
          const Divider(),
          Text(l10n.expSplitBetween, style: theme.textTheme.titleSmall),
          for (final s in e.shares)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(s.userId == e.paidBy ? Icons.check_circle_outline : Icons.person_outline),
              title: Text(names[s.userId] ?? '?'),
              subtitle: s.userId == e.paidBy ? Text(l10n.expPaidFirst) : null,
              trailing: Text(formatRM(context, s.amount)),
            ),
        ],
        if (e.note != null) ...[const Divider(), Text(e.note!)],
        if (e.receiptPaths.isNotEmpty) ...[
          const Divider(),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final p in e.receiptPaths)
                InkWell(
                  onTap: () => showExpenseReceipt(context, p),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(width: 88, height: 88, child: ExpenseReceiptImage(path: p)),
                  ),
                ),
            ],
          ),
        ],
        if (canEdit) ...[
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('exp.detail.delete'),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(l10n.actionDelete),
                  style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
                  onPressed: () => _delete(context, ref),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: FilledButton.icon(
                  key: const Key('exp.detail.edit'),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(l10n.expEdit),
                  onPressed: () {
                    Navigator.of(context).pop();
                    if (parent.mounted) showExpenseForm(parent, familyId: familyId, book: book, existing: e);
                  },
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
