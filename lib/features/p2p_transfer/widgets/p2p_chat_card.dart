import 'package:flexiyo/features/p2p_transfer/models/p2p_signal_message.dart';
import 'package:flexiyo/features/p2p_transfer/models/p2p_transfer_models.dart';
import 'package:flexiyo/features/p2p_transfer/providers/p2p_transfer_provider.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_local_store.dart';
import 'package:flexiyo/features/p2p_transfer/widgets/p2p_file_preview_strip.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

const MethodChannel _p2pFolderChannel =
    MethodChannel('com.flexiyo.flexiyo/p2p_transfer');

class P2pChatCard extends ConsumerStatefulWidget {
  const P2pChatCard({
    super.key,
    required this.chatId,
    required this.messageId,
    required this.peerLabel,
    required this.signal,
    required this.isMine,
  });

  final String chatId;
  final String messageId;
  final String peerLabel;
  final P2pSignalMessage signal;
  final bool isMine;

  @override
  ConsumerState<P2pChatCard> createState() => _P2pChatCardState();
}

class _P2pChatCardState extends ConsumerState<P2pChatCard> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void didUpdateWidget(covariant P2pChatCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signal.transferId != widget.signal.transferId ||
        oldWidget.signal.type != widget.signal.type ||
        oldWidget.signal.status != widget.signal.status) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    }
  }

  void _sync() {
    if (!mounted) return;
    ref.read(p2pTransferProvider.notifier).syncFromSignal(
          chatId: widget.chatId,
          messageId: widget.messageId,
          peerLabel: widget.peerLabel,
          signal: widget.signal,
          isMine: widget.isMine,
        );
  }

  Future<void> _openReceivedFile(P2pTransferSession? session) async {
    if (kIsWeb) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('File saved to your browser Downloads folder.'),
        ),
      );
      return;
    }
    final stored = session?.savedFilePath ??
        await P2pLocalStore.instance
            .getReceivedFilePath(widget.signal.transferId);
    final folderPath = (stored != null && stored.isNotEmpty)
        ? p.dirname(stored)
        : '/storage/emulated/0/Download/Flexiyo/Transfers';

    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final opened = await _p2pFolderChannel.invokeMethod<bool>(
          'openFolder',
          <String, dynamic>{'folderPath': folderPath},
        );
        if (opened == true) return;
      } catch (_) {}
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Saved in Downloads/Flexiyo/Transfers'),
        ),
      );
      return;
    }

    try {
      await launchUrl(Uri.directory(folderPath));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved in $folderPath')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final state = ref.watch(p2pTransferProvider);
    final session = state.sessions[widget.signal.transferId];

    if (!widget.signal.isRequestBubble) {
      return const SizedBox.shrink();
    }

    final file = session?.file ?? widget.signal.file;
    final fileName = file?.name ?? 'Direct file';
    final totalSize = file?.size ?? 0;
    final status = session?.status ?? P2pTransferStatus.awaitingAccept;
    final isExpired = status == P2pTransferStatus.expired;

    final surfaceColor =
        isDark ? const Color(0xFF191D28) : const Color(0xFFF3F5F8);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0B1220);
    final textSecondary = textPrimary.withValues(alpha: 0.65);

    return Container(
      constraints: const BoxConstraints(maxWidth: 278),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: Icon(
                    p2pMediaIconForMime(file?.mime ?? ''),
                    size: 20,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${formatBytesCompact(totalSize)}  Direct P2P',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (status == P2pTransferStatus.connecting ||
              status == P2pTransferStatus.gatheringIce) ...[
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  'Connecting devices...',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ] else if (status == P2pTransferStatus.transferring ||
              status == P2pTransferStatus.verifying) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: session?.progress,
                minHeight: 6,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${formatBytesCompact(session?.bytesTransferred ?? 0)} / ${formatBytesCompact(totalSize)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: textSecondary,
                  ),
                ),
                Text(
                  '${((session?.speedBytesPerSec ?? 0) / (1024 * 1024)).toStringAsFixed(1)} MB/s',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            if (session?.etaSeconds != null) ...[
              const SizedBox(height: 2),
              Text(
                formatEtaCompact(session!.etaSeconds),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => ref
                    .read(p2pTransferProvider.notifier)
                    .cancelTransfer(widget.signal.transferId),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 32),
                ),
                child: const Text('Cancel'),
              ),
            ),
          ] else if (status == P2pTransferStatus.completed) ...[
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_outlined,
                    size: 16,
                    color: Color(0xFF16A34A),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    widget.isMine ? 'Sent' : 'Received',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: const Color(0xFF16A34A),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  if (!widget.isMine)
                    FilledButton.tonal(
                      onPressed: () => _openReceivedFile(session),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 30),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: const Text('Open'),
                    ),
                ],
              ),
            ),
          ] else if (status == P2pTransferStatus.awaitingAccept &&
              !isExpired) ...[
            if (widget.isMine) ...[
              Text(
                'Waiting for recipient...',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => ref
                      .read(p2pTransferProvider.notifier)
                      .cancelTransfer(widget.signal.transferId),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Text('Cancel'),
                ),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => ref
                          .read(p2pTransferProvider.notifier)
                          .declineInvite(widget.signal.transferId),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 34),
                      ),
                      child: const Text('Decline'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => ref
                          .read(p2pTransferProvider.notifier)
                          .acceptInvite(widget.signal.transferId),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 34),
                      ),
                      child: const Text('Accept'),
                    ),
                  ),
                ],
              ),
            ],
          ] else ...[
            Text(
              isExpired
                  ? 'Expired'
                  : (session?.errorMessage ?? status.label),
              style: theme.textTheme.bodySmall?.copyWith(
                color: status == P2pTransferStatus.failed || isExpired
                    ? const Color(0xFFDC2626)
                    : textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
