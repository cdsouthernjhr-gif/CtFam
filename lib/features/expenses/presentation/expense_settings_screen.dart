import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../core/widgets/dialogs.dart';
import '../../../core/widgets/state_views.dart';
import '../../../shared/providers/session_controller.dart';
import '../../collections/domain/collection_models.dart' show parseAmount;
import '../../collections/presentation/collection_providers.dart' show amountText, formatRM;
import '../../family_tree/presentation/person_screen.dart' show adminOfFamilyProvider;
import '../data/expense_repository.dart';
import '../domain/expense_models.dart';
import 'expense_providers.dart';

/// Budgets, the family's own categories and recurring expenses.
class ExpenseSettingsScreen extends ConsumerWidget {
  const ExpenseSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final familyId = ref.watch(activeFamilyIdProvider);
    if (familyId == null) return const Scaffold(body: LoadingView());
    final query = (familyId: familyId, month: ref.watch(expenseMonthProvider));
    final book = ref.watch(expenseBookProvider(query));
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.expSettingsTitle),
          bottom: TabBar(
            tabs: [
              Tab(key: const Key('exp.tab.budgets'), text: l10n.expBudgets),
              Tab(key: const Key('exp.tab.categories'), text: l10n.expCategories),
              Tab(key: const Key('exp.tab.recurring'), text: l10n.expRecurringTab),
            ],
          ),
        ),
        body: AsyncValueView(
          value: book,
          onRetry: () => ref.invalidate(expenseBookProvider(query)),
          data: (b) => TabBarView(
            children: [
              _Budgets(familyId: familyId, book: b),
              _Categories(familyId: familyId, book: b),
              _Recurring(familyId: familyId, book: b),
            ],
          ),
        ),
      ),
    );
  }
}

List<CategoryRef> _activeCategories(ExpenseBook book) => [
  for (final b in BuiltinCategory.values) CategoryRef.builtin(b),
  for (final c in book.categories)
    if (!c.deleted) CategoryRef.custom(c.id),
];

class _Budgets extends ConsumerWidget {
  const _Budgets({required this.familyId, required this.book});

  final String familyId;
  final ExpenseBook book;

  Future<void> _edit(BuildContext context, WidgetRef ref, CategoryRef c) async {
    final l10n = context.l10n;
    final current = book.budgetFor(c);
    final ctrl = TextEditingController(text: current == null ? '' : amountText(current));
    final form = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.expBudgetFor(categoryLabel(context, c, book))),
        content: Form(
          key: form,
          child: TextFormField(
            key: const Key('budget.amount'),
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: l10n.expBudgetMonthly,
              prefixText: 'RM ',
              helperText: l10n.expBudgetClearHint,
            ),
            validator: (v) => (v ?? '').trim().isEmpty || parseAmount(v!) != null ? null : l10n.collectionAmountInvalid,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(l10n.actionCancel)),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
            key: const Key('budget.save'),
            onPressed: () {
              if (form.currentState!.validate()) Navigator.of(ctx).pop(ctrl.text);
            },
            child: Text(l10n.actionSave),
          ),
        ],
      ),
    );
    if (result == null || !context.mounted) return;
    try {
      await ref
          .read(expenseRepositoryProvider)
          .setBudget(familyId, c, result.trim().isEmpty ? null : parseAmount(result));
      refreshExpenses(ref);
      if (context.mounted) context.showMessage(l10n.saved);
    } catch (e) {
      if (context.mounted) context.showError(e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final admin = ref.watch(adminOfFamilyProvider(familyId));
    final total = book.budgets
        .where((b) => b.category.customId == null || book.custom(b.category.customId)?.deleted == false)
        .fold<int>(0, (s, b) => s + b.amount);
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        Text(admin ? l10n.expBudgetsHint : l10n.expBudgetsAdminOnly, style: Theme.of(context).textTheme.bodySmall),
        if (total > 0)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(l10n.expBudgetTotal(formatRM(context, total)), style: Theme.of(context).textTheme.titleSmall),
          ),
        for (final c in _activeCategories(book))
          ListTile(
            key: Key('budget-${c.key}'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(categoryIcon(c, book), color: categoryColor(c)),
            title: Text(categoryLabel(context, c, book)),
            subtitle: Text(
              book.budgetFor(c) == null ? l10n.expNoBudget : l10n.expPerMonth(formatRM(context, book.budgetFor(c)!)),
            ),
            trailing: admin ? const Icon(Icons.edit_outlined) : null,
            onTap: admin ? () => _edit(context, ref, c) : null,
          ),
      ],
    );
  }
}

