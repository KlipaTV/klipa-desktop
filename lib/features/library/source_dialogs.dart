import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/desktop_l10n.dart';
import '../../core/smart_paste.dart';
import '../../domain/library_source.dart';
import 'library_controller.dart';
import 'public_channels_dialog.dart';
import 'source_transfer_dialog.dart';

Future<bool?> showResetDialog(BuildContext context) => showConfirmDialog(
  context,
  title: 'Reset app data?',
  body:
      'This permanently removes every saved playlist and channel, provider '
      'credentials, favorites, the guide and settings from this computer.\n\n'
      'This cannot be undone.',
  action: 'Reset app data',
  actionKey: const Key('confirm-reset-app-data'),
);

Future<bool?> showDeleteSourceDialog(
  BuildContext context,
  LibrarySource source,
) => showConfirmDialog(
  context,
  title: 'Delete source?',
  body:
      'Delete “{name}” with its channels, saved login, favorites and guide '
      'from this computer?\n\nThis cannot be undone.',
  values: {'name': source.name},
  action: 'Delete source',
  actionKey: const Key('confirm-delete-source'),
);

/// Asks before something that cannot be taken back. The texts are entries of the
/// translation catalogue.
Future<bool?> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  Key? actionKey,
  Map<String, Object> values = const {},
}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(context.tr(title)),
    content: SizedBox(width: 420, child: Text(context.tr(body, values))),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(context.strings.cancel),
      ),
      FilledButton(
        key: actionKey,
        onPressed: () => Navigator.pop(context, true),
        child: Text(context.tr(action)),
      ),
    ],
  ),
);

Future<String?> showRenameSourceDialog(
  BuildContext context,
  LibrarySource source,
) => showDialog<String>(
  context: context,
  builder: (context) => _RenameSourceDialog(source: source),
);

class _RenameSourceDialog extends StatefulWidget {
  const _RenameSourceDialog({required this.source});

  final LibrarySource source;

  @override
  State<_RenameSourceDialog> createState() => _RenameSourceDialogState();
}

class _RenameSourceDialogState extends State<_RenameSourceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.source.name,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('Rename source')),
    content: SizedBox(
      width: 360,
      child: TextField(
        key: const Key('source-name-field'),
        controller: _controller,
        autofocus: true,
        maxLength: 120,
        textInputAction: TextInputAction.done,
        onSubmitted: _submit,
        decoration: InputDecoration(
          labelText: context.tr('Source name'),
          counterText: '',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.strings.cancel),
      ),
      FilledButton(
        key: const Key('confirm-rename-source'),
        onPressed: () => _submit(_controller.text),
        child: Text(context.tr('Rename')),
      ),
    ],
  );

  void _submit(String value) {
    final normalized = value.trim();
    if (normalized.isNotEmpty) Navigator.pop(context, normalized);
  }
}

Future<void> showLocalPlaylistWarning(
  BuildContext context,
  LibraryController controller,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.tr('Open trusted playlist?')),
      content: const SizedBox(
        width: 440,
        child: ProviderTrustNotice(key: Key('local-playlist-trust-warning')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.strings.cancel),
        ),
        FilledButton(
          key: const Key('confirm-local-playlist'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(context.tr('Choose file')),
        ),
      ],
    ),
  );
  if (confirmed == true) await controller.importFile();
}

/// Opens the form that fits what is on the clipboard, already filled in.
Future<void> pasteAndShowUrlDialog(
  BuildContext context,
  LibraryController controller,
) async {
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  final text = data?.text?.trim() ?? '';
  if (!context.mounted) return;
  final xtream = SmartPaste.extractXtream(text);
  if (xtream != null) {
    await showXtreamDialog(context, controller, initial: xtream);
    return;
  }
  await showUrlDialog(
    context,
    controller,
    initialUrl: SmartPaste.extractDirectUrl(text),
  );
}

