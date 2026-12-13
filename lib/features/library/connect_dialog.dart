import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../app/desktop_l10n.dart';
import '../../data/connect_pair_service.dart';
import 'connect_controller.dart';
import 'library_controller.dart';
import 'qr_code_view.dart';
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

  var _qrActive = false;
  var _qrStarting = false;
  var _qrGeneration = 0;
  ConnectPairSession? _qrSession;
  String? _qrError;
  String? _qrNotice;
  Timer? _qrClipboardTimer;
  String? _pendingQrClipboard;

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
    _cancelQrSession(updateState: false);
    _qrClipboardTimer?.cancel();
    _qrClipboardTimer = null;
    _pendingQrClipboard = null;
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
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Image.asset(
                'assets/branding/logo_mark.png',
                width: 26,
                height: 26,
              ),
            ),
            const SizedBox(width: 10),
            const Text('Klipa Connect'),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: KlipaColors.tally.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: KlipaColors.tally.withValues(alpha: 0.4),
                ),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lock_rounded, size: 10, color: KlipaColors.tally),
                  SizedBox(width: 4),
                  Text(
                    'E2E',
                    style: TextStyle(
                      color: KlipaColors.tally,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                ],
              ),
            ),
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
        segments: [
          ButtonSegment(
            value: _SetupMode.join,
            label: Text(DesktopStrings.of(ref).connectLinkDevice),
            icon: const Icon(Icons.qr_code_2_rounded, size: 17),
          ),
          ButtonSegment(
            value: _SetupMode.create,
            label: Text(DesktopStrings.of(ref).connectStartSync),
            icon: const Icon(Icons.sync_rounded, size: 17),
          ),
        ],
        selected: {_mode},
        onSelectionChanged: connect.isBusy
            ? null
            : (selection) {
                if (selection.first != _SetupMode.join && _qrActive) {
                  _cancelQrSession(updateState: false);
                }
                ref.read(connectControllerProvider.notifier).clearNotices();
                setState(() => _mode = selection.first);
              },
      ),
      const SizedBox(height: 16),
      if (_mode == _SetupMode.join) ...[
        if (_qrActive)
          _buildQrPairingCard(context, connect)
        else ...[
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
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('connect-start-qr'),
              onPressed: connect.isBusy
                  ? null
                  : () => unawaited(_startQrPairing()),
              icon: const Icon(Icons.qr_code_2_rounded, size: 18),
              label: const Text('Pair with QR code from phone'),
            ),
          ),
        ],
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

  Widget _buildQrPairingCard(BuildContext context, ConnectUiState connect) {
    final session = _qrSession;
    final error = _qrError;
    return Container(
      key: const Key('connect-qr-card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: KlipaColors.inkSurface,
        borderRadius: BorderRadius.circular(KlipaRadius.control),
        border: Border.all(color: KlipaColors.borderStrong),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_qrStarting) ...[
            const Text(
              'Creating one-time QR code…',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ] else if (error != null) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                key: const Key('connect-qr-error'),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 13,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const Key('connect-qr-retry'),
                  onPressed: connect.isBusy
                      ? null
                      : () => unawaited(_startQrPairing()),
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: const Text('Generate new QR code'),
                ),
                TextButton(
                  key: const Key('connect-qr-cancel'),
                  onPressed: connect.isBusy ? null : _cancelQrSession,
                  child: const Text('Use recovery code instead'),
                ),
              ],
            ),
          ] else if (session != null) ...[
            const Text(
              'Scan this QR code with Klipa on your connected phone and '
              'confirm the 6-digit code below. Your pairing key stays in the '
              'QR code and never reaches klipa.tv.',
              style: TextStyle(
                color: KlipaColors.foregroundMuted,
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            Center(
              child: QrCodeView(
                key: const Key('connect-qr-view'),
                matrix: session.qrMatrix,
                size: 196,
                semanticsLabel: 'Klipa Connect QR code',
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Confirmation code',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: KlipaColors.foregroundDim,
                fontSize: 11.5,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              session.code,
              key: const Key('connect-qr-code-text'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontFamilyFallback: ['Consolas', 'DejaVu Sans Mono'],
                fontSize: 26,
                fontWeight: FontWeight.w700,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 10),
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Waiting for confirmation on your phone…',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: KlipaColors.foregroundDim,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            if (_qrNotice case final notice?) ...[
              const SizedBox(height: 8),
              Text(
                notice,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: KlipaColors.foregroundMuted,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('connect-qr-copy-link'),
                  onPressed: () => unawaited(_copyQrLink(session.qrUri)),
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Copy pairing link'),
                ),
                TextButton(
                  key: const Key('connect-qr-cancel'),
                  onPressed: connect.isBusy ? null : _cancelQrSession,
                  child: const Text('Use recovery code instead'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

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
      else if (_mode == _SetupMode.join && !_qrActive)
        FilledButton(
          key: const Key('connect-join-submit'),
          onPressed: connect.isBusy
              ? null
              : () => _join(hasLocalSources: hasLocalSources),
          child: const Text('Join household'),
        )
      else if (_mode == _SetupMode.create)
        FilledButton(
          key: const Key('connect-create-submit'),
          onPressed: connect.isBusy ? null : _create,
          child: const Text('Create household'),
        ),
  ];

  void _cancelQrSession({bool updateState = true}) {
    _qrGeneration++;
    _qrSession?.cancel();
    _qrSession = null;
    if (updateState && mounted) {
      setState(() {
        _qrActive = false;
        _qrStarting = false;
        _qrError = null;
        _qrNotice = null;
      });
    } else {
      _qrActive = false;
      _qrStarting = false;
      _qrError = null;
      _qrNotice = null;
    }
  }

  Future<void> _startQrPairing() async {
    _qrSession?.cancel();
    _qrSession = null;
    final generation = ++_qrGeneration;
    ref.read(connectControllerProvider.notifier).clearNotices();
    setState(() {
      _qrActive = true;
      _qrStarting = true;
      _qrError = null;
      _qrNotice = null;
    });

    final service = ref.read(connectPairServiceProvider);
    ConnectPairSession session;
    try {
      session = await service.startSession();
    } on ConnectPairException catch (error) {
      if (!mounted || generation != _qrGeneration) return;
      setState(() {
        _qrStarting = false;
        _qrError = _qrErrorText(error.kind);
      });
      return;
    } on Object {
      if (!mounted || generation != _qrGeneration) return;
      setState(() {
        _qrStarting = false;
        _qrError = _qrErrorText(ConnectPairErrorKind.network);
      });
      return;
    }

    if (!mounted || generation != _qrGeneration) {
      session.cancel();
      return;
    }
    setState(() {
      _qrStarting = false;
      _qrSession = session;
    });

    final outcome = await session.waitForPayload();
    if (!mounted || generation != _qrGeneration) return;

    switch (outcome) {
      case ConnectPairCancelled():
        return;
      case ConnectPairExpired():
        setState(() {
          _qrSession = null;
          _qrError = 'This QR code expired. Generate a new one to continue.';
        });
      case ConnectPairTampered():
        setState(() {
          _qrSession = null;
          _qrError =
              'Could not verify the received key. Generate a new QR code and '
              'try again.';
        });
      case ConnectPairFailed(:final kind):
        setState(() {
          _qrSession = null;
          _qrError = _qrErrorText(kind);
        });
      case ConnectPairReceived(:final qrPayload):
        setState(() {
          _qrSession = null;
          _qrActive = false;
          _qrStarting = false;
          _qrError = null;
          _qrNotice = null;
        });
        final hasLocalSources = ref
            .read(libraryControllerProvider)
            .sources
            .isNotEmpty;
        await _joinWithPayload(qrPayload, hasLocalSources: hasLocalSources);
    }
  }

  Future<void> _copyQrLink(String link) async {
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    _pendingQrClipboard = link;
    _qrClipboardTimer?.cancel();
    _qrClipboardTimer = Timer(ConnectController.clipboardClearDelay, () {
      final expected = _pendingQrClipboard;
      _pendingQrClipboard = null;
      if (expected == null) return;
      unawaited(
        Clipboard.getData(Clipboard.kTextPlain).then((current) {
          if (current?.text == expected) {
            return Clipboard.setData(const ClipboardData(text: ''));
          }
        }),
      );
    });
    setState(() {
      _qrNotice =
          'Pairing link copied. Paste it in Klipa on your phone under '
          'Klipa Connect → Link a TV or computer.';
    });
  }

  String _qrErrorText(ConnectPairErrorKind kind) => switch (kind) {
    ConnectPairErrorKind.rateLimited =>
      'Too many pairing attempts. Wait a minute and try again.',
    ConnectPairErrorKind.capacity =>
      'Klipa pairing is temporarily busy. Try again in a moment.',
    ConnectPairErrorKind.network || ConnectPairErrorKind.unexpected =>
      'Could not reach klipa.tv to start QR pairing. Check your connection '
          'and try again.',
  };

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
    final joined = await _joinWithPayload(
      raw,
      hasLocalSources: hasLocalSources,
    );
    if (mounted && joined) {
      _codeController.clear();
    }
  }

  Future<bool> _joinWithPayload(
    String raw, {
    required bool hasLocalSources,
  }) async {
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
      if (confirmed != true || !mounted) return false;
    }

    return ref
        .read(connectControllerProvider.notifier)
        .joinHousehold(
          raw,
          mergeWithLocal: merge,
          onStopPlayback: widget.onStopPlayback,
        );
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