class _Categories extends ConsumerWidget {
  const _Categories({required this.familyId, required this.book});

  final String familyId;
  final ExpenseBook book;

  Future<void> _edit(BuildContext context, WidgetRef ref, CustomCategory? existing) async {
    final l10n = context.l10n;
    final name = TextEditingController(text: existing?.name ?? '');
    var icon = existing?.icon ?? 'label';
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(existing == null ? l10n.expCategoryAdd : l10n.expCategoryEdit),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const Key('category.name'),
                  controller: name,
                  autofocus: true,
                  maxLength: 40,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(labelText: l10n.expCategoryName),
                  validator: (v) => (v ?? '').trim().isEmpty ? l10n.validationRequired : null,
                ),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final e in customCategoryIcons.entries)
                      ChoiceChip(
                        key: Key('category.icon-${e.key}'),
                        label: Icon(e.value, size: 20),
                        selected: icon == e.key,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => icon = e.key),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(l10n.actionCancel)),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
              key: const Key('category.save'),
              onPressed: () {
                if (form.currentState!.validate()) Navigator.of(ctx).pop(true);
              },
              child: Text(l10n.actionSave),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref
          .read(expenseRepositoryProvider)
          .saveCategory(id: existing?.id ?? ExpenseRepository.newId(), familyId: familyId, name: name.text, icon: icon);
      refreshExpenses(ref);
    } catch (e) {
      if (context.mounted) context.showError(e);
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, CustomCategory c) async {
    final l10n = context.l10n;
    final ok = await confirmDialog(
      context,
      title: l10n.expCategoryDeleteTitle(c.name),
      message: l10n.expCategoryDeleteMessage,
      confirmLabel: l10n.actionDelete,
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref.read(expenseRepositoryProvider).deleteCategory(c.id);
      refreshExpenses(ref);
    } catch (e) {
      if (context.mounted) context.showError(e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final admin = ref.watch(adminOfFamilyProvider(familyId));
    final custom = book.categories.where((c) => !c.deleted).toList();
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        Text(l10n.expCategoriesBuiltin, style: Theme.of(context).textTheme.titleSmall),
        for (final b in BuiltinCategory.values)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(categoryIcon(CategoryRef.builtin(b), book), color: categoryColor(CategoryRef.builtin(b))),
            title: Text(builtinCategoryLabel(context, b)),
          ),
        const Divider(),
        Row(
          children: [
            Expanded(child: Text(l10n.expCategoriesOwn, style: Theme.of(context).textTheme.titleSmall)),
            if (admin)
              TextButton.icon(
                key: const Key('category.add'),
                icon: const Icon(Icons.add),
                label: Text(l10n.expCategoryAdd),
                onPressed: () => _edit(context, ref, null),
              ),
          ],
        ),
        if (custom.isEmpty)
          Text(
            admin ? l10n.expCategoriesNone : l10n.expCategoriesAdminOnly,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        for (final c in custom)
          ListTile(
            key: Key('category-${c.id}'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(categoryIcon(CategoryRef.custom(c.id), book), color: categoryColor(CategoryRef.custom(c.id))),
            title: Text(c.name),
            trailing: admin
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l10n.expEdit,
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => _edit(context, ref, c),
                      ),
                      IconButton(
                        key: Key('category.delete-${c.id}'),
                        tooltip: l10n.actionDelete,
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _delete(context, ref, c),
                      ),
                    ],
                  )
                : null,
          ),
      ],
    );
  }
}

