import 'dart:convert';
import 'dart:typed_data';

import 'package:familysync/features/chat/presentation/chat_download.dart' show fileSaverProvider;
import 'package:familysync/features/expenses/data/expense_repository.dart';
import 'package:familysync/features/expenses/domain/expense_models.dart';
import 'package:familysync/features/expenses/presentation/expense_balances_screen.dart';
import 'package:familysync/features/expenses/presentation/expense_providers.dart';
import 'package:familysync/features/expenses/presentation/expense_settings_screen.dart';
import 'package:familysync/features/expenses/presentation/expenses_screen.dart';
import 'package:familysync/features/family/data/family_repository.dart';
import 'package:familysync/features/family/domain/family_models.dart';
import 'package:familysync/shared/providers/session_controller.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/pump_app.dart';

class _MockRepo extends Mock implements ExpenseRepository {}

class _MockFamily extends Mock implements FamilyRepository {}

FamilyMember _fm(String uid, String name, [FamilyRole role = FamilyRole.member]) =>
    FamilyMember(id: 'm-$uid', familyId: 'F1', userId: uid, role: role, status: MemberStatus.active, nickname: name);

Expense _e(
  String id,
  int amount, {
  DateTime? on,
  BuiltinCategory cat = BuiltinCategory.food,
  ExpenseScope scope = ExpenseScope.family,
  String createdBy = 'u1',
  String? paidBy,
  List<ExpenseShare> shares = const [],
}) => Expense(
  id: id,
  familyId: 'F1',
  scope: scope,
  amount: amount,
  spentOn: on ?? DateTime.now(),
  category: CategoryRef.builtin(cat),
  description: id,
  createdBy: createdBy,
  paidBy: scope == ExpenseScope.family ? (paidBy ?? createdBy) : null,
  shares: shares,
);

