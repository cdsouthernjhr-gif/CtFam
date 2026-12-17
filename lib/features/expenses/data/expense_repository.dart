import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/errors/app_failure.dart';
import '../../../shared/providers/supabase_providers.dart';
import '../../collections/domain/collection_models.dart' show toAmount;
import '../domain/expense_models.dart';

final expenseRepositoryProvider = Provider<ExpenseRepository>(
  (ref) => ExpenseRepository(ref.watch(supabaseClientProvider)),
);

/// A receipt photo: one already stored, or a new one to upload.
typedef ReceiptInput = ({String? path, Uint8List? bytes, String? contentType});

/// Family expenses. Records money; it never moves it.
class ExpenseRepository {
  ExpenseRepository(this._client);

  final SupabaseClient _client;
  static const receiptBucket = 'expense-receipts';
  static const _uuid = Uuid();

  static String newId() => _uuid.v4();

  /// Expenses from [from] (inclusive) to [to] (exclusive), plus the
  /// family's categories, budgets, recurring expenses and collection spending.
  Future<ExpenseBook> load(String familyId, {required DateTime from, required DateTime to}) => _guard(() async {
    final f = _date(from), t = _date(to);
    final results = await Future.wait([
      _client
          .from('expenses')
          .select(Expense.select)
          .eq('family_id', familyId)
          .gte('spent_on', f)
          .lt('spent_on', t)
          .order('spent_on', ascending: false)
          .order('created_at', ascending: false),
      _client.from('expense_categories').select().eq('family_id', familyId).order('name'),
      _client.from('expense_budgets').select().eq('family_id', familyId),
      _client.from('expense_recurring').select().eq('family_id', familyId).order('next_on'),
      _client
          .from('collection_expenses')
          .select(CollectionSpend.select)
          .eq('collections.family_id', familyId)
          .gte('spent_on', f)
          .lt('spent_on', t)
          .order('spent_on', ascending: false),
    ]);
    return ExpenseBook(
      expenses: [for (final r in results[0]) Expense.fromJson(r)],
      categories: [for (final r in results[1]) CustomCategory.fromJson(r)],
      budgets: [for (final r in results[2]) ExpenseBudget.fromJson(r)],
      recurring: [for (final r in results[3]) RecurringExpense.fromJson(r)],
      collectionSpends: [for (final r in results[4]) CollectionSpend.fromJson(r)],
    );
  });

  /// Create or edit. New receipt photos are uploaded first; receipts that were
  /// removed are deleted from storage after the save succeeds.
  Future<void> save({
    required String id,
    required String familyId,
    required ExpenseScope scope,
    required int amount,
    required DateTime spentOn,
    required CategoryRef category,
    required String description,
    String? note,
    List<ReceiptInput> receipts = const [],
    List<String> previousReceipts = const [],
    String? paidBy,
    Map<String, int>? shares,
    int? expectedRevision,
  }) => _guard(() async {
    final uploaded = <String>[];
    try {
      final paths = <String>[];
      for (final r in receipts) {
        if (r.path != null) {
          paths.add(r.path!);
        } else if (r.bytes != null) {
          final p = await _upload(familyId, id, r.bytes!, r.contentType ?? 'image/jpeg');
          uploaded.add(p);
          paths.add(p);
        }
      }
      await _client.rpc<Map<String, dynamic>>(
        'save_expense',
        params: {
          'p_id': id,
          'p_family_id': familyId,
          'p_scope': scope.key,
          'p_amount': toAmount(amount),
          'p_spent_on': _date(spentOn),
          'p_category': category.builtin?.name,
          'p_category_id': category.customId,
          'p_description': description.trim(),
          'p_note': note?.trim(),
          'p_receipt_paths': paths,
          'p_paid_by': scope == ExpenseScope.family ? paidBy : null,
          'p_shares': scope == ExpenseScope.family && shares != null && shares.isNotEmpty
              ? [
                  for (final e in shares.entries) {'user_id': e.key, 'amount': toAmount(e.value)},
                ]
              : null,
          'p_expected_revision': expectedRevision,
        },
      );
      await _removeQuietly(previousReceipts.where((p) => !paths.contains(p)).toList());
    } catch (_) {
      await _removeQuietly(uploaded);
      rethrow;
    }
  });