Future<void> showPublicChannelsImport(
  BuildContext context,
  LibraryController controller,
) async {
  final url = await showPublicChannelsDialog(context);
  if (url == null || !context.mounted) return;
  await controller.importUrl(url, allowPrivateNetwork: false);
}

Future<void> showUrlDialog(
  BuildContext context,
  LibraryController controller, {
  String? initialUrl,
}) async {
  final request = await showDialog<_UrlImportRequest>(
    context: context,
    builder: (context) => _UrlImportDialog(initialUrl: initialUrl),
  );
  if (request == null) return;
  await controller.importUrl(
    request.url,
    allowPrivateNetwork: request.allowPrivateNetwork,
    guideUrl: request.guideUrl,
  );
}

Future<void> showSourceTransferDialog(
  BuildContext context,
  LibraryController controller,
) async {
  final received = await showDialog<SourceTransferImport>(
    context: context,
    builder: (context) => const SourceTransferDialog(),
  );
  if (received == null || !context.mounted) return;
  final (:source, :allowPrivateNetwork) = received;
  final login = source.xtreamLogin;
  if (login == null) {
    await controller.importUrl(
      source.address.toString(),
      allowPrivateNetwork: allowPrivateNetwork,
    );
  } else {
    await controller.importXtream(
      server: source.address.toString(),
      username: login.username,
      password: login.password,
      allowPrivateNetwork: allowPrivateNetwork,
    );
  }
}

Future<void> showXtreamDialog(
  BuildContext context,
  LibraryController controller, {
  ParsedXtreamCredentials? initial,
}) async {
  final request = await showDialog<_XtreamImportRequest>(
    context: context,
    builder: (context) => _XtreamImportDialog(initial: initial),
  );
  if (request == null) return;
  await controller.importXtream(
    server: request.server,
    username: request.username,
    password: request.password,
    allowPrivateNetwork: request.allowPrivateNetwork,
  );
}

class _UrlImportRequest {
  const _UrlImportRequest({
    required this.url,
    required this.allowPrivateNetwork,
    this.guideUrl,
  });

  final String url;
  final bool allowPrivateNetwork;
  final String? guideUrl;
}

class _UrlImportDialog extends StatefulWidget {
  const _UrlImportDialog({this.initialUrl});

  final String? initialUrl;

  @override
  State<_UrlImportDialog> createState() => _UrlImportDialogState();
}

class _UrlImportDialogState extends State<_UrlImportDialog> {
  late final _controller = TextEditingController(text: widget.initialUrl ?? '');
  final _guideController = TextEditingController();
  var _allowPrivateNetwork = false;

  @override
  void dispose() {
    _controller.dispose();
    _guideController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ImportForm(
    title: context.tr('Add playlist URL'),
    onSubmit: _submit,
    allowPrivateNetwork: _allowPrivateNetwork,
    onAllowPrivateNetwork: (value) =>
        setState(() => _allowPrivateNetwork = value),
    children: [
      Text(
        context.tr(
          'The address is opened directly from this computer. HTTPS is recommended.',
        ),
      ),
      const SizedBox(height: 16),
      TextField(
        key: const Key('playlist-url-field'),
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: context.tr('Playlist address'),
          hintText: 'https://provider.example/playlist.m3u',
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('guide-url-field'),
        controller: _guideController,
        keyboardType: TextInputType.url,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: context.tr('XMLTV guide address (optional)'),
          hintText: 'https://provider.example/guide.xml',
        ),
      ),
    ],
  );

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    final guide = _guideController.text.trim();
    Navigator.pop(
      context,
      _UrlImportRequest(
        url: value,
        guideUrl: guide.isEmpty ? null : guide,
        allowPrivateNetwork: _allowPrivateNetwork,
      ),
    );
  }
}

class _XtreamImportRequest {
  const _XtreamImportRequest({
    required this.server,
    required this.username,
    required this.password,
    required this.allowPrivateNetwork,
  });

  final String server;
  final String username;
  final String password;
  final bool allowPrivateNetwork;
}

