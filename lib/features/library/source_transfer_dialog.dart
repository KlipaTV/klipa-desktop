import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop_l10n.dart';
import '../../data/source_transfer_service.dart';

typedef SourceTransferImport = ({
  ReceivedSource source,
  bool allowPrivateNetwork,
});

class SourceTransferDialog extends ConsumerStatefulWidget {
  const SourceTransferDialog({super.key});

  @override
  ConsumerState<SourceTransferDialog> createState() =>
      _SourceTransferDialogState();
}

class _SourceTransferDialogState extends ConsumerState<SourceTransferDialog> {
  SourceTransferService? _service;
  String? _code;
  ReceivedSource? _source;
  String? _error;
  bool _allowPrivateNetwork = false;

  Future<void> _generateCode() async {
    if (_service != null) return;
    final service = ref.read(sourceTransferServiceProvider)();
    setState(() {
      _service = service;
      _error = null;
    });
    try {
      final slot = await service.createSlot();
      if (!mounted) return;
      setState(() => _code = slot.code);
      final source = await service.waitForSource(slot);
      if (mounted) setState(() => _source = source);
    } on SourceTransferException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      service.close();
      if (mounted) {
        setState(() {
          _service = null;
          _code = null;
        });
      }
    }
  }

  @override
  void dispose() {
    _service?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final code = _code;
    final error = _error;
    return AlertDialog(
      title: Text(
        source == null
            ? context.strings.receiveFromPhone
            : context.tr('Import received source?'),
      ),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (source != null) ...[
              Text(
                context.tr(
                  source.xtreamLogin == null ? 'M3U playlist' : 'Xtream login',
                ),
              ),
              const SizedBox(height: 6),
              Text(
                source.address.host,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              PrivateNetworkOption(
                value: _allowPrivateNetwork,
                onChanged: (value) =>
                    setState(() => _allowPrivateNetwork = value),
              ),
              const SizedBox(height: 10),
              const ProviderTrustNotice(),
            ] else if (code != null) ...[
              Text(
                context.tr(
                  'In Klipa on your phone, go to Settings → Send to another device and enter this code.',
                ),
              ),
              const SizedBox(height: 14),
              Center(
                child: SelectableText(
                  code,
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    fontFamily: 'monospace',
                    fontFamilyFallback: const ['Consolas', 'DejaVu Sans Mono'],
                    fontFeatures: const [FontFeature.tabularFigures()],
                    letterSpacing: 5,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                context.tr(
                  'Waiting for your phone. The code expires in five minutes.',
                ),
              ),
            ] else if (_service != null) ...[
              Text(context.tr('Generating a one-time code…')),
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ] else ...[
              Text(
                context.tr(
                  'Send a playlist link or Xtream login from Klipa on your phone. It travels through klipa.tv over HTTPS and is kept in memory for up to 60 seconds.',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.tr(error),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.strings.cancel),
        ),
        if (source != null)
          FilledButton(
            onPressed: () => Navigator.pop<SourceTransferImport>(context, (
              source: source,
              allowPrivateNetwork: _allowPrivateNetwork,
            )),
            child: Text(context.strings.importAction),
          )
        else if (_service == null)
          FilledButton(
            onPressed: _generateCode,
            child: Text(context.tr('Generate code')),
          ),
      ],
    );
  }
}

/// The opt-in that lets a source reach the local network, off by default.
class PrivateNetworkOption extends StatelessWidget {
  const PrivateNetworkOption({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    value: value,
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    title: Text(
      context.tr('Allow local/private network addresses'),
      style: Theme.of(context).textTheme.bodyLarge,
    ),
    subtitle: Text(
      context.tr(
        'Only enable this for a trusted provider or a server on your LAN.',
      ),
      style: Theme.of(context).textTheme.bodySmall,
    ),
    onChanged: (value) => onChanged(value ?? false),
  );
}

class ProviderTrustNotice extends StatelessWidget {
  const ProviderTrustNotice({super.key});

  @override
  Widget build(BuildContext context) => Text(
    context.tr(
      'Only continue with a source you trust. Its streams decide which servers the player connects to, and Klipa cannot check every one of them.',
    ),
    style: Theme.of(context).textTheme.bodySmall,
  );
}
