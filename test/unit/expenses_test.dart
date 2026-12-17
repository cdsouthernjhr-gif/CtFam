import 'package:familysync/features/expenses/domain/expense_models.dart';
import 'package:familysync/features/expenses/presentation/expense_settings_screen.dart' show nextOccurrence;
import 'package:flutter_test/flutter_test.dart';

Expense _e(
  String id,
  int amount,
  DateTime on, {
  BuiltinCategory cat = BuiltinCategory.food,
  ExpenseScope scope = ExpenseScope.family,
}) => Expense(
  id: id,
  familyId: 'F1',
  scope: scope,
  amount: amount,
  spentOn: on,
  category: CategoryRef.builtin(cat),
  description: id,
);

void main() {
  test('parses rows from the server', () {
    final e = Expense.fromJson({
      'id': 'e1',
      'family_id': 'F1',
      'scope': 'family',
      'amount': 300.5,
      'spent_on': '2026-12-17',
      'category': null,
      'category_id': 'c1',
      'description': 'Sewa',
      'paid_by': 'u1',
      'receipt_paths': ['F1/e1/a.jpg'],
      'revision': 2,
      'expense_shares': [
        {'user_id': 'u1', 'amount': 150.25},
        {'user_id': 'u2', 'amount': 150.25},
      ],
    });
    expect(e.amount, 30050);
    expect(e.category, const CategoryRef.custom('c1'));
    expect(e.category.key, 'c:c1');
    expect(e.isSplit, isTrue);
    expect(e.shares.last.amount, 15025);
    expect(e.receiptPaths, ['F1/e1/a.jpg']);
    expect(CategoryRef.of('bills', null), const CategoryRef.builtin(BuiltinCategory.bills));
    expect(CategoryRef.of('unknown', null).builtin, BuiltinCategory.other);
    expect(Balance.fromJson({'from_user': 'a', 'to_user': 'b', 'amount': 12}).amount, 1200);
  });

  test('split evenly hands out the leftover sen', () {
    expect(splitEvenly(10000, ['a', 'b', 'c']), {'a': 3334, 'b': 3333, 'c': 3333});
    expect(splitEvenly(10000, ['a', 'b']), {'a': 5000, 'b': 5000});
    expect(splitEvenly(5, const []), isEmpty);
    expect(splitEvenly(1, ['a', 'b']).values.fold<int>(0, (s, v) => s + v), 1);
  });

  test('month filter, totals by category, trend, budgets', () {
    final dec = DateTime(2026, 12);
    final list = [
      _e('a', 1000, DateTime(2026, 12, 1)),
      _e('b', 500, DateTime(2026, 12, 3), cat: BuiltinCategory.bills),
      _e('c', 2000, DateTime(2026, 12, 9)),
      _e('p', 700, DateTime(2026, 12, 9), scope: ExpenseScope.personal),
      _e('n', 900, DateTime(2026, 11, 30)),
      _e('j', 100, DateTime(2026, 7, 1)),
    ];
    expect(filterExpenses(list, month: dec).length, 4);
    expect(filterExpenses(list, month: dec, scope: ScopeFilter.personal).single.id, 'p');
    expect(filterExpenses(list, month: dec, scope: ScopeFilter.family).length, 3);
    final totals = totalsByCategory(filterExpenses(list, month: dec));
    expect(totals.first, (const CategoryRef.builtin(BuiltinCategory.food), 3700));
    expect(totals.last.$2, 500);
    final trend = monthlyTotals(list, dec);
    expect(trend.length, 6);
    expect(trend.first.$1, DateTime(2026, 7));
    expect(trend.first.$2, 100);
    expect(trend[4].$2, 900);
    expect(trend.last.$2, 4200);
    expect(
      familySpent(list, const CategoryRef.builtin(BuiltinCategory.food), dec),
      3000,
      reason: 'personal not counted',
    );
    // across the new year
    expect(monthlyTotals(list, DateTime(2027, 2), count: 3).map((t) => t.$1), [
      DateTime(2026, 12),
      DateTime(2027),
      DateTime(2027, 2),
    ]);
  });

  test('CSV for Excel', () {
    final csv = expensesCsv(
      [
        _e('Beras "Cap Rambutan"', 1250, DateTime(2026, 12, 1)),
        _e('Kopi', 450, DateTime(2026, 12, 2), scope: ExpenseScope.personal),
      ],
      header: ['Tarikh', 'Perkara', 'Kategori', 'Jumlah', 'Jenis', 'Dibayar oleh', 'Nota'],
      categoryName: (c) => c.key,
      personName: (id) => id ?? '-',
      scopeName: (s) => s.key,
    );
    final lines = csv.split('\r\n');
    expect(csv.startsWith('\uFEFF'), isTrue);
    expect(lines[1], '2026-12-01,"Beras ""Cap Rambutan""","food",12.50,"family","-",""');
    expect(lines[2], '2026-12-02,"Kopi","food",4.50,"personal","",""');
  });

  test('resuming a recurring expense picks the next date on or after today', () {
    final today = DateTime(2026, 12, 17);
    expect(nextOccurrence(DateTime(2026, 10, 31), RepeatEvery.monthly, today), DateTime(2026, 12, 31));
    expect(nextOccurrence(DateTime(2026, 12, 1), RepeatEvery.weekly, today), DateTime(2026, 12, 22));
    expect(nextOccurrence(DateTime(2024, 2, 29), RepeatEvery.yearly, today), DateTime(2027, 2, 28));
    expect(nextOccurrence(DateTime(2026, 12, 20), RepeatEvery.monthly, today), DateTime(2026, 12, 20));
  });
}
