import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import 'connect_controller.dart';
import 'library_controller.dart';
import 'source_transfer_dialog.dart';

enum _SetupMode { join, create }

class ConnectDialog extends ConsumerStatefulWidget {
  const ConnectDialog({this.onStopPlayback, super.key});

  final Future<void> Function()? onStopPlayback;

  @override
  ConsumerState<ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends ConsumerState<ConnectDialog> {
  final _codeController = TextEditingController();
  var _mode = _SetupMode.join;
  var _mergeWithLocal = true;
  String? _revealedCode;

  @override
  void initState() {
    super.initState();
    unawaited(
      Future<void>.microtask(() {
        if (mounted) {
          ref.read(connectControllerProvider.notifier).clearNotices();
        }
      }),
    );
  }

  @override
  void dispose() {
    _codeController.clear();
    _codeController.dispose();
    _revealedCode = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connect = ref.watch(connectControllerProvider);
    final hasLocalSources = ref.watch(
      libraryControllerProvider.select((s) => s.sources.isNotEmpty),
    );

    return PopScope(
      canPop: !connect.isBusy,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.sync_rounded, size: 22),
            SizedBox(width: 10),
            Text('Klipa Connect'),
          ],
        ),
        scrollable: true,
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!connect.isSupported)
                const Text(
                  'Klipa Connect requires encrypted local storage on Windows or Linux.',
                )
              else if (connect.isLoadingStatus) ...[
                const Text('Checking sync status…'),
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ] else if (connect.isConnected)
                _buildConnectedBody(context, connect)
              else
                _buildDisconnectedBody(context, connect, hasLocalSources),
              if (connect.isBusy) ...[
                const SizedBox(height: 14),
                Text(
                  connect.busyMessage ?? 'Working…',
                  style: const TextStyle(
                    color: KlipaColors.foregroundDim,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              if (connect.errorMessage case final error?) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 13,
                    ),
                  ),
                ),
              ] else if (connect.statusMessage case final message?) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: const TextStyle(
                      color: KlipaColors.foregroundMuted,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: _buildActions(context, connect, hasLocalSources),
      ),
    );
  }

  Widget _buildConnectedBody(BuildContext context, ConnectUiState connect) {
    final revealed = _revealedCode;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: KlipaColors.inkSurface,
            borderRadius: BorderRadius.circular(KlipaRadius.control),
            border: Border.all(color: KlipaColors.borderStrong),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.cloud_done_rounded,
                    size: 18,
                    color: KlipaColors.foreground,
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Connected',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  Text(
                    'Version ${connect.lastSyncedVersion}',
                    style: const TextStyle(
                      color: KlipaColors.foregroundDim,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              if (connect.lastSyncedAt case final syncedAt?) ...[
                const SizedBox(height: 6),
                Text(
                  'Last synced: ${_formatLocalTimestamp(syncedAt)}',
                  style: const TextStyle(
                    color: KlipaColors.foregroundDim,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 6),
              const Text(
                'Manual sync only — Klipa never syncs at startup or in the background.',
                style: TextStyle(
                  color: KlipaColors.foregroundDim,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (revealed == null)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('connect-reveal-code'),
              onPressed: connect.isBusy ? null : _revealCode,
              icon: const Icon(Icons.key_rounded, size: 18),
              label: const Text('Show recovery code'),
            ),
          )
        else ...[
          const Text(
            'Household recovery code',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 4),
          const Text(
            'Keep this code private. Anyone with it can decrypt your synced library.',
            style: TextStyle(color: KlipaColors.foregroundDim, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: KlipaColors.ink,
              borderRadius: BorderRadius.circular(KlipaRadius.control),
              border: Border.all(color: KlipaColors.borderStrong),
            ),
            child: Text(
              revealed,
              key: const Key('connect-recovery-code-text'),
              style: const TextStyle(
                fontFamily: 'monospace',
                fontFamilyFallback: ['Consolas', 'DejaVu Sans Mono'],
                fontSize: 13,
                height: 1.45,
                letterSpacing: 0.6,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton.tonalIcon(
                key: const Key('connect-copy-code'),
                onPressed: connect.isBusy ? null : () => _copyCode(revealed),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Copy code'),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: const Key('connect-hide-code'),
                onPressed: () => setState(() => _revealedCode = null),
                child: const Text('Hide'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            TextButton.icon(
              key: const Key('connect-disconnect'),
              onPressed: connect.isBusy ? null : _confirmDisconnect,
              icon: const Icon(Icons.link_off_rounded, size: 17),
              label: const Text('Disconnect desktop'),
            ),
            TextButton.icon(
              key: const Key('connect-delete-server'),
              onPressed: connect.isBusy ? null : _confirmDeleteFromServer,
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              icon: const Icon(Icons.delete_outline_rounded, size: 17),
              label: const Text('Delete from server'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDisconnectedBody(
    BuildContext context,
    ConnectUiState connect,
    bool hasLocalSources,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Sync your playlists and favorites across your phone, TV, and desktop '
        'with end-to-end encryption. Your recovery key stays on your devices; '
        'klipa.tv stores only encrypted snapshots.',
      ),
      const SizedBox(height: 14),
      SegmentedButton<_SetupMode>(
        segments: const [
          ButtonSegment(
            value: _SetupMode.join,
            label: Text('Join household'),
            icon: Icon(Icons.login_rounded, size: 17),
          ),
          ButtonSegment(
            value: _SetupMode.create,
            label: Text('Create household'),
            icon: Icon(Icons.add_circle_outline_rounded, size: 17),
          ),
        ],
        selected: {_mode},
        onSelectionChanged: connect.isBusy
            ? null
            : (selection) {
                ref.read(connectControllerProvider.notifier).clearNotices();
                setState(() => _mode = selection.first);
              },
      ),
      const SizedBox(height: 16),
      if (_mode == _SetupMode.join) ...[
        TextField(
          key: const Key('connect-code-field'),
          controller: _codeController,
          enabled: !connect.isBusy,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          minLines: 2,
          maxLines: 3,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontFamilyFallback: ['Consolas', 'DejaVu Sans Mono'],
            fontSize: 13,
          ),
          decoration: InputDecoration(
            labelText: 'Recovery code or QR link',
            hintText: 'XXXX-XXXX-XXXX-… or klipa-connect:v1:…',
            suffixIcon: IconButton(
              key: const Key('connect-paste-code'),
              tooltip: 'Paste',
              onPressed: connect.isBusy ? null : _pasteCode,
              icon: const Icon(Icons.content_paste_rounded, size: 19),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const ProviderTrustNotice(),
        if (hasLocalSources) ...[
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const Key('connect-merge-checkbox'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _mergeWithLocal,
            onChanged: connect.isBusy
                ? null
                : (value) => setState(() => _mergeWithLocal = value ?? true),
            title: const Text("Merge with this desktop's library"),
            subtitle: Text(
              _mergeWithLocal
                  ? 'Keeps sources from both this desktop and your household.'
                  : 'Replaces all local sources and favorites on this desktop.',
              style: TextStyle(
                color: _mergeWithLocal
                    ? KlipaColors.foregroundDim
                    : KlipaColors.warning,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ] else ...[
        const Text(
          'Generates a new 256-bit recovery key on this desktop and uploads an '
          'encrypted copy of your library to klipa.tv. Save the recovery code '
          'so you can join from Klipa on your phone or TV.',
          style: TextStyle(color: KlipaColors.foregroundMuted, height: 1.45),
        ),
      ],
    ],
  );

  List<Widget> _buildActions(
    BuildContext context,
    ConnectUiState connect,
    bool hasLocalSources,
  ) => [
    TextButton(
      onPressed: connect.isBusy ? null : () => Navigator.pop(context),
      child: const Text('Close'),
    ),
    if (connect.isSupported && !connect.isLoadingStatus)
      if (connect.isConnected)
        FilledButton.icon(
          key: const Key('connect-sync-now'),
          onPressed: connect.isBusy ? null : _syncNow,
          icon: const Icon(Icons.sync_rounded, size: 18),
          label: const Text('Sync now'),
        )
      else if (_mode == _SetupMode.join)
        FilledButton(
          key: const Key('connect-join-submit'),
          onPressed: connect.isBusy
              ? null
              : () => _join(hasLocalSources: hasLocalSources),
          child: const Text('Join household'),
        )
      else
        FilledButton(
          key: const Key('connect-create-submit'),
          onPressed: connect.isBusy ? null : _create,
          child: const Text('Create household'),
        ),
  ];

  Future<void> _pasteCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (!mounted || text == null || text.isEmpty) return;
    _codeController.text = text;
  }

  Future<void> _create() async {
    final code = await ref
        .read(connectControllerProvider.notifier)
        .createHousehold();
    if (!mounted || code == null) return;
    setState(() => _revealedCode = code);
  }

  Future<void> _join({required bool hasLocalSources}) async {
    final raw = _codeController.text.trim();
    if (raw.isEmpty) return;

    final merge = !hasLocalSources || _mergeWithLocal;
    if (!merge) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Replace local library?'),
          content: const SizedBox(
            width: 420,
            child: Text(
              'Joining without merge removes all current local sources and '
              'favorites on this desktop and replaces them with the household '
              'library.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Replace library'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    final joined = await ref
        .read(connectControllerProvider.notifier)
        .joinHousehold(
          raw,
          mergeWithLocal: merge,
          onStopPlayback: widget.onStopPlayback,
        );
    if (!mounted || !joined) return;
    _codeController.clear();
  }

  Future<void> _syncNow() async {
    await ref
        .read(connectControllerProvider.notifier)
        .syncNow(onStopPlayback: widget.onStopPlayback);
  }

  Future<void> _revealCode() async {
    final code = await ref
        .read(connectControllerProvider.notifier)
        .revealRecoveryCode();
    if (!mounted || code == null) return;
    setState(() => _revealedCode = code);
  }

  Future<void> _copyCode(String code) async {
    await ref.read(connectControllerProvider.notifier).copyRecoveryCode(code);
  }

  Future<void> _confirmDisconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect this desktop?'),
        content: const SizedBox(
          width: 420,
          child: Text(
            'This desktop will stop syncing with your household. Your local '
            'library stays intact and the encrypted snapshot remains on '
            'klipa.tv for your other devices.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await ref.read(connectControllerProvider.notifier).disconnect();
    if (mounted && ok) {
      setState(() => _revealedCode = null);
    }
  }

  Future<void> _confirmDeleteFromServer() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete household from server?'),
        content: const SizedBox(
          width: 420,
          child: Text(
            'This permanently deletes the encrypted snapshot from klipa.tv '
            'and disconnects this desktop. Your local library stays intact, '
            'and other connected devices will no longer be able to sync until '
            'a new household is created.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete from server'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await ref
        .read(connectControllerProvider.notifier)
        .deleteFromServer();
    if (mounted && ok) {
      setState(() => _revealedCode = null);
    }
  }

  static String _formatLocalTimestamp(DateTime utc) {
    final local = utc.toLocal();
    final yyyy = local.year.toString().padLeft(4, '0');
    final mm = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$yyyy-$mm-$dd $hh:$min';
  }
}
