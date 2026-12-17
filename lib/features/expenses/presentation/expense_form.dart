import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../shared/providers/session_controller.dart';
import '../../collections/domain/collection_models.dart' show parseAmount;
import '../../collections/presentation/collection_providers.dart' show amountText, formatRM;
import '../../family_tree/presentation/tree_photo.dart' show PhotoAction, choosePhotoAction, pickTreeImage;
import '../data/expense_repository.dart';
import '../domain/expense_models.dart';
import 'expense_providers.dart';

/// Add ([existing] null) or edit an expense. A new expense can repeat
/// (weekly / monthly / yearly).
Future<void> showExpenseForm(
  BuildContext context, {
  required String familyId,
  required ExpenseBook book,
  Expense? existing,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => ExpenseFormScreen(familyId: familyId, book: book, existing: existing),
  ),
);

class ExpenseFormScreen extends ConsumerStatefulWidget {
  const ExpenseFormScreen({required this.familyId, required this.book, this.existing, super.key});

  final String familyId;
  final ExpenseBook book;
  final Expense? existing;

  @override
  ConsumerState<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _Receipt {
  _Receipt.stored(String this.path) : bytes = null, type = null;
  _Receipt.picked(Uint8List this.bytes, String this.type) : path = null;

  final String? path;
  final Uint8List? bytes;
  final String? type;
}

class _ExpenseFormScreenState extends ConsumerState<ExpenseFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _id = widget.existing?.id ?? ExpenseRepository.newId();
  late final _amount = TextEditingController(text: widget.existing == null ? '' : amountText(widget.existing!.amount));
  late final _description = TextEditingController(text: widget.existing?.description ?? '');
  late final _note = TextEditingController(text: widget.existing?.note ?? '');
  late var _scope = widget.existing?.scope ?? ExpenseScope.family;
  late var _category = widget.existing?.category ?? const CategoryRef.builtin(BuiltinCategory.food);
  late var _date = widget.existing?.spentOn ?? DateUtils.dateOnly(DateTime.now());
  RepeatEvery? _repeat;
  late String? _paidBy = widget.existing?.paidBy;
  late var _split = widget.existing?.isSplit ?? false;
  late final Map<String, TextEditingController> _shares = {
    for (final s in widget.existing?.shares ?? const <ExpenseShare>[])
      s.userId: TextEditingController(text: amountText(s.amount)),
  };
  late final List<_Receipt> _receipts = [
    for (final p in widget.existing?.receiptPaths ?? const <String>[]) _Receipt.stored(p),
  ];
  bool _busy = false;

