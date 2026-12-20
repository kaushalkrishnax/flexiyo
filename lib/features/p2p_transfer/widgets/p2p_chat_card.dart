import 'package:flexiyo/features/p2p_transfer/models/p2p_signal_message.dart';
import 'package:flexiyo/features/p2p_transfer/models/p2p_transfer_models.dart';
import 'package:flexiyo/features/p2p_transfer/providers/p2p_transfer_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class P2pChatCard extends ConsumerStatefulWidget {
  const P2pChatCard({
    super.key,
    required this.chatId,
    required this.peerLabel,
    required this.signal,
    required this.isMine,
    this.onOpenDetails,
  });

  final String chatId;
  final String peerLabel;
  final P2pSignalMessage signal;
  final bool isMine;
  final VoidCallback? onOpenDetails;

  @override
  ConsumerState<P2pChatCard> createState() => _P2pChatCardState();
}

class _P2pChatCardState extends ConsumerState<P2pChatCard> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(p2pTransferProvider.notifier).syncFromSignal(
            chatId: widget.chatId,
            peerLabel: widget.peerLabel,
            signal: widget.signal,
            isMine: widget.isMine,
          );
    });
  }

  @override
  void didUpdateWidget(covariant P2pChatCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signal.transferId != widget.signal.transferId ||
        oldWidget.signal.type != widget.signal.type ||
        oldWidget.signal.status != widget.signal.status) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(p2pTransferProvider.notifier).syncFromSignal(
              chatId: widget.chatId,
              peerLabel: widget.peerLabel,
              signal: widget.signal,
              isMine: widget.isMine,
            );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final state = ref.watch(p2pTransferProvider);
    final session = state.sessions[widget.signal.transferId];

    if (widget.signal.type != P2pSignalType.offer) {
      return _CompactStatusPill(
        signal: widget.signal,
        isMine: widget.isMine,
        isDark: isDark,
      );
    }

    final file = session?.file ?? widget.signal.file;
    final fileName = file?.name ?? 'Direct file';
    final fileSize = file != null ? formatBytesCompact(file.size) : '';
    final status = session?.status ??
        (widget.signal.isExpired
            ? P2pTransferStatus.expired
            : P2pTransferStatus.awaitingAccept);
    final isExpired = status == P2pTransferStatus.expired ||
        (status == P2pTransferStatus.awaitingAccept && widget.signal.isExpired);

    final surfaceColor = isDark
        ? const Color(0xFF191D28)
        : const Color(0xFFF3F5F8);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0B1220);
    final textSecondary = textPrimary.withValues(alpha: 0.65);

    return GestureDetector(
      onTap: () {
        ref
            .read(p2pTransferProvider.notifier)
            .selectTransfer(widget.signal.transferId);
        widget.onOpenDetails?.call();
      },
      child: Container(
        constraints: const BoxConstraints(maxWidth: 270),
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
                    color: const Color(0xFF1572DB).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Center(
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedPeerToPeer02,
                      size: 20,
                      color: Color(0xFF1572DB),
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
                        fileSize.isNotEmpty
                            ? '$fileSize  Direct P2P'
                            : 'Direct P2P',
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
            if (status == P2pTransferStatus.transferring ||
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
                    '${((session?.progress ?? 0) * 100).round()}%',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    formatSpeedCompact(session?.speedBytesPerSec ?? 0),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: textSecondary,
                    ),
                  ),
                ],
              ),
            ] else ...[
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: _statusColor(status, isExpired)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isExpired ? 'Expired' : status.label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: _statusColor(status, isExpired),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (session?.sha256Verified == true)
                    const Icon(
                      Icons.verified_outlined,
                      size: 16,
                      color: Color(0xFF16A34A),
                    ),
                ],
              ),
            ],
            if (!widget.isMine &&
                status == P2pTransferStatus.awaitingAccept &&
                !isExpired) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => ref
                          .read(p2pTransferProvider.notifier)
                          .declineOffer(widget.signal.transferId),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('Decline'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => ref
                          .read(p2pTransferProvider.notifier)
                          .acceptOffer(widget.signal.transferId),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('Accept'),
                    ),
                  ),
                ],
              ),
            ],
            if (widget.isMine &&
                (isExpired || status == P2pTransferStatus.failed) &&
                session?.localFilePath != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(
                  onPressed: () => ref
                      .read(p2pTransferProvider.notifier)
                      .retryOffer(widget.signal.transferId),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 34),
                  ),
                  child: const Text('Send new offer'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Color _statusColor(P2pTransferStatus status, bool isExpired) {
    if (isExpired || status == P2pTransferStatus.failed) {
      return const Color(0xFFDC2626);
    }
    if (status == P2pTransferStatus.completed) {
      return const Color(0xFF16A34A);
    }
    if (status == P2pTransferStatus.cancelled ||
        status == P2pTransferStatus.declined) {
      return const Color(0xFF6B7280);
    }
    return const Color(0xFF1572DB);
  }
}

class _CompactStatusPill extends StatelessWidget {
  const _CompactStatusPill({
    required this.signal,
    required this.isMine,
    required this.isDark,
  });

  final P2pSignalMessage signal;
  final bool isMine;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final bg = isMine
        ? const Color(0xFF1572DB).withValues(alpha: 0.16)
        : (isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06));
    final fg = isDark ? Colors.white : const Color(0xFF0B1220);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(
            icon: HugeIcons.strokeRoundedPeerToPeer02,
            size: 16,
            color: fg.withValues(alpha: 0.8),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              signal.previewLabel,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: fg.withValues(alpha: 0.88),
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