  Future<void> delete(String id) => _guard(() async {
    final paths = await _client.rpc<List<dynamic>?>('delete_expense', params: {'p_id': id});
    await _removeQuietly([for (final p in paths ?? const []) p as String]);
  });

  Future<void> saveCategory({
    required String id,
    required String familyId,
    required String name,
    String icon = 'label',
  }) => _guard(
    () => _client.rpc<Map<String, dynamic>>(
      'save_expense_category',
      params: {'p_id': id, 'p_family_id': familyId, 'p_name': name.trim(), 'p_icon': icon},
    ),
  );

  Future<void> deleteCategory(String id) =>
      _guard(() => _client.rpc<void>('delete_expense_category', params: {'p_id': id}));

  /// [amount] null removes the budget.
  Future<void> setBudget(String familyId, CategoryRef category, int? amount) => _guard(
    () => _client.rpc<void>(
      'set_expense_budget',
      params: {
        'p_family_id': familyId,
        'p_category': category.builtin?.name,
        'p_category_id': category.customId,
        'p_amount': amount == null ? null : toAmount(amount),
      },
    ),
  );

  Future<List<Balance>> balances(String familyId) => _guard(() async {
    final rows = await _client.rpc<List<dynamic>>('expense_balances', params: {'p_family_id': familyId});
    return [for (final r in rows) Balance.fromJson(Map<String, dynamic>.from(r as Map))];
  });

  Future<List<Settlement>> settlements(String familyId) => _guard(() async {
    final rows = await _client
        .from('expense_settlements')
        .select()
        .eq('family_id', familyId)
        .order('settled_on', ascending: false)
        .order('created_at', ascending: false)
        .limit(100);
    return [for (final r in rows) Settlement.fromJson(r)];
  });

  Future<void> settle({
    required String familyId,
    required String from,
    required String to,
    required int amount,
    required DateTime on,
    String? note,
  }) => _guard(
    () => _client.rpc<Map<String, dynamic>>(
      'record_expense_settlement',
      params: {
        'p_id': newId(),
        'p_family_id': familyId,
        'p_from': from,
        'p_to': to,
        'p_amount': toAmount(amount),
        'p_settled_on': _date(on),
        'p_note': note?.trim(),
      },
    ),
  );

  Future<void> deleteSettlement(String id) =>
      _guard(() => _client.rpc<void>('delete_expense_settlement', params: {'p_id': id}));

  Future<void> saveRecurring({
    required String id,
    required String familyId,
    required ExpenseScope scope,
    required int amount,
    required CategoryRef category,
    required String description,
    required RepeatEvery every,
    required DateTime nextOn,
    bool active = true,
  }) => _guard(
    () => _client.rpc<Map<String, dynamic>>(
      'save_recurring_expense',
      params: {
        'p_id': id,
        'p_family_id': familyId,
        'p_scope': scope.key,
        'p_amount': toAmount(amount),
        'p_category': category.builtin?.name,
        'p_category_id': category.customId,
        'p_description': description.trim(),
        'p_frequency': every.key,
        'p_next_on': _date(nextOn),
        'p_active': active,
      },
    ),
  );

  Future<void> deleteRecurring(String id) =>
      _guard(() => _client.rpc<void>('delete_recurring_expense', params: {'p_id': id}));

  Future<String> _upload(String familyId, String expenseId, Uint8List bytes, String contentType) async {
    final ext = switch (contentType) {
      'image/png' => 'png',
      'image/webp' => 'webp',
      _ => 'jpg',
    };
    final path = '$familyId/$expenseId/${_uuid.v4()}.$ext';
    await _client.storage
        .from(receiptBucket)
        .uploadBinary(path, bytes, fileOptions: FileOptions(contentType: contentType));
    return path;
  }

  Future<void> _removeQuietly(List<String> paths) async {
    if (paths.isEmpty) return;
    try {
      await _client.storage.from(receiptBucket).remove(paths);
    } catch (_) {}
  }

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } catch (e) {
      throw AppFailure.from(e);
    }
  }
}