  bool get _editing => widget.existing != null;
  bool get _family => _scope == ExpenseScope.family;

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _note.dispose();
    for (final c in _shares.values) {
      c.dispose();
    }
    super.dispose();
  }

  int get _shareTotal => _shares.values.fold(0, (s, c) => s + (parseAmount(c.text) ?? 0));

  void _splitEvenly() {
    final total = parseAmount(_amount.text) ?? 0;
    final parts = splitEvenly(total, _shares.keys.toList());
    setState(() {
      for (final e in parts.entries) {
        _shares[e.key]!.text = amountText(e.value);
      }
    });
  }

  void _toggleShare(String userId, bool on) {
    setState(() {
      if (on) {
        _shares[userId] = TextEditingController();
      } else {
        _shares.remove(userId)?.dispose();
      }
    });
    _splitEvenly();
  }

  Future<void> _addReceipt() async {
    final action = await choosePhotoAction(context, hasPhoto: false);
    if (action == null || action == PhotoAction.remove || !mounted) return;
    final picked = await pickTreeImage(context, action, maxWidth: 1600);
    if (picked != null) setState(() => _receipts.add(_Receipt.picked(picked.$1, picked.$2)));
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    if (!_form.currentState!.validate()) return;
    final amount = parseAmount(_amount.text)!;
    if (_family && _split && _repeat == null) {
      if (_shares.isEmpty || _shareTotal != amount) {
        context.showMessage(l10n.expSplitMismatch, error: true);
        return;
      }
    }
    setState(() => _busy = true);
    final repo = ref.read(expenseRepositoryProvider);
    try {
      if (_repeat != null) {
        await repo.saveRecurring(
          id: ExpenseRepository.newId(),
          familyId: widget.familyId,
          scope: _scope,
          amount: amount,
          category: _category,
          description: _description.text,
          every: _repeat!,
          nextOn: _date,
        );
      } else {
        await repo.save(
          id: _id,
          familyId: widget.familyId,
          scope: _scope,
          amount: amount,
          spentOn: _date,
          category: _category,
          description: _description.text,
          note: _note.text,
          receipts: [for (final r in _receipts) (path: r.path, bytes: r.bytes, contentType: r.type)],
          previousReceipts: widget.existing?.receiptPaths ?? const [],
          paidBy: _family ? (_paidBy ?? ref.read(currentUserIdProvider)) : null,
          shares: _family && _split ? {for (final e in _shares.entries) e.key: parseAmount(e.value.text) ?? 0} : null,
          expectedRevision: widget.existing?.revision,
        );
      }
      refreshExpenses(ref);
      if (mounted) {
        context.showMessage(_repeat != null ? l10n.expRecurringSaved : l10n.expSaved);
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) context.showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final me = ref.watch(currentUserIdProvider);
    final members = ref.watch(activeMembersProvider(widget.familyId));
    final names = ref.watch(memberNamesProvider(widget.familyId));
    final book = widget.book;
    final categories = <CategoryRef>[
      for (final b in BuiltinCategory.values) CategoryRef.builtin(b),
      for (final c in book.categories)
        if (!c.deleted || _category.customId == c.id) CategoryRef.custom(c.id),
    ];
    final amount = parseAmount(_amount.text) ?? 0;
    final left = amount - _shareTotal;
    final showSplit = _family && _repeat == null;

    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? l10n.expEditTitle : l10n.expAdd),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: FilledButton(
              key: const Key('exp.form.save'),
              style: FilledButton.styleFrom(minimumSize: const Size(72, 40)),
              onPressed: _busy ? null : _save,
              child: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : Text(l10n.actionSave),
            ),
          ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, 48),
          children: [
            SegmentedButton<ExpenseScope>(
              key: const Key('exp.form.scope'),
              segments: [
                ButtonSegment(
                  value: ExpenseScope.family,
                  icon: const Icon(Icons.groups_outlined),
                  label: Text(l10n.expScopeFamily),
                ),
                ButtonSegment(
                  value: ExpenseScope.personal,
                  icon: const Icon(Icons.lock_outline),
                  label: Text(l10n.expScopePersonal),
                ),
              ],
              selected: {_scope},
              onSelectionChanged: _editing ? null : (s) => setState(() => _scope = s.first),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Text(
                _family ? l10n.expScopeFamilyHint : l10n.expScopePersonalHint,
                style: theme.textTheme.bodySmall,
              ),
            ),
            TextFormField(
              key: const Key('exp.form.amount'),
              controller: _amount,
              autofocus: !_editing,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: l10n.collectionAmount, prefixText: 'RM '),
              validator: (v) {
                if ((v ?? '').trim().isEmpty) return l10n.validationRequired;
                return parseAmount(v!) == null ? l10n.collectionAmountInvalid : null;
              },
              onChanged: (_) {
                if (_split) _splitEvenly();
                setState(() {});
              },
            ),
            TextFormField(
              key: const Key('exp.form.description'),
              controller: _description,
              maxLength: 120,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: l10n.expDescription, hintText: l10n.expDescriptionHint),
              validator: (v) => (v ?? '').trim().isEmpty ? l10n.validationRequired : null,
            ),
            DropdownButtonFormField<CategoryRef>(
              key: const Key('exp.form.category'),
              isExpanded: true,
              initialValue: categories.contains(_category) ? _category : categories.first,
              decoration: InputDecoration(labelText: l10n.expCategory),
              items: [
                for (final c in categories)
                  DropdownMenuItem(
                    value: c,
                    child: Row(
                      children: [
                        Icon(categoryIcon(c, book), size: 20, color: categoryColor(c)),
                        const SizedBox(width: AppSpacing.sm),
                        Flexible(child: Text(categoryLabel(context, c, book), overflow: TextOverflow.ellipsis)),
                      ],
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _category = v!),
            ),
            ListTile(
              key: const Key('exp.form.date'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_outlined),
              title: Text(context.formatDate(_date)),
              subtitle: _repeat == null ? null : Text(l10n.expRepeatStarts),
              onTap: () async {
                final now = DateTime.now();
                final d = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(now.year - 5),
                  lastDate: _repeat == null ? now : DateTime(now.year + 1, now.month, now.day),
                );
                if (d != null) setState(() => _date = d);
              },
            ),
            if (!_editing)
              DropdownButtonFormField<RepeatEvery?>(
                key: const Key('exp.form.repeat'),
                initialValue: _repeat,
                decoration: InputDecoration(labelText: l10n.expRepeat, prefixIcon: const Icon(Icons.repeat)),
                items: [
                  DropdownMenuItem(value: null, child: Text(l10n.expRepeatNone)),
                  for (final r in RepeatEvery.values) DropdownMenuItem(value: r, child: Text(repeatLabel(context, r))),
                ],
                onChanged: (v) => setState(() {
                  _repeat = v;
                  final today = DateUtils.dateOnly(DateTime.now());
                  if (v == null && _date.isAfter(today)) _date = today;
                }),
              ),
            if (_repeat != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(l10n.expRepeatHint, style: theme.textTheme.bodySmall),
              ),

            // ------------------------------------------------ who paid, split
            if (showSplit) ...[
              const SizedBox(height: AppSpacing.sm),
              DropdownButtonFormField<String>(
                key: const Key('exp.form.paidBy'),
                initialValue: _paidBy ?? me,
                decoration: InputDecoration(labelText: l10n.expPaidBy, prefixIcon: const Icon(Icons.person_outline)),
                items: [
                  for (final m in members)
                    DropdownMenuItem(value: m.userId, child: Text(m.userId == me ? l10n.you : m.displayName)),
                  if (_paidBy != null && !members.any((m) => m.userId == _paidBy))
                    DropdownMenuItem(value: _paidBy, child: Text(names[_paidBy] ?? '?')),
                ],
                onChanged: (v) => setState(() => _paidBy = v),
              ),
              SwitchListTile(
                key: const Key('exp.form.split'),
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.call_split),
                title: Text(l10n.expSplitToggle),
                subtitle: Text(l10n.expSplitHint),
                value: _split,
                onChanged: (v) {
                  setState(() => _split = v);
                  if (v && _shares.isEmpty) {
                    for (final m in members) {
                      _shares[m.userId] = TextEditingController();
                    }
                    _splitEvenly();
                  }
                },
              ),
              if (_split) ...[
                for (final m in members)
                  Row(
                    children: [
                      Checkbox(
                        key: Key('exp.split-${m.userId}'),
                        value: _shares.containsKey(m.userId),
                        onChanged: (v) => _toggleShare(m.userId, v ?? false),
                      ),
                      Expanded(child: Text(m.userId == me ? l10n.you : m.displayName)),
                      SizedBox(
                        width: 120,
                        child: _shares.containsKey(m.userId)
                            ? TextField(
                                key: Key('exp.share-${m.userId}'),
                                controller: _shares[m.userId],
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(prefixText: 'RM ', isDense: true),
                                onChanged: (_) => setState(() {}),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                Row(
                  children: [
                    TextButton.icon(
                      key: const Key('exp.split.even'),
                      icon: const Icon(Icons.balance),
                      label: Text(l10n.expSplitEvenly),
                      onPressed: _shares.isEmpty ? null : _splitEvenly,
                    ),
                    const Spacer(),
                    Text(
                      left == 0 ? l10n.expSplitDone : l10n.expSplitLeft(formatRM(context, left)),
                      key: const Key('exp.split.left'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: left == 0 ? theme.colorScheme.primary : theme.colorScheme.error,
                      ),
                    ),
                  ],
                ),
              ],
            ],

            if (_repeat == null) ...[
              TextFormField(
                key: const Key('exp.form.note'),
                controller: _note,
                maxLength: 300,
                maxLines: 2,
                minLines: 1,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: l10n.collectionNote),
              ),
              Text(l10n.expReceipts, style: theme.textTheme.titleSmall),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final (i, r) in _receipts.indexed)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 88,
                            height: 88,
                            child: r.bytes != null
                                ? Image.memory(r.bytes!, fit: BoxFit.cover)
                                : ExpenseReceiptImage(path: r.path!),
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          child: IconButton.filledTonal(
                            key: Key('exp.receipt.remove-$i'),
                            visualDensity: VisualDensity.compact,
                            iconSize: 16,
                            tooltip: l10n.photoRemove,
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => _receipts.removeAt(i)),
                          ),
                        ),
                      ],
                    ),
                  if (_receipts.length < 3)
                    InkWell(
                      key: const Key('exp.form.addReceipt'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: _addReceipt,
                      child: Container(
                        width: 88,
                        height: 88,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: theme.colorScheme.outlineVariant),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.add_a_photo_outlined),
                            Text(l10n.expAddReceipt, style: theme.textTheme.labelSmall, textAlign: TextAlign.center),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(l10n.expReceiptsHint, style: theme.textTheme.bodySmall),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
