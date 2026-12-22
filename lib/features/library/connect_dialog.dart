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
import 'source_dialogs.dart';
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
        title: const Text('Klipa Connect'),
        scrollable: true,
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!connect.isSupported)
                Text(
                  context.tr(
                    'Klipa Connect needs encrypted storage, available on Windows and Linux.',
                  ),
                )
              else if (connect.isLoadingStatus) ...[
                Text(context.tr('Checking sync status…')),
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ] else if (connect.isConnected)
                _buildConnectedBody(context, connect)
              else
                _buildDisconnectedBody(context, connect, hasLocalSources),
              if (connect.isBusy) ...[
                const SizedBox(height: 14),
                Text(
                  connect.busyMessage ?? context.tr('Working…'),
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
        Text(
          context.tr('Connected'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        if (connect.lastSyncedAt case final syncedAt?)
          Text(
            context.tr('Last synced: {date}', {
              'date': _formatLocalTimestamp(syncedAt),
            }),
          ),
        Text(context.tr('Klipa syncs only when you press Sync now.')),
        const SizedBox(height: 14),
        if (revealed == null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const Key('connect-reveal-code'),
              onPressed: connect.isBusy ? null : _revealCode,
              icon: const Icon(Icons.key_rounded, size: 18),
              label: Text(context.tr('Show recovery code')),
            ),
          )
        else ...[
          Text(
            context.tr('Recovery code'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            context.tr(
              'Keep this code private. Anyone with it can open your synced library.',
            ),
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
              OutlinedButton.icon(
                key: const Key('connect-copy-code'),
                onPressed: connect.isBusy ? null : () => _copyCode(revealed),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: Text(context.tr('Copy code')),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: const Key('connect-hide-code'),
                onPressed: () => setState(() => _revealedCode = null),
                child: Text(context.tr('Hide')),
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
              label: Text(context.tr('Disconnect this computer')),
            ),
            TextButton.icon(
              key: const Key('connect-delete-server'),
              onPressed: connect.isBusy ? null : _confirmDeleteFromServer,
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              icon: const Icon(Icons.delete_outline_rounded, size: 17),
              label: Text(context.tr('Delete from server')),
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
      Text(
        context.tr(
          'Keep the same playlists and favorites on your phone, TV and computer. They are encrypted on your devices before klipa.tv stores them, and only your recovery code opens them.',
        ),
      ),
      const SizedBox(height: 14),
      SegmentedButton<_SetupMode>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: _SetupMode.join,
            label: Text(context.strings.connectLinkDevice),
            icon: const Icon(Icons.qr_code_2_rounded, size: 17),
          ),
          ButtonSegment(
            value: _SetupMode.create,
            label: Text(context.strings.connectStartSync),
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
              labelText: context.tr('Recovery code or QR link'),
              hintText: 'XXXX-XXXX-XXXX-… or klipa-connect:v1:…',
              suffixIcon: IconButton(
                key: const Key('connect-paste-code'),
                tooltip: context.strings.paste,
                onPressed: connect.isBusy ? null : _pasteCode,
                icon: const Icon(Icons.content_paste_rounded, size: 19),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const Key('connect-start-qr'),
              onPressed: connect.isBusy
                  ? null
                  : () => unawaited(_startQrPairing()),
              icon: const Icon(Icons.qr_code_2_rounded, size: 18),
              label: Text(context.tr('Link with QR from phone')),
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
            title: Text(
              context.tr("Merge with this computer's library"),
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            subtitle: Text(
              context.tr(
                _mergeWithLocal
                    ? 'Keeps the sources of both.'
                    : 'Replaces all sources and favorites on this computer.',
              ),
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
        Text(
          context.tr(
            'Klipa creates a recovery code on this computer and uploads an encrypted copy of your library to klipa.tv. Save the code: you need it to link your phone or TV.',
          ),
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
            Text(context.tr('Creating a QR code…')),
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ] else if (error != null) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                context.tr(error),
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
                OutlinedButton.icon(
                  key: const Key('connect-qr-retry'),
                  onPressed: connect.isBusy
                      ? null
                      : () => unawaited(_startQrPairing()),
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: Text(context.tr('New QR code')),
                ),
                TextButton(
                  key: const Key('connect-qr-cancel'),
                  onPressed: connect.isBusy ? null : _cancelQrSession,
                  child: Text(context.tr('Use recovery code instead')),
                ),
              ],
            ),
          ] else if (session != null) ...[
            Text(
              context.tr(
                'Scan this with Klipa on your phone and check that both screens show the same code.',
              ),
            ),
            const SizedBox(height: 14),
            Center(
              child: QrCodeView(
                key: const Key('connect-qr-view'),
                matrix: session.qrMatrix,
                size: 196,
                semanticsLabel: 'Klipa Connect QR',
              ),
            ),
            const SizedBox(height: 12),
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
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const DesktopTallyLoader(size: 16),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    context.tr('Waiting for your phone…'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            if (_qrNotice case final notice?) ...[
              const SizedBox(height: 8),
              Text(
                context.tr(notice),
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
                  label: Text(context.tr('Copy pairing link')),
                ),
                TextButton(
                  key: const Key('connect-qr-cancel'),
                  onPressed: connect.isBusy ? null : _cancelQrSession,
                  child: Text(context.tr('Use recovery code instead')),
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
      child: Text(context.tr('Close')),
    ),
    if (connect.isSupported && !connect.isLoadingStatus)
      if (connect.isConnected)
        FilledButton.icon(
          key: const Key('connect-sync-now'),
          onPressed: connect.isBusy ? null : _syncNow,
          icon: const Icon(Icons.sync_rounded, size: 18),
          label: Text(context.strings.syncNow),
        )
      else if (_mode == _SetupMode.join && !_qrActive)
        FilledButton(
          key: const Key('connect-join-submit'),
          onPressed: connect.isBusy
              ? null
              : () => _join(hasLocalSources: hasLocalSources),
          child: Text(context.strings.connectLinkDevice),
        )
      else if (_mode == _SetupMode.create)
        FilledButton(
          key: const Key('connect-create-submit'),
          onPressed: connect.isBusy ? null : _create,
          child: Text(context.strings.connectStartSync),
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
          _qrError = 'This QR code expired. Create a new one to continue.';
        });
      case ConnectPairTampered():
        setState(() {
          _qrSession = null;
          _qrError =
              'Could not verify the received key. Create a new QR code and try again.';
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
          'Pairing link copied. Paste it in Klipa on your phone, under Klipa Connect → Link a TV, PC or browser.';
    });
  }

  String _qrErrorText(ConnectPairErrorKind kind) => switch (kind) {
    ConnectPairErrorKind.rateLimited =>
      'Too many pairing attempts. Wait a minute and try again.',
    ConnectPairErrorKind.capacity =>
      'Klipa pairing is busy. Try again in a moment.',
    ConnectPairErrorKind.network || ConnectPairErrorKind.unexpected =>
      'Could not reach klipa.tv. Check your connection and try again.',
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
      final confirmed = await showConfirmDialog(
        context,
        title: 'Replace local library?',
        body:
            'Everything saved on this computer is removed and replaced with your synced library.',
        action: 'Replace library',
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
    final confirmed = await showConfirmDialog(
      context,
      title: 'Disconnect this computer?',
      body:
          'Your library stays on this computer. Your other linked devices are not affected.',
      action: 'Disconnect',
    );
    if (confirmed != true || !mounted) return;
    final ok = await ref.read(connectControllerProvider.notifier).disconnect();
    if (mounted && ok) {
      setState(() => _revealedCode = null);
    }
  }

  Future<void> _confirmDeleteFromServer() async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete the copy on the server?',
      body:
          'This deletes the encrypted copy on klipa.tv for all your linked devices. The library on each device stays as it is.',
      action: 'Delete from server',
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
