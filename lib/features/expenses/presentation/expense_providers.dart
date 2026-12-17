import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/l10n_ext.dart';
import '../../../shared/providers/session_controller.dart';
import '../../family/domain/family_models.dart';
import '../../family/presentation/family_providers.dart';
import '../../family_tree/presentation/person_screen.dart' show adminOfFamilyProvider;
import '../data/expense_repository.dart';
import '../domain/expense_models.dart';

class ExpenseMonthNotifier extends Notifier<DateTime> {
  @override
  DateTime build() => monthOf(DateTime.now());

  void set(DateTime month) => state = monthOf(month);
  void shift(int months) => state = DateTime(state.year, state.month + months);
}

final expenseMonthProvider = NotifierProvider<ExpenseMonthNotifier, DateTime>(ExpenseMonthNotifier.new);

class ScopeFilterNotifier extends Notifier<ScopeFilter> {
  @override
  ScopeFilter build() => ScopeFilter.all;

  void set(ScopeFilter f) => state = f;
}

final expenseScopeFilterProvider = NotifierProvider<ScopeFilterNotifier, ScopeFilter>(ScopeFilterNotifier.new);

class IncludeCollectionsNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool v) => state = v;
}

final includeCollectionSpendsProvider = NotifierProvider<IncludeCollectionsNotifier, bool>(
  IncludeCollectionsNotifier.new,
);

typedef ExpenseQuery = ({String familyId, DateTime month});

/// The month and the five before it (for the trend chart).
final expenseBookProvider = FutureProvider.autoDispose.family<ExpenseBook, ExpenseQuery>(
  (ref, q) => ref
      .watch(expenseRepositoryProvider)
      .load(q.familyId, from: DateTime(q.month.year, q.month.month - 5), to: DateTime(q.month.year, q.month.month + 1)),
);

final expenseBalancesProvider = FutureProvider.autoDispose.family<List<Balance>, String>(
  (ref, familyId) => ref.watch(expenseRepositoryProvider).balances(familyId),
);

final expenseSettlementsProvider = FutureProvider.autoDispose.family<List<Settlement>, String>(
  (ref, familyId) => ref.watch(expenseRepositoryProvider).settlements(familyId),
);

/// Refreshes everything after a change.
void refreshExpenses(WidgetRef ref) {
  ref
    ..invalidate(expenseBookProvider)
    ..invalidate(expenseBalancesProvider)
    ..invalidate(expenseSettlementsProvider);
}

/// Names of the family's members by user id.
final memberNamesProvider = Provider.autoDispose.family<Map<String, String>, String>((ref, familyId) {
  final members = ref.watch(familyMembersProvider(familyId)).value ?? const <FamilyMember>[];
  return {for (final m in members) m.userId: m.displayName};
});

/// Active members (who can pay, share and settle).
final activeMembersProvider = Provider.autoDispose.family<List<FamilyMember>, String>((ref, familyId) {
  final members = ref.watch(familyMembersProvider(familyId)).value ?? const <FamilyMember>[];
  return members.where((m) => m.status == MemberStatus.active).toList();
});

/// May I edit / delete this expense (6a)?
final canEditExpenseProvider = Provider.autoDispose.family<bool, Expense>((ref, e) {
  final me = ref.watch(currentUserIdProvider);
  if (e.createdBy == me) return true;
  return e.scope == ExpenseScope.family && ref.watch(adminOfFamilyProvider(e.familyId));
});

// ------------------------------------------------------------------ labels, icons, colours

const _builtinIcons = {
  BuiltinCategory.food: Icons.shopping_basket_outlined,
  BuiltinCategory.bills: Icons.receipt_long_outlined,
  BuiltinCategory.education: Icons.school_outlined,
  BuiltinCategory.health: Icons.local_hospital_outlined,
  BuiltinCategory.transport: Icons.directions_car_outlined,
  BuiltinCategory.charity: Icons.volunteer_activism_outlined,
  BuiltinCategory.other: Icons.category_outlined,
};

