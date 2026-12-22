import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../app/desktop_l10n.dart';
import 'source_rail.dart';

/// The shape of the library while it is being opened.
class LibrarySkeleton extends StatelessWidget {
  const LibrarySkeleton({super.key});

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: SourceRail.compactWidth),
        VerticalDivider(),
        SizedBox(
          width: 300,
          child: SingleChildScrollView(
            physics: NeverScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Block(width: double.infinity, height: 38),
                SizedBox(height: 16),
                _RowBlock(150),
                _RowBlock(110),
                _RowBlock(170),
                _RowBlock(130),
                _RowBlock(150),
                _RowBlock(120),
              ],
            ),
          ),
        ),
        VerticalDivider(),
        Expanded(child: SizedBox()),
      ],
    ),
  );
}

class _RowBlock extends StatelessWidget {
  const _RowBlock(this.nameWidth);

  final double nameWidth;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    child: Row(
      children: [
        const _Block(width: 36, height: 36),
        const SizedBox(width: 12),
        _Block(width: nameWidth, height: 12),
      ],
    ),
  );
}

class _Block extends StatelessWidget {
  const _Block({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: KlipaColors.inkSurface,
      borderRadius: BorderRadius.circular(KlipaRadius.chip),
    ),
  );
}

/// Covers the library while an operation changes it.
class OperationOverlay extends StatelessWidget {
  const OperationOverlay({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) => AbsorbPointer(
    child: ColoredBox(
      color: const Color(0x99000000),
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: KlipaColors.inkSurface,
            borderRadius: BorderRadius.circular(KlipaRadius.control),
            border: Border.all(color: KlipaColors.borderStrong),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const DesktopTallyLoader(size: 18),
                const SizedBox(width: 12),
                Text(
                  message,
                  key: const Key('operation-message'),
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Says how an operation ended. A result leaves by itself; an error stays until
/// it is dismissed.
class LibraryNotice extends StatefulWidget {
  const LibraryNotice({
    required this.message,
    required this.isError,
    required this.onDismiss,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  State<LibraryNotice> createState() => _LibraryNoticeState();
}

class _LibraryNoticeState extends State<LibraryNotice> {
  static const _visibleDuration = Duration(seconds: 5);

  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void didUpdateWidget(LibraryNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message != widget.message ||
        oldWidget.isError != widget.isError) {
      _restart();
    }
  }

  void _restart() {
    _timer?.cancel();
    _timer = widget.isError ? null : Timer(_visibleDuration, widget.onDismiss);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxWidth: (MediaQuery.sizeOf(context).width - 32).clamp(0, 460),
    ),
    child: Material(
      key: const Key('library-notice'),
      color: KlipaColors.inkSurface,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KlipaRadius.control),
        side: const BorderSide(color: KlipaColors.borderStrong),
      ),
      child: Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 6, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.isError
                    ? Icons.error_outline_rounded
                    : Icons.check_rounded,
                color: widget.isError
                    ? KlipaColors.danger
                    : KlipaColors.foregroundMuted,
                size: 18,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  widget.message,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              const SizedBox(width: 8),
              if (widget.actionLabel case final label?)
                TextButton(onPressed: widget.onAction, child: Text(label)),
              IconButton(
                tooltip: context.tr('Dismiss'),
                onPressed: widget.onDismiss,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
