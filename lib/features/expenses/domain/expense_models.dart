/// Family expenses (Belanja Keluarga). Amounts are in sen (int).
library;

import '../../collections/domain/collection_models.dart' show sen;

enum ExpenseScope {
  family('family'),
  personal('personal');

  const ExpenseScope(this.key);
  final String key;

  static ExpenseScope parse(Object? v) => v == 'personal' ? personal : family;
}

/// Categories every family has.
enum BuiltinCategory { food, bills, education, health, transport, charity, other }

/// A category: a built-in key or one of the family's own (by id).
class CategoryRef {
  const CategoryRef.builtin(BuiltinCategory this.builtin) : customId = null;
  const CategoryRef.custom(String this.customId) : builtin = null;

  factory CategoryRef.of(Object? key, Object? id) {
    if (id is String) return CategoryRef.custom(id);
    return CategoryRef.builtin(
      BuiltinCategory.values.firstWhere((b) => b.name == key, orElse: () => BuiltinCategory.other),
    );
  }

  final BuiltinCategory? builtin;
  final String? customId;

  /// Stable key (`food`, `c:<uuid>`).
  String get key => builtin?.name ?? 'c:$customId';

  @override
  bool operator ==(Object other) => other is CategoryRef && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

class CustomCategory {
  const CustomCategory({required this.id, required this.name, this.icon = 'label', this.deleted = false});

  factory CustomCategory.fromJson(Map<String, dynamic> j) => CustomCategory(
    id: j['id'] as String,
    name: j['name'] as String,
    icon: (j['icon'] as String?) ?? 'label',
    deleted: j['deleted_at'] != null,
  );

  final String id;
  final String name;
  final String icon;
  final bool deleted;
}

class ExpenseShare {
  const ExpenseShare(this.userId, this.amount);
  final String userId;
  final int amount;
}

class Expense {
  const Expense({
    required this.id,
    required this.familyId,
    required this.scope,
    required this.amount,
    required this.spentOn,
    required this.category,
    required this.description,
    this.note,
    this.paidBy,
    this.receiptPaths = const [],
    this.recurringId,
    this.createdBy,
    this.revision = 1,
    this.shares = const [],
  });

  factory Expense.fromJson(Map<String, dynamic> j) => Expense(
    id: j['id'] as String,
    familyId: j['family_id'] as String,
    scope: ExpenseScope.parse(j['scope']),
    amount: sen(j['amount']),
    spentOn: DateTime.parse(j['spent_on'] as String),
    category: CategoryRef.of(j['category'], j['category_id']),
    description: j['description'] as String,
    note: j['note'] as String?,
    paidBy: j['paid_by'] as String?,
    receiptPaths: [for (final p in (j['receipt_paths'] as List?) ?? const []) p as String],
    recurringId: j['recurring_id'] as String?,
    createdBy: j['created_by'] as String?,
    revision: (j['revision'] as num?)?.toInt() ?? 1,
    shares: [
      for (final s in (j['expense_shares'] as List?) ?? const [])
        ExpenseShare((s as Map)['user_id'] as String, sen(s['amount'])),
    ],
  );

  static const select = '*, expense_shares(user_id, amount)';

  final String id;
  final String familyId;
  final ExpenseScope scope;
  final int amount;
  final DateTime spentOn;
  final CategoryRef category;
  final String description;
  final String? note;
  final String? paidBy;
  final List<String> receiptPaths;
  final String? recurringId;
  final String? createdBy;
  final int revision;
  final List<ExpenseShare> shares;

  bool get isSplit => shares.isNotEmpty;
  bool get isPersonal => scope == ExpenseScope.personal;
}

class ExpenseBudget {
  const ExpenseBudget(this.category, this.amount);

  factory ExpenseBudget.fromJson(Map<String, dynamic> j) =>
      ExpenseBudget(CategoryRef.of(j['category'], j['category_id']), sen(j['amount']));

  final CategoryRef category;
  final int amount;
}

class Settlement {
  const Settlement({
    required this.id,
    required this.from,
    required this.to,
    required this.amount,
    required this.settledOn,
    this.note,
    this.createdBy,
  });

  factory Settlement.fromJson(Map<String, dynamic> j) => Settlement(
    id: j['id'] as String,
    from: j['from_user'] as String,
    to: j['to_user'] as String,
    amount: sen(j['amount']),
    settledOn: DateTime.parse(j['settled_on'] as String),
    note: j['note'] as String?,
    createdBy: j['created_by'] as String?,
  );

  final String id;
  final String from;
  final String to;
  final int amount;
  final DateTime settledOn;
  final String? note;
  final String? createdBy;
}

/// [from] owes [to] [amount].
class Balance {
  const Balance(this.from, this.to, this.amount);

  factory Balance.fromJson(Map<String, dynamic> j) =>
      Balance(j['from_user'] as String, j['to_user'] as String, sen(j['amount']));

  final String from;
  final String to;
  final int amount;
}

enum RepeatEvery {
  weekly('weekly'),
  monthly('monthly'),
  yearly('yearly');

  const RepeatEvery(this.key);
  final String key;

  static RepeatEvery parse(Object? v) => values.firstWhere((r) => r.key == v, orElse: () => monthly);
}

class RecurringExpense {
  const RecurringExpense({
    required this.id,
    required this.scope,
    required this.amount,
    required this.category,
    required this.description,
    required this.every,
    required this.nextOn,
    this.active = true,
    this.createdBy,
  });

