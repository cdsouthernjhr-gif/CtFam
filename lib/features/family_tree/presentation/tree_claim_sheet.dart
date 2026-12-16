import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../../shared/providers/session_controller.dart';
import '../data/tree_repository.dart';
import '../domain/tree_models.dart';
import 'tree_providers.dart';

/// "Are you already in the family tree?" — shown before creating one's own
/// record, so new members link to the record an admin made instead of
/// creating a duplicate. Returns true when the member chose to create a new
/// record instead.
Future<bool> showClaimSheet(BuildContext context, {required TreeData tree, required String myName}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _ClaimSheet(tree: tree, myName: myName),
    ) ??
    false;

class _ClaimSheet extends ConsumerStatefulWidget {
  const _ClaimSheet({required this.tree, required this.myName});

  final TreeData tree;
  final String myName;

  @override
  ConsumerState<_ClaimSheet> createState() => _ClaimSheetState();
}

class _ClaimSheetState extends ConsumerState<_ClaimSheet> {
  final _search = TextEditingController();
  String? _busy;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _claim(TreePerson p) async {
    final l10n = context.l10n;
    setState(() => _busy = p.id);
    try {
      final claim = await ref.read(treeRepositoryProvider).claimPerson(p.id);
      ref.invalidate(pendingClaimsProvider);
      ref.invalidate(treeDataProvider);
      if (!mounted) return;
      context.showMessage(claim.isPending ? l10n.claimSent(p.fullName) : l10n.claimLinked(p.fullName));
      Navigator.of(context).pop(false);
    } catch (e) {
      if (mounted) context.showError(e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final myFamilies = {
      for (final m in ref.watch(sessionControllerProvider.select((s) => s.activeMemberships))) m.familyId,
    };
    final q = _search.text.trim().toLowerCase();
    // Records without an account, in families I belong to (only those can be linked to me).
    final unlinked = widget.tree.persons.values.where((p) => p.userId == null && myFamilies.contains(p.familyId));
    final shown = likelyMatches(
      q.isEmpty ? unlinked : unlinked.where((p) => p.fullName.toLowerCase().contains(q)),
      widget.myName,
    ).take(30).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        maxChildSize: 0.95,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.lg),
          children: [
            Text(l10n.claimTitle, style: theme.textTheme.titleLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(l10n.claimBody),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const Key('claim.search'),
              controller: _search,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l10n.claimSearch),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(l10n.claimNone, textAlign: TextAlign.center),
              ),
            for (final p in shown)
              Card(
                key: ValueKey('claim-${p.id}'),
                child: ListTile(
                  leading: StorageAvatar(initials: p.initials, radius: 20),
                  title: Text(p.fullName),
                  subtitle: Text(
                    [
                      '${p.birthDate.year}',
                      if (widget.tree.parentsOf(p.id).isNotEmpty)
                        l10n.claimChildOf(widget.tree.parentsOf(p.id).map((x) => x.fullName).join(' & ')),
                    ].join(' · '),
                  ),
                  trailing: _busy == p.id
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                      : FilledButton.tonal(
                          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                          onPressed: _busy == null ? () => _claim(p) : null,
                          child: Text(l10n.claimThisIsMe),
                        ),
                ),
              ),
            const Divider(height: AppSpacing.xl),
            OutlinedButton.icon(
              key: const Key('claim.createNew'),
              icon: const Icon(Icons.person_add_alt),
              label: Text(l10n.claimCreateNew),
              onPressed: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(l10n.claimCreateNewHint, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
