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

/// Who owes whom from split family expenses, and settling up (4a).
class ExpenseBalancesScreen extends ConsumerWidget {
  const ExpenseBalancesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final familyId = ref.watch(activeFamilyIdProvider);
    if (familyId == null) return const Scaffold(body: LoadingView());
    final me = ref.watch(currentUserIdProvider);
    final admin = ref.watch(adminOfFamilyProvider(familyId));
    final names = ref.watch(memberNamesProvider(familyId));
    final balances = ref.watch(expenseBalancesProvider(familyId));
    final settlements = ref.watch(expenseSettlementsProvider(familyId)).value ?? const <Settlement>[];
    String name(String id) => id == me ? l10n.you : names[id] ?? '?';

    return Scaffold(
      appBar: AppBar(title: Text(l10n.expBalancesTitle)),
      body: AsyncValueView(
        value: balances,
        onRetry: () => ref.invalidate(expenseBalancesProvider(familyId)),
        data: (list) => RefreshIndicator(
          onRefresh: () {
            ref.invalidate(expenseSettlementsProvider(familyId));
            return ref.refresh(expenseBalancesProvider(familyId).future);
          },
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              Text(l10n.expBalancesHint, style: theme.textTheme.bodySmall),
              const SizedBox(height: AppSpacing.sm),
              if (list.isEmpty)
                MessageView(icon: Icons.celebration_outlined, title: l10n.expAllSettled)
              else
                for (final b in list)
                  Card(
                    key: Key('balance-${b.from}-${b.to}'),
                    child: ListTile(
                      leading: Icon(
                        Icons.arrow_forward,
                        color: b.from == me
                            ? theme.colorScheme.error
                            : b.to == me
                            ? theme.colorScheme.primary
                            : null,
                      ),
                      title: Text(l10n.expOwes(name(b.from), name(b.to))),
                      subtitle: Text(formatRM(context, b.amount), style: theme.textTheme.titleMedium),
                      trailing: b.from == me || b.to == me || admin
                          ? FilledButton.tonal(
                              style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
                              key: Key('settle-${b.from}-${b.to}'),
                              onPressed: () => _settle(context, ref, familyId, b, name),
                              child: Text(l10n.expSettle),
                            )
                          : null,
                    ),
                  ),
              if (settlements.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                Text(l10n.expSettlementHistory, style: theme.textTheme.titleSmall),
                for (final s in settlements)
                  ListTile(
                    key: Key('settlement-${s.id}'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.check_circle_outline),
                    title: Text(l10n.expPaidBack(name(s.from), name(s.to))),
                    subtitle: Text(
                      [context.formatDate(s.settledOn), if (s.note != null) s.note!].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(formatRM(context, s.amount)),
                        if (s.createdBy == me || admin)
                          IconButton(
                            key: Key('settlement.delete-${s.id}'),
                            tooltip: l10n.actionDelete,
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              final ok = await confirmDialog(
                                context,
                                title: l10n.expSettlementDeleteTitle,
                                message: l10n.expSettlementDeleteMessage,
                                confirmLabel: l10n.actionDelete,
                                destructive: true,
                              );
                              if (!ok) return;
                              try {
                                await ref.read(expenseRepositoryProvider).deleteSettlement(s.id);
                                refreshExpenses(ref);
                              } catch (e) {
                                if (context.mounted) context.showError(e);
                              }
                            },
                          ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _settle(
    BuildContext context,
    WidgetRef ref,
    String familyId,
    Balance b,
    String Function(String) name,
  ) async {
    final l10n = context.l10n;
    final amount = TextEditingController(text: amountText(b.amount));
    final note = TextEditingController();
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.expSettleTitle),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.expSettleMessage(name(b.from), name(b.to))),
              TextFormField(
                key: const Key('settle.amount'),
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: l10n.collectionAmount, prefixText: 'RM '),
                validator: (v) {
                  final a = parseAmount(v ?? '');
                  if (a == null) return l10n.collectionAmountInvalid;
                  return a > b.amount ? l10n.expSettleTooMuch : null;
                },
              ),
              TextField(
                controller: note,
                maxLength: 300,
                decoration: InputDecoration(labelText: l10n.collectionNote),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(l10n.actionCancel)),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
            key: const Key('settle.confirm'),
            onPressed: () {
              if (form.currentState!.validate()) Navigator.of(ctx).pop(true);
            },
            child: Text(l10n.expSettle),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref
          .read(expenseRepositoryProvider)
          .settle(
            familyId: familyId,
            from: b.from,
            to: b.to,
            amount: parseAmount(amount.text)!,
            on: DateTime.now(),
            note: note.text,
          );
      refreshExpenses(ref);
      if (context.mounted) context.showMessage(l10n.expSettled);
    } catch (e) {
      if (context.mounted) context.showError(e);
    }
  }
}