class _XtreamImportDialog extends StatefulWidget {
  const _XtreamImportDialog({this.initial});

  final ParsedXtreamCredentials? initial;

  @override
  State<_XtreamImportDialog> createState() => _XtreamImportDialogState();
}

class _XtreamImportDialogState extends State<_XtreamImportDialog> {
  late final _serverController = TextEditingController(
    text: widget.initial?.server ?? '',
  );
  late final _usernameController = TextEditingController(
    text: widget.initial?.username ?? '',
  );
  late final _passwordController = TextEditingController(
    text: widget.initial?.password ?? '',
  );
  var _allowPrivateNetwork = false;

  void _applyParsed(ParsedXtreamCredentials creds) {
    _serverController.text = creds.server;
    _usernameController.text = creds.username;
    _passwordController.text = creds.password;
  }

  Future<void> _pasteCredentials() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted || text.isEmpty) return;
    final parsed = SmartPaste.extractXtream(text);
    if (parsed != null) setState(() => _applyParsed(parsed));
  }

  @override
  void dispose() {
    _serverController.clear();
    _usernameController.clear();
    _passwordController.clear();
    _serverController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ImportForm(
    title: context.tr('Use Xtream login'),
    onSubmit: _submit,
    allowPrivateNetwork: _allowPrivateNetwork,
    onAllowPrivateNetwork: (value) =>
        setState(() => _allowPrivateNetwork = value),
    children: [
      Text(
        context.tr(
          'Enter the login issued by a provider you are authorized to use.',
        ),
      ),
      const SizedBox(height: 14),
      TextField(
        key: const Key('xtream-server-field'),
        controller: _serverController,
        autofocus: true,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.next,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (value) {
          final parsed = SmartPaste.extractXtream(value);
          if (parsed != null) setState(() => _applyParsed(parsed));
        },
        decoration: InputDecoration(
          labelText: context.tr('Server address'),
          hintText: 'https://provider.example:443',
          suffixIcon: IconButton(
            key: const Key('xtream-paste-credentials'),
            tooltip: context.strings.pasteCredentials,
            onPressed: () => unawaited(_pasteCredentials()),
            icon: const Icon(Icons.content_paste_rounded, size: 18),
          ),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('xtream-username-field'),
        controller: _usernameController,
        textInputAction: TextInputAction.next,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(labelText: context.tr('Username')),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('xtream-password-field'),
        controller: _passwordController,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(labelText: context.tr('Password')),
      ),
      const SizedBox(height: 10),
      Text(
        context.tr(
          'Use HTTPS when available. HTTP exposes the login and stream traffic to the network.',
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );

  void _submit() {
    final server = _serverController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (server.isEmpty || username.isEmpty || password.isEmpty) return;
    final request = _XtreamImportRequest(
      server: server,
      username: username,
      password: password,
      allowPrivateNetwork: _allowPrivateNetwork,
    );
    _serverController.clear();
    _usernameController.clear();
    _passwordController.clear();
    Navigator.pop(context, request);
  }
}

/// The frame both import forms share: the fields, the local-network opt-in and
/// the notice about trusting the source.
class _ImportForm extends StatelessWidget {
  const _ImportForm({
    required this.title,
    required this.children,
    required this.allowPrivateNetwork,
    required this.onAllowPrivateNetwork,
    required this.onSubmit,
  });

  final String title;
  final List<Widget> children;
  final bool allowPrivateNetwork;
  final ValueChanged<bool> onAllowPrivateNetwork;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    scrollable: true,
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...children,
          const SizedBox(height: 6),
          PrivateNetworkOption(
            value: allowPrivateNetwork,
            onChanged: onAllowPrivateNetwork,
          ),
          const SizedBox(height: 10),
          const ProviderTrustNotice(),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.strings.cancel),
      ),
      FilledButton(
        onPressed: onSubmit,
        child: Text(context.strings.importAction),
      ),
    ],
  );
}