/// Next date on or after [today], stepping from [from].
DateTime nextOccurrence(DateTime from, RepeatEvery every, DateTime today) {
  var d = from;
  final anchor = from.day;
  while (d.isBefore(today)) {
    d = switch (every) {
      RepeatEvery.weekly => d.add(const Duration(days: 7)),
      RepeatEvery.monthly => _monthDay(d.year, d.month + 1, anchor),
      RepeatEvery.yearly => _monthDay(d.year + 1, d.month, anchor),
    };
  }
  return d;
}

DateTime _monthDay(int year, int month, int day) {
  final last = DateUtils.getDaysInMonth(DateTime(year, month).year, DateTime(year, month).month);
  return DateTime(year, month, day > last ? last : day);
}

class _Recurring extends ConsumerWidget {
  const _Recurring({required this.familyId, required this.book});

  final String familyId;
  final ExpenseBook book;

  Future<void> _setActive(BuildContext context, WidgetRef ref, RecurringExpense r, bool active) async {
    final today = DateUtils.dateOnly(DateTime.now());
    try {
      await ref
          .read(expenseRepositoryProvider)
          .saveRecurring(
            id: r.id,
            familyId: familyId,
            scope: r.scope,
            amount: r.amount,
            category: r.category,
            description: r.description,
            every: r.every,
            nextOn: active ? nextOccurrence(r.nextOn, r.every, today) : r.nextOn,
            active: active,
          );
      refreshExpenses(ref);
    } catch (e) {
      if (context.mounted) context.showError(e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final me = ref.watch(currentUserIdProvider);
    final admin = ref.watch(adminOfFamilyProvider(familyId));
    final names = ref.watch(memberNamesProvider(familyId));
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        Text(l10n.expRecurringHint, style: Theme.of(context).textTheme.bodySmall),
        if (book.recurring.isEmpty)
          MessageView(icon: Icons.repeat, title: l10n.expRecurringNone)
        else
          for (final r in book.recurring)
            Builder(
              builder: (context) {
                final canEdit = r.createdBy == me || (r.scope == ExpenseScope.family && admin);
                return Card(
                  key: Key('recurring-${r.id}'),
                  child: ListTile(
                    leading: Icon(categoryIcon(r.category, book), color: categoryColor(r.category)),
                    title: Row(
                      children: [
                        Flexible(child: Text(r.description, maxLines: 1, overflow: TextOverflow.ellipsis)),
                        if (r.scope == ExpenseScope.personal)
                          const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.lock_outline, size: 16)),
                      ],
                    ),
                    subtitle: Text(
                      [
                        '${formatRM(context, r.amount)} · ${repeatLabel(context, r.every)}',
                        r.active ? l10n.expNextOn(context.formatDate(r.nextOn)) : l10n.expPaused,
                        if (r.createdBy != me) names[r.createdBy] ?? '',
                      ].join('\n'),
                    ),
                    isThreeLine: true,
                    trailing: canEdit
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Switch(
                                key: Key('recurring.active-${r.id}'),
                                value: r.active,
                                onChanged: (v) => _setActive(context, ref, r, v),
                              ),
                              IconButton(
                                key: Key('recurring.delete-${r.id}'),
                                tooltip: l10n.actionDelete,
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () async {
                                  final ok = await confirmDialog(
                                    context,
                                    title: l10n.expRecurringDeleteTitle,
                                    message: l10n.expRecurringDeleteMessage,
                                    confirmLabel: l10n.actionDelete,
                                    destructive: true,
                                  );
                                  if (!ok) return;
                                  try {
                                    await ref.read(expenseRepositoryProvider).deleteRecurring(r.id);
                                    refreshExpenses(ref);
                                  } catch (e) {
                                    if (context.mounted) context.showError(e);
                                  }
                                },
                              ),
                            ],
                          )
                        : null,
                  ),
                );
              },
            ),
      ],
    );
  }
}
