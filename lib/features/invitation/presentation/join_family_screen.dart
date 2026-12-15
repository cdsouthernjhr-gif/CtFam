import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/invite_code.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../shared/providers/session_controller.dart';
import '../../authentication/presentation/auth_screens.dart';
import '../data/invitation_repository.dart';
import '../domain/invitation_models.dart';

String redeemMessage(AppLocalizations l10n, RedeemStatus s) => switch (s) {
  RedeemStatus.joined => l10n.redeemJoined,
  RedeemStatus.pendingApproval => l10n.redeemPending,
  RedeemStatus.alreadyMember => l10n.redeemAlready,
  RedeemStatus.invalid => l10n.redeemInvalid,
  RedeemStatus.expired => l10n.redeemExpired,
  RedeemStatus.exhausted => l10n.redeemExhausted,
  RedeemStatus.revoked => l10n.redeemRevoked,
  RedeemStatus.suspended => l10n.redeemSuspended,
  RedeemStatus.familyFull => l10n.redeemFamilyFull,
  RedeemStatus.rateLimited => l10n.redeemRateLimited,
};

class JoinFamilyScreen extends ConsumerStatefulWidget {
  const JoinFamilyScreen({this.initialCode, super.key});

  final String? initialCode;

  @override
  ConsumerState<JoinFamilyScreen> createState() => _JoinFamilyScreenState();
}

class _JoinFamilyScreenState extends ConsumerState<JoinFamilyScreen> with SubmittingState {
  final _form = GlobalKey<FormState>();
  late final _code = TextEditingController(
    text: widget.initialCode == null ? '' : InviteCode.format(widget.initialCode!),
  );
  InvitationPreview? _preview;
  BranchPreview? _branch;
  final _branchName = TextEditingController();
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    // The deep-link code has been consumed into this screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(sessionControllerProvider.notifier).clearPendingInvite();
      if (widget.initialCode != null && InviteCode.isWellFormed(widget.initialCode!)) _check();
    });
  }

  @override
  void dispose() {
    _code.dispose();
    _branchName.dispose();
    super.dispose();
  }

  String? get _normalized => InviteCode.extract(_code.text);

  void _check() {
    if (!_form.currentState!.validate()) return;
    submit(() async {
      final repo = ref.read(invitationRepositoryProvider);
      final preview = await repo.preview(_normalized!);
      // Not a family invitation: maybe a branch invitation from a family tree.
      final branch = preview == null ? await repo.previewBranch(_normalized!) : null;
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _branch = branch;
        if (branch != null && _branchName.text.isEmpty) {
          _branchName.text = context.l10n.joinBranchDefaultName(branch.personName.split(' ').first);
        }
        _checked = true;
      });
    });
  }

  void _join() => submit(() async {
    final result = await ref.read(invitationRepositoryProvider).redeem(_normalized!);
    if (!mounted) return;
    final l10n = context.l10n;
    context.showMessage(redeemMessage(l10n, result.status), error: !result.status.isSuccess);
    if (!result.status.isSuccess) return;
    final session = ref.read(sessionControllerProvider.notifier);
    await session.refresh();
    if (result.status != RedeemStatus.pendingApproval && result.familyId != null) {
      await session.switchFamily(result.familyId!);
    }
    if (mounted) context.go(Routes.home);
  });

  void _joinBranch() {
    if (!_form.currentState!.validate()) return;
    submit(() async {
      final (status, familyId) = await ref
          .read(invitationRepositoryProvider)
          .redeemBranch(_normalized!, _branchName.text);
      if (!mounted) return;
      final l10n = context.l10n;
      final ok = status == BranchRedeemStatus.joined;
      context.showMessage(switch (status) {
        BranchRedeemStatus.joined => l10n.branchRedeemJoined,
        BranchRedeemStatus.used => l10n.branchRedeemUsed,
        BranchRedeemStatus.alreadyInTree => l10n.branchRedeemAlreadyInTree,
        BranchRedeemStatus.expired => l10n.redeemExpired,
        BranchRedeemStatus.revoked => l10n.redeemRevoked,
        BranchRedeemStatus.rateLimited => l10n.redeemRateLimited,
        BranchRedeemStatus.invalid => l10n.redeemInvalid,
      }, error: !ok);
      if (!ok) return;
      final session = ref.read(sessionControllerProvider.notifier);
      await session.refresh();
      if (familyId != null) await session.switchFamily(familyId);
      if (mounted) context.go(Routes.familyTree);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final preview = _preview;
    final branch = _branch;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.joinTitle)),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            Text(l10n.joinBody),
            const SizedBox(height: AppSpacing.lg),
            TextFormField(
              key: const Key('join.code'),
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(fontFamily: 'monospace', letterSpacing: 1.2),
              decoration: InputDecoration(
                labelText: l10n.fieldInviteCode,
                hintText: 'XXXX-XXXX-XXXX-XXXX',
                prefixIcon: const Icon(Icons.vpn_key_outlined),
              ),
              onChanged: (_) {
                if (!_checked) return;
                setState(() {
                  _checked = false;
                  _preview = null;
                  _branch = null;
                });
              },
              validator: (v) => InviteCode.extract(v ?? '') == null ? l10n.validationInviteCode : null,
            ),
            const SizedBox(height: AppSpacing.lg),
            if (_checked && preview == null && branch == null)
              Card(
                child: ListTile(
                  leading: Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
                  title: Text(l10n.redeemInvalid),
                ),
              ),
            if (preview != null) ...[
              Card(
                child: ListTile(
                  leading: const Icon(Icons.family_restroom_rounded, size: 36),
                  title: Text(preview.familyName, style: Theme.of(context).textTheme.titleMedium),
                  subtitle: Text(
                    [
                      l10n.memberCountLabel(preview.memberCount),
                      if (preview.requiresApproval) l10n.joinRequiresApproval,
                    ].join('\n'),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              SubmitButton(label: l10n.joinFamilyNamed(preview.familyName), onPressed: _join, busy: submitting),
            ] else if (branch != null) ...[
              Card(
                key: const Key('join.branch'),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.call_split, size: 32),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(child: Text(l10n.joinBranchTitle, style: Theme.of(context).textTheme.titleMedium)),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        l10n.joinBranchBody(
                          branch.birthYear == null ? branch.personName : '${branch.personName} (${branch.birthYear})',
                          branch.familyName,
                          branch.peopleCount,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                key: const Key('join.branchName'),
                controller: _branchName,
                maxLength: 80,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: l10n.joinBranchFamilyName),
                validator: (v) => (v ?? '').trim().isEmpty ? l10n.validationRequired : null,
              ),
              const SizedBox(height: AppSpacing.sm),
              SubmitButton(label: l10n.joinBranchAction, onPressed: _joinBranch, busy: submitting),
            ] else
              SubmitButton(label: l10n.checkCode, onPressed: _check, busy: submitting),
          ],
        ),
      ),
    );
  }
}
