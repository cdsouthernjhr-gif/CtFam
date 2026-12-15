import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/config/app_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/invite_code.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../family/presentation/family_providers.dart';
import '../../family_links/presentation/family_links_screen.dart' show clanProvider;
import '../data/tree_repository.dart';
import '../domain/tree_models.dart';
import 'tree_providers.dart';

/// How many records would move with [person]'s branch (their own family's).
int branchSize(TreeData tree, TreePerson person) =>
    tree.branch(person.id).persons.values.where((p) => p.familyId == person.familyId).length;

/// Admin: invite [person] to start their own branch family (code + QR).
Future<void> showBranchInvite(BuildContext context, WidgetRef ref, TreeData tree, TreePerson person) async {
  try {
    final inv = await ref.read(treeRepositoryProvider).createBranchInvitation(person.id);
    if (!context.mounted) return;
    final familyName = ref.read(familyProvider(person.familyId)).value?.name ?? tree.familyNames[person.familyId] ?? '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => _BranchInviteSheet(
        person: person,
        familyName: familyName,
        code: inv.code,
        expiresAt: inv.expiresAt,
        count: branchSize(tree, person),
      ),
    );
  } catch (e) {
    if (context.mounted) context.showError(e);
  }
}

class _BranchInviteSheet extends StatelessWidget {
  const _BranchInviteSheet({
    required this.person,
    required this.familyName,
    required this.code,
    required this.expiresAt,
    required this.count,
  });

  final TreePerson person;
  final String familyName;
  final String code;
  final DateTime expiresAt;
  final int count;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final link = AppConfig.inviteLink(code).toString();
    final display = InviteCode.format(code);
    final expires = context.formatDateTime(expiresAt);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
      children: [
        Text(
          l10n.treeBranchInviteTitle(person.fullName),
          style: theme.textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(l10n.treeBranchInviteBody(person.fullName, count), textAlign: TextAlign.center),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
            child: QrImageView(
              key: const Key('branch.qr'),
              data: link,
              size: 200,
              backgroundColor: Colors.white,
              eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: AppColors.navy),
              dataModuleStyle: const QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: AppColors.navy,
              ),
              semanticsLabel: l10n.inviteScanHint,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Card(
          child: ListTile(
            title: SelectableText(
              display,
              key: const Key('branch.code'),
              style: theme.textTheme.titleLarge?.copyWith(fontFamily: 'monospace', letterSpacing: 1.5),
            ),
            subtitle: Text(l10n.inviteExpiresOn(expires)),
            trailing: IconButton(
              tooltip: l10n.actionCopy,
              icon: const Icon(Icons.copy),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: display));
                if (context.mounted) context.showMessage(l10n.copied);
              },
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        FilledButton.icon(
          icon: const Icon(Icons.share),
          label: Text(l10n.actionShare),
          onPressed: () => SharePlus.instance.share(
            ShareParams(text: l10n.treeBranchShareText(person.fullName, familyName, display, link, expires)),
          ),
        ),
      ],
    );
  }
}

/// Admin: hand [person]'s branch to a family already linked under theirs.
Future<void> handOverBranch(
  BuildContext context,
  WidgetRef ref,
  String activeFamilyId,
  TreeData tree,
  TreePerson person,
) async {
  final l10n = context.l10n;
  try {
    final clan = await ref.read(clanProvider(activeFamilyId).future);
    final children = clan.where((f) => f.parentFamilyId == person.familyId).toList();
    if (!context.mounted) return;
    if (children.isEmpty) {
      context.showMessage(l10n.treeBranchHandoverNone);
      return;
    }
    final target = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(l10n.treeBranchHandoverPick),
        children: [
          for (final f in children)
            SimpleDialogOption(
              key: ValueKey('handover-${f.familyId}'),
              onPressed: () => Navigator.of(ctx).pop(f.familyId),
              child: Text(f.name),
            ),
        ],
      ),
    );
    if (target == null || !context.mounted) return;
    final name = children.firstWhere((f) => f.familyId == target).name;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.treeBranchHandover),
        content: Text(l10n.treeBranchHandoverConfirm(branchSize(tree, person), person.fullName, name)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(l10n.actionCancel)),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(l10n.actionConfirm)),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final n = await ref.read(treeRepositoryProvider).transferBranch(person.id, target);
    ref.invalidate(treeDataProvider(activeFamilyId));
    if (context.mounted) context.showMessage(l10n.treeBranchHandedOver(n));
  } catch (e) {
    if (context.mounted) context.showError(e);
  }
}

/// Whether the tree opens on "our branch" (per session; default yes).
class TreeBranchViewNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool v) => state = v;
}

final treeBranchViewProvider = NotifierProvider<TreeBranchViewNotifier, bool>(TreeBranchViewNotifier.new);