/// Icons a family can give its own categories.
const customCategoryIcons = {
  'label': Icons.label_outline,
  'home': Icons.home_outlined,
  'child_care': Icons.child_care,
  'pets': Icons.pets,
  'restaurant': Icons.restaurant,
  'shopping_bag': Icons.shopping_bag_outlined,
  'phone': Icons.phone_android,
  'celebration': Icons.celebration_outlined,
  'sports': Icons.sports_soccer,
  'travel': Icons.flight_outlined,
  'savings': Icons.savings_outlined,
  'mosque': Icons.mosque_outlined,
};

const _palette = [
  Color(0xFF2E7D32),
  Color(0xFF1565C0),
  Color(0xFF6A1B9A),
  Color(0xFFC62828),
  Color(0xFFEF6C00),
  Color(0xFF00838F),
  Color(0xFF6D4C41),
  Color(0xFFAD1457),
  Color(0xFF558B2F),
  Color(0xFF283593),
  Color(0xFF9E9D24),
  Color(0xFF4E342E),
];

/// Colour used for a category in charts.
Color categoryColor(CategoryRef c) {
  if (c.builtin != null) return _palette[c.builtin!.index];
  final h = c.customId!.codeUnits.fold<int>(7, (s, u) => (s * 31 + u) & 0x7fffffff);
  return _palette[7 + h % (_palette.length - 7)];
}

/// Colour for collection spending (kutipan).
const collectionSpendColor = Color(0xFF78909C);

IconData categoryIcon(CategoryRef c, ExpenseBook book) => c.builtin != null
    ? _builtinIcons[c.builtin!]!
    : customCategoryIcons[book.custom(c.customId)?.icon] ?? Icons.label_outline;

String builtinCategoryLabel(BuildContext context, BuiltinCategory b) {
  final l10n = context.l10n;
  return switch (b) {
    BuiltinCategory.food => l10n.expCatFood,
    BuiltinCategory.bills => l10n.expCatBills,
    BuiltinCategory.education => l10n.expCatEducation,
    BuiltinCategory.health => l10n.expCatHealth,
    BuiltinCategory.transport => l10n.expCatTransport,
    BuiltinCategory.charity => l10n.expCatCharity,
    BuiltinCategory.other => l10n.expCatOther,
  };
}

String categoryLabel(BuildContext context, CategoryRef c, ExpenseBook book) =>
    c.builtin != null ? builtinCategoryLabel(context, c.builtin!) : book.custom(c.customId)?.name ?? '?';

String repeatLabel(BuildContext context, RepeatEvery r) {
  final l10n = context.l10n;
  return switch (r) {
    RepeatEvery.weekly => l10n.expRepeatWeekly,
    RepeatEvery.monthly => l10n.expRepeatMonthly,
    RepeatEvery.yearly => l10n.expRepeatYearly,
  };
}

/// Receipt image from the private bucket.
class ExpenseReceiptImage extends ConsumerWidget {
  const ExpenseReceiptImage({required this.path, this.fit = BoxFit.cover, super.key});

  final String path;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(signedUrlProvider((bucket: ExpenseRepository.receiptBucket, path: path)));
    final scheme = Theme.of(context).colorScheme;
    return url.maybeWhen(
      data: (u) => Image.network(
        u,
        fit: fit,
        errorBuilder: (_, _, _) => ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: Icon(Icons.broken_image_outlined, color: scheme.outline),
        ),
      ),
      orElse: () => ColoredBox(color: scheme.surfaceContainerHighest),
    );
  }
}

Future<void> showExpenseReceipt(BuildContext context, String path) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (ctx) => Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(ctx.l10n.receipt)),
      body: InteractiveViewer(
        maxScale: 5,
        child: Center(
          child: ExpenseReceiptImage(path: path, fit: BoxFit.contain),
        ),
      ),
    ),
  ),
);
