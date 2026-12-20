import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flexiyo/features/p2p_transfer/models/p2p_transfer_models.dart';
import 'package:flexiyo/features/p2p_transfer/providers/p2p_transfer_provider.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class P2pTransferScreen extends ConsumerStatefulWidget {
  const P2pTransferScreen({super.key});

  @override
  ConsumerState<P2pTransferScreen> createState() => _P2pTransferScreenState();
}

class _P2pTransferScreenState extends ConsumerState<P2pTransferScreen> {
  bool _tuningExpanded = false;
  late final TextEditingController _turnUrlCtrl;
  late final TextEditingController _turnUserCtrl;
  late final TextEditingController _turnPassCtrl;

  @override
  void initState() {
    super.initState();
    final tuning = ref.read(p2pTransferProvider).tuning;
    _turnUrlCtrl = TextEditingController(text: tuning.turnUrl);
    _turnUserCtrl = TextEditingController(text: tuning.turnUsername);
    _turnPassCtrl = TextEditingController(text: tuning.turnCredential);
  }

  @override
  void dispose() {
    _turnUrlCtrl.dispose();
    _turnUserCtrl.dispose();
    _turnPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndSendFile() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    final file = files.first;
    final filePath = file.path;
    if (filePath == null || filePath.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not access selected file path.')),
      );
      return;
    }

    if (!mounted) return;
    final selectedChat = await _showRecipientPicker(context);
    if (selectedChat == null || !mounted) return;

    final peerLabel = selectedChat.otherName?.isNotEmpty == true
        ? selectedChat.otherName!
        : '@${selectedChat.otherUsername}';