  factory RecurringExpense.fromJson(Map<String, dynamic> j) => RecurringExpense(
    id: j['id'] as String,
    scope: ExpenseScope.parse(j['scope']),
    amount: sen(j['amount']),
    category: CategoryRef.of(j['category'], j['category_id']),
    description: j['description'] as String,
    every: RepeatEvery.parse(j['frequency']),
    nextOn: DateTime.parse(j['next_on'] as String),
    active: (j['active'] as bool?) ?? true,
    createdBy: j['created_by'] as String?,
  );

  final String id;
  final ExpenseScope scope;
  final int amount;
  final CategoryRef category;
  final String description;
  final RepeatEvery every;
  final DateTime nextOn;
  final bool active;
  final String? createdBy;
}

/// Money spent from one of the family's collections (kutipan), shown
/// alongside expenses (read-only).
class CollectionSpend {
  const CollectionSpend({
    required this.id,
    required this.collectionId,
    required this.collectionTitle,
    required this.amount,
    required this.spentOn,
    required this.description,
  });

  factory CollectionSpend.fromJson(Map<String, dynamic> j) => CollectionSpend(
    id: j['id'] as String,
    collectionId: j['collection_id'] as String,
    collectionTitle: ((j['collections'] as Map?)?['title'] as String?) ?? '',
    amount: sen(j['amount']),
    spentOn: DateTime.parse(j['spent_on'] as String),
    description: j['description'] as String,
  );

  static const select = 'id, collection_id, amount, spent_on, description, collections!inner(family_id, title)';

  final String id;
  final String collectionId;
  final String collectionTitle;
  final int amount;
  final DateTime spentOn;
  final String description;
}

/// Everything the expenses screen shows for a range of months.
class ExpenseBook {
  const ExpenseBook({
    this.expenses = const [],
    this.categories = const [],
    this.budgets = const [],
    this.recurring = const [],
    this.collectionSpends = const [],
  });

  final List<Expense> expenses;
  final List<CustomCategory> categories;
  final List<ExpenseBudget> budgets;
  final List<RecurringExpense> recurring;
  final List<CollectionSpend> collectionSpends;

  CustomCategory? custom(String? id) => categories.where((c) => c.id == id).firstOrNull;

  int? budgetFor(CategoryRef c) => budgets.where((b) => b.category == c).firstOrNull?.amount;
}

// ------------------------------------------------------------------ logic

/// Which expenses the list shows.
enum ScopeFilter { all, family, personal }

DateTime monthOf(DateTime d) => DateTime(d.year, d.month);

bool inMonth(DateTime d, DateTime month) => d.year == month.year && d.month == month.month;

Iterable<Expense> filterExpenses(
  Iterable<Expense> list, {
  required DateTime month,
  ScopeFilter scope = ScopeFilter.all,
}) => list.where(
  (e) =>
      inMonth(e.spentOn, month) &&
      switch (scope) {
        ScopeFilter.all => true,
        ScopeFilter.family => e.scope == ExpenseScope.family,
        ScopeFilter.personal => e.scope == ExpenseScope.personal,
      },
);

/// Total per category, largest first.
List<(CategoryRef, int)> totalsByCategory(Iterable<Expense> list) {
  final m = <CategoryRef, int>{};
  for (final e in list) {
    m[e.category] = (m[e.category] ?? 0) + e.amount;
  }
  return m.entries.map((e) => (e.key, e.value)).toList()..sort((a, b) => b.$2.compareTo(a.$2));
}

/// Totals of the [count] months ending with [month] (oldest first).
List<(DateTime, int)> monthlyTotals(
  Iterable<Expense> list,
  DateTime month, {
  int count = 6,
  ScopeFilter scope = ScopeFilter.all,
}) => [
  for (var i = count - 1; i >= 0; i--)
    (
      DateTime(month.year, month.month - i),
      filterExpenses(list, month: DateTime(month.year, month.month - i), scope: scope).fold(0, (s, e) => s + e.amount),
    ),
];

/// Family spending this month on [category] (what budgets count).
int familySpent(Iterable<Expense> list, CategoryRef category, DateTime month) => filterExpenses(
  list,
  month: month,
  scope: ScopeFilter.family,
).where((e) => e.category == category).fold(0, (s, e) => s + e.amount);

/// Splits [total] sen evenly; the first people get the leftover sen.
Map<String, int> splitEvenly(int total, List<String> userIds) {
  if (userIds.isEmpty) return const {};
  final base = total ~/ userIds.length;
  var left = total - base * userIds.length;
  return {for (final u in userIds) u: base + (left-- > 0 ? 1 : 0)};
}

/// CSV (Excel-friendly: BOM, quoted text, dot decimals).
String expensesCsv(
  Iterable<Expense> list, {
  required List<String> header,
  required String Function(CategoryRef) categoryName,
  required String Function(String?) personName,
  required String Function(ExpenseScope) scopeName,
}) {
  String q(String s) => '"${s.replaceAll('"', '""')}"';
  String d(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  final rows = [
    header.map(q).join(','),
    for (final e in list)
      [
        d(e.spentOn),
        q(e.description),
        q(categoryName(e.category)),
        (e.amount / 100).toStringAsFixed(2),
        q(scopeName(e.scope)),
        q(e.isPersonal ? '' : personName(e.paidBy)),
        q(e.note ?? ''),
      ].join(','),
  ];
  return '\uFEFF${rows.join('\r\n')}\r\n';
}