void main() {
  late _MockRepo repo;
  late _MockFamily family;
  late ExpenseBook book;
  late List<(String, Uint8List)> saved;

  setUpAll(() {
    registerFallbackValue(DateTime(2026));
    registerFallbackValue(ExpenseScope.family);
    registerFallbackValue(const CategoryRef.builtin(BuiltinCategory.food));
    registerFallbackValue(RepeatEvery.monthly);
  });

  setUp(() {
    repo = _MockRepo();
    family = _MockFamily();
    saved = [];
    book = ExpenseBook(
      expenses: [
        _e('Barang dapur', 25000, cat: BuiltinCategory.food),
        _e('Bil elektrik', 45000, cat: BuiltinCategory.bills, createdBy: 'u2'),
        _e('Kopi saya', 1200, scope: ExpenseScope.personal),
      ],
      budgets: const [ExpenseBudget(CategoryRef.builtin(BuiltinCategory.bills), 50000)],
      collectionSpends: [
        CollectionSpend(
          id: 'k1',
          collectionId: 'c1',
          collectionTitle: 'Kenduri',
          amount: 10000,
          spentOn: DateTime.now(),
          description: 'Khemah',
        ),
      ],
    );
    when(
      () => repo.load(
        any(),
        from: any(named: 'from'),
        to: any(named: 'to'),
      ),
    ).thenAnswer((_) async => book);
    when(() => repo.balances('F1')).thenAnswer((_) async => const [Balance('u3', 'u1', 3000)]);
    when(() => repo.settlements('F1')).thenAnswer((_) async => const []);
    when(() => family.members('F1'))
        .thenAnswer((_) async => [_fm('u1', 'Ayah', FamilyRole.owner), _fm('u2', 'Ibu'), _fm('u3', 'Anak')]);
    when(() => family.watchFamily(any())).thenAnswer((_) => const Stream.empty());
  });

  List<Override> overrides({FamilyRole role = FamilyRole.owner, String me = 'u1'}) => [
    expenseRepositoryProvider.overrideWithValue(repo),
    familyRepositoryProvider.overrideWithValue(family),
    fileSaverProvider.overrideWithValue(({required fileName, required bytes, required mimeType}) async {
      saved.add((fileName, bytes));
      return true;
    }),
    sessionControllerProvider.overrideWith(
      () => FixedSession(
        SessionState(
          status: SessionStatus.ready,
          user: fakeUser(me),
          activeFamilyId: 'F1',
          memberships: [
            MyMembership(
              familyId: 'F1',
              role: role,
              status: MemberStatus.active,
              family: const Family(id: 'F1', name: 'Keluarga'),
            ),
          ],
        ),
      ),
    ),
  ];

  Future<void> big(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  testWidgets('month summary, budget, filters and collection spending', (tester) async {
    await big(tester);
    await pumpLocalized(tester, const ExpensesScreen(), overrides: overrides());
    expect(find.text('Belanja Keluarga'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('exp.total'))).data, contains('712.00'));
    expect(find.byKey(const Key('exp.budget-bills')), findsOneWidget);
    expect(find.text('Baki RM50.00'), findsOneWidget);
    expect(find.text('Kopi saya'), findsOneWidget);

    await tester.tap(find.text('Peribadi').first);
    await tester.pumpAndSettle();
    expect(find.text('Barang dapur'), findsNothing);
    expect(find.text('Kopi saya'), findsOneWidget);
    expect(find.byKey(const Key('exp.budget-bills')), findsNothing, reason: 'budgets are for family spending');

    await tester.tap(find.text('Keluarga').first);
    await tester.pumpAndSettle();
    expect(find.text('Khemah'), findsNothing);
    await tester.tap(find.byKey(const Key('exp.includeCollections')));
    await tester.pumpAndSettle();
    expect(find.text('Khemah'), findsOneWidget);
    expect(find.text('Kutipan: Kenduri'), findsOneWidget);
  });

  testWidgets('adding a family expense split evenly between members', (tester) async {
    await big(tester);
    when(
      () => repo.save(
        id: any(named: 'id'),
        familyId: any(named: 'familyId'),
        scope: any(named: 'scope'),
        amount: any(named: 'amount'),
        spentOn: any(named: 'spentOn'),
        category: any(named: 'category'),
        description: any(named: 'description'),
        note: any(named: 'note'),
        receipts: any(named: 'receipts'),
        previousReceipts: any(named: 'previousReceipts'),
        paidBy: any(named: 'paidBy'),
        shares: any(named: 'shares'),
        expectedRevision: any(named: 'expectedRevision'),
      ),
    ).thenAnswer((_) async {});
    await pumpLocalized(tester, const ExpensesScreen(), overrides: overrides());
    await tester.tap(find.byKey(const Key('exp.add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exp.form.amount')), '100');
    await tester.enterText(find.byKey(const Key('exp.form.description')), 'Sewa homestay');
    await tester.tap(find.byKey(const Key('exp.form.split')));
    await tester.pumpAndSettle();
    expect(find.text('Semua sudah dibahagikan'), findsOneWidget);
    // Anak pays nothing: 100 between two.
    await tester.tap(find.byKey(const Key('exp.split-u3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exp.form.save')));
    await tester.pumpAndSettle();
    final call = verify(
      () => repo.save(
        id: any(named: 'id'),
        familyId: 'F1',
        scope: ExpenseScope.family,
        amount: 10000,
        spentOn: any(named: 'spentOn'),
        category: const CategoryRef.builtin(BuiltinCategory.food),
        description: 'Sewa homestay',
        note: any(named: 'note'),
        receipts: any(named: 'receipts'),
        previousReceipts: any(named: 'previousReceipts'),
        paidBy: 'u1',
        shares: captureAny(named: 'shares'),
        expectedRevision: null,
      ),
    );
    call.called(1);
    expect(call.captured.single, {'u1': 5000, 'u2': 5000});
    expect(find.text('Belanja disimpan.'), findsOneWidget);
  });

  testWidgets('a personal expense has no split; repeating makes a recurring expense', (tester) async {
    await big(tester);
    when(
      () => repo.saveRecurring(
        id: any(named: 'id'),
        familyId: any(named: 'familyId'),
        scope: any(named: 'scope'),
        amount: any(named: 'amount'),
        category: any(named: 'category'),
        description: any(named: 'description'),
        every: any(named: 'every'),
        nextOn: any(named: 'nextOn'),
        active: any(named: 'active'),
      ),
    ).thenAnswer((_) async {});
    await pumpLocalized(tester, const ExpensesScreen(), overrides: overrides());
    await tester.tap(find.byKey(const Key('exp.add')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const Key('exp.form.scope')), matching: find.text('Peribadi')));
    await tester.pumpAndSettle();
    expect(find.text('Hanya anda nampak belanja ini — admin juga tidak.'), findsOneWidget);
    expect(find.byKey(const Key('exp.form.split')), findsNothing);
    await tester.enterText(find.byKey(const Key('exp.form.amount')), '35');
    await tester.enterText(find.byKey(const Key('exp.form.description')), 'Netflix');
    await tester.tap(find.byKey(const Key('exp.form.repeat')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Setiap bulan').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exp.form.addReceipt')), findsNothing);
    await tester.tap(find.byKey(const Key('exp.form.save')));
    await tester.pumpAndSettle();
    verify(
      () => repo.saveRecurring(
        id: any(named: 'id'),
        familyId: 'F1',
        scope: ExpenseScope.personal,
        amount: 3500,
        category: any(named: 'category'),
        description: 'Netflix',
        every: RepeatEvery.monthly,
        nextOn: any(named: 'nextOn'),
        active: any(named: 'active'),
      ),
    ).called(1);
  });

  testWidgets('only the recorder or an admin may edit; delete asks first', (tester) async {
    await big(tester);
    when(() => repo.delete('Bil elektrik')).thenAnswer((_) async {});
    // A plain member (u3) looks at Ibu's expense: no edit tools.
    await pumpLocalized(
      tester,
      const ExpensesScreen(),
      overrides: overrides(role: FamilyRole.member, me: 'u3'),
    );
    await tester.tap(find.text('Bil elektrik'));
    await tester.pumpAndSettle();
    expect(find.text('Dibayar oleh Ibu · Direkod oleh Ibu'), findsOneWidget);
    expect(find.byKey(const Key('exp.detail.delete')), findsNothing);
  });

  testWidgets('an admin deletes a family expense', (tester) async {
    await big(tester);
    when(() => repo.delete('Bil elektrik')).thenAnswer((_) async {});
    await pumpLocalized(tester, const ExpensesScreen(), overrides: overrides());
    await tester.tap(find.text('Bil elektrik'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exp.detail.delete')));
    await tester.pumpAndSettle();
    expect(find.text('Padam belanja ini?'), findsOneWidget);
    await tester.tap(find.text('Padam').last);
    await tester.pumpAndSettle();
    verify(() => repo.delete('Bil elektrik')).called(1);
  });

  testWidgets('balances: settle up what is owed', (tester) async {
    when(
      () => repo.settle(
        familyId: 'F1',
        from: 'u3',
        to: 'u1',
        amount: 2000,
        on: any(named: 'on'),
        note: any(named: 'note'),
      ),
    ).thenAnswer((_) async {});
    await pumpLocalized(tester, const ExpenseBalancesScreen(), overrides: overrides());
    expect(find.text('Anak berhutang kepada Anda'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settle-u3-u1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('settle.amount')), '50');
    await tester.tap(find.byKey(const Key('settle.confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Lebih daripada jumlah hutang'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('settle.amount')), '20');
    await tester.tap(find.byKey(const Key('settle.confirm')));
    await tester.pumpAndSettle();
    verify(
      () => repo.settle(
        familyId: 'F1',
        from: 'u3',
        to: 'u1',
        amount: 2000,
        on: any(named: 'on'),
        note: any(named: 'note'),
      ),
    ).called(1);
  });

  testWidgets('budgets: admins set them, members only read', (tester) async {
    await big(tester);
    when(() => repo.setBudget('F1', const CategoryRef.builtin(BuiltinCategory.food), 80000)).thenAnswer((_) async {});
    await pumpLocalized(tester, const ExpenseSettingsScreen(), overrides: overrides());
    expect(find.text('RM500.00 sebulan'), findsOneWidget);
    await tester.tap(find.byKey(const Key('budget-food')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('budget.amount')), '800');
    await tester.tap(find.byKey(const Key('budget.save')));
    await tester.pumpAndSettle();
    verify(() => repo.setBudget('F1', const CategoryRef.builtin(BuiltinCategory.food), 80000)).called(1);
  });

  testWidgets('budgets are read-only for members', (tester) async {
    await big(tester);
    await pumpLocalized(
      tester,
      const ExpenseSettingsScreen(),
      overrides: overrides(role: FamilyRole.member, me: 'u3'),
    );
    expect(find.textContaining('Hanya pemilik atau admin'), findsOneWidget);
    await tester.tap(find.byKey(const Key('budget-food')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('budget.amount')), findsNothing);
    await tester.tap(find.byKey(const Key('exp.tab.categories')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('category.add')), findsNothing);
  });

  testWidgets('export CSV of the month', (tester) async {
    await pumpLocalized(tester, const ExpensesScreen(), overrides: overrides());
    await tester.tap(find.byKey(const Key('exp.export')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eksport CSV (Excel)'));
    await tester.pumpAndSettle();
    final (name, bytes) = saved.single;
    expect(name, startsWith('belanja-'));
    final text = utf8.decode(bytes);
    expect(text, contains('"Bil elektrik","Bil & utiliti",450.00,"Keluarga","Ibu"'));
    expect(text, contains('"Kopi saya"'));
  });

  test('refreshExpenses is exported for other screens', () => expect(refreshExpenses, isNotNull));
}