    final fileSize = await File(filePath).length();
    await ref.read(p2pTransferProvider.notifier).startSend(
          chatId: selectedChat.id,
          peerLabel: peerLabel,
          filePath: filePath,
          fileName: file.name,
          fileSize: fileSize,
          mime: _guessMime(file.extension),
        );
  }

  Future<Chat?> _showRecipientPicker(BuildContext context) async {
    final chats = ref
        .read(chatsProvider)
        .chats
        .where((c) => c.requestStatus != 'pending')
        .toList();
    if (chats.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Start a chat first to send a file directly.')),
      );
      return null;
    }
    return showModalBottomSheet<Chat>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Text(
                  'Send directly to',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: chats.length,
                  itemBuilder: (_, index) {
                    final chat = chats[index];
                    final displayName = chat.otherName?.isNotEmpty == true
                        ? chat.otherName!
                        : chat.otherUsername;
                    return ListTile(
                      leading: CachedAvatar(
                        url: chat.otherAvatarUrl,
                        size: 40,
                        fallbackText: displayName,
                      ),
                      title: Text(displayName),
                      subtitle: Text('@${chat.otherUsername}'),
                      onTap: () => Navigator.of(ctx).pop(chat),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showDiagnosticsSheet(P2pTransferSession session) {
    final diag = session.diagnostics;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ICE Diagnostics',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                _diagRow('ICE state', diag.iceState),
                _diagRow('Peer state', diag.peerState),
                _diagRow('Gathering time', '${diag.gatheringDurationMs} ms'),
                _diagRow('IPv4 candidates', '${diag.ipv4Count}'),
                _diagRow('IPv6 candidates', '${diag.ipv6Count}'),
                _diagRow('Host / srflx / prflx / relay',
                    '${diag.hostCount} / ${diag.srflxCount} / ${diag.prflxCount} / ${diag.relayCount}'),
                if (session.computedSha256 != null &&
                    session.computedSha256!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'SHA256',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  SelectableText(
                    session.computedSha256!,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _diagRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w500)),
          Text(value),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final state = ref.watch(p2pTransferProvider);
    final active = state.activeSessions;
    final history = state.historySessions;
    final bottomInset = MediaQuery.paddingOf(context).bottom + 92;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(18, 12, 18, bottomInset),
          children: [
            Row(
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedPeerToPeer02,
                  size: 28,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Direct Share',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'Device to device over WebRTC. Zero server file bytes.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface
                              .withValues(alpha: 0.62),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SendActionCard(
              isDark: isDark,
              onSendPressed: _pickAndSendFile,
            ),
            const SizedBox(height: 14),
            _buildNetworkTuningPanel(theme, state.tuning, isDark),
            if (active.isNotEmpty) ...[
              const SizedBox(height: 22),
              Text(
                'Active Transfers',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              for (final session in active) ...[
                _TransferTile(
                  session: session,
                  isDark: isDark,
                  highlighted: state.selectedTransferId == session.transferId,
                  onAccept: () => ref
                      .read(p2pTransferProvider.notifier)
                      .acceptOffer(session.transferId),
                  onDecline: () => ref
                      .read(p2pTransferProvider.notifier)
                      .declineOffer(session.transferId),
                  onCancel: () => ref
                      .read(p2pTransferProvider.notifier)
                      .cancelTransfer(session.transferId),
                  onRetry: () => ref
                      .read(p2pTransferProvider.notifier)
                      .retryOffer(session.transferId),
                  onDiagnostics: () => _showDiagnosticsSheet(session),
                ),
                const SizedBox(height: 10),
              ],
            ],
            const SizedBox(height: 22),
            Text(
              'History',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            if (history.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.04)
                      : Colors.black.withValues(alpha: 0.03),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(
                  'Completed, expired, and failed direct transfers appear here.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color:
                        theme.colorScheme.onSurface.withValues(alpha: 0.58),
                  ),
                ),
              )
            else
              for (final session in history) ...[
                _TransferTile(
                  session: session,
                  isDark: isDark,
                  highlighted: state.selectedTransferId == session.transferId,
                  onRetry: () => ref
                      .read(p2pTransferProvider.notifier)
                      .retryOffer(session.transferId),
                  onDiagnostics: () => _showDiagnosticsSheet(session),
                ),
                const SizedBox(height: 10),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildNetworkTuningPanel(
    ThemeData theme,
    P2pNetworkTuning tuning,
    bool isDark,
  ) {
    final notifier = ref.read(p2pTransferProvider.notifier);
    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.black.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: _tuningExpanded,
          onExpansionChanged: (open) => setState(() => _tuningExpanded = open),
          title: Text(
            'Network Tuning',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            tuning.useTurn
                ? 'STUN with diagnostic TURN enabled'
                : 'STUN only (TURN disabled)',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('ICE gathering timeout'),
                Text('${tuning.iceGatheringTimeoutSeconds}s'),
              ],
            ),
            Slider(
              value: tuning.iceGatheringTimeoutSeconds.toDouble(),
              min: 3,
              max: 20,
              divisions: 17,
              onChanged: (val) => notifier.updateTuning(
                tuning.copyWith(iceGatheringTimeoutSeconds: val.round()),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Chunk size'),
                DropdownButton<int>(
                  value: tuning.chunkSize,
                  underline: const SizedBox.shrink(),
                  items: const <DropdownMenuItem<int>>[
                    DropdownMenuItem(value: 16384, child: Text('16 KB')),
                    DropdownMenuItem(value: 32768, child: Text('32 KB')),
                    DropdownMenuItem(value: 65536, child: Text('64 KB')),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      notifier.updateTuning(tuning.copyWith(chunkSize: val));
                    }
                  },
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ordered DataChannel'),
              value: tuning.ordered,
              onChanged: (val) =>
                  notifier.updateTuning(tuning.copyWith(ordered: val)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Diagnostic TURN relay'),
              subtitle: const Text('Off by default. Used only for diagnostics.'),
              value: tuning.useTurn,
              onChanged: (val) =>
                  notifier.updateTuning(tuning.copyWith(useTurn: val)),
            ),
            if (tuning.useTurn) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _turnUrlCtrl,
                decoration: const InputDecoration(
                  labelText: 'TURN URL',
                  hintText: 'turn:example.com:3478',
                ),
                onChanged: (val) =>
                    notifier.updateTuning(tuning.copyWith(turnUrl: val)),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _turnUserCtrl,
                decoration: const InputDecoration(labelText: 'TURN username'),
                onChanged: (val) =>
                    notifier.updateTuning(tuning.copyWith(turnUsername: val)),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _turnPassCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'TURN credential'),
                onChanged: (val) =>
                    notifier.updateTuning(tuning.copyWith(turnCredential: val)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _guessMime(String? ext) {
    switch (ext?.toLowerCase()) {
      case 'mp4':
      case 'mov':
      case 'mkv':
        return 'video/${ext!.toLowerCase() == 'mov' ? 'quicktime' : ext.toLowerCase()}';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'pdf':
        return 'application/pdf';
      case 'zip':
        return 'application/zip';
      default:
        return 'application/octet-stream';
    }
  }
}

class _SendActionCard extends StatelessWidget {
  const _SendActionCard({
    required this.isDark,
    required this.onSendPressed,
  });

  final bool isDark;
  final VoidCallback onSendPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF1572DB).withValues(alpha: isDark ? 0.2 : 0.1),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xFF1572DB),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Center(
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedFileUpload,
                size: 24,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Send a file directly',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Encrypted offer sent in chat. Transfer runs peer to peer.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: onSendPressed,
            child: const Text('Pick'),
          ),
        ],
      ),
    );
  }
}

class _TransferTile extends StatelessWidget {
  const _TransferTile({
    required this.session,
    required this.isDark,
    required this.highlighted,
    this.onAccept,
    this.onDecline,
    this.onCancel,
    this.onRetry,
    this.onDiagnostics,
  });

  final P2pTransferSession session;
  final bool isDark;
  final bool highlighted;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;
  final VoidCallback? onDiagnostics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dirLabel = session.direction == P2pTransferDirection.send
        ? 'To ${session.peerLabel}'
        : 'From ${session.peerLabel}';
    final isExpired = session.status == P2pTransferStatus.expired ||
        (session.status == P2pTransferStatus.awaitingAccept &&
            session.isOfferExpired);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(18),
        border: highlighted
            ? Border.all(color: const Color(0xFF1572DB), width: 1.5)
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      session.file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$dirLabel  ${formatBytesCompact(session.file.size)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color:
                            theme.colorScheme.onSurface.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'ICE diagnostics',
                onPressed: onDiagnostics,
                icon: const Icon(Icons.analytics_outlined, size: 20),
              ),
            ],
          ),
          if (session.status == P2pTransferStatus.transferring ||
              session.status == P2pTransferStatus.verifying) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: session.progress,
                minHeight: 6,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${(session.progress * 100).round()}%  ${formatSpeedCompact(session.speedBytesPerSec)}',
                  style: theme.textTheme.labelSmall,
                ),
                Text(
                  formatEtaCompact(session.etaSeconds),
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                isExpired ? 'Offer expired' : session.status.label,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (session.sha256Verified == true) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.verified_outlined,
                  size: 15,
                  color: Color(0xFF16A34A),
                ),
              ],
              const Spacer(),
              if (session.status == P2pTransferStatus.awaitingAccept &&
                  session.direction == P2pTransferDirection.receive &&
                  !isExpired) ...[
                TextButton(onPressed: onDecline, child: const Text('Decline')),
                FilledButton(onPressed: onAccept, child: const Text('Accept')),
              ] else if (session.status.isActive && onCancel != null) ...[
                TextButton(onPressed: onCancel, child: const Text('Cancel')),
              ] else if ((isExpired ||
                      session.status == P2pTransferStatus.failed) &&
                  session.direction == P2pTransferDirection.send &&
                  session.localFilePath != null &&
                  onRetry != null) ...[
                FilledButton.tonal(
                  onPressed: onRetry,
                  child: const Text('Retry'),
                ),
              ],
            ],
          ),
          if (session.errorMessage != null &&
              session.errorMessage!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              session.errorMessage!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: const Color(0xFFDC2626),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
