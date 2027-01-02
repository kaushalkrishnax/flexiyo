import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/models/calls/call_signal_message.dart';
import 'package:flexiyo/providers/calls/call_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

class CallChatCard extends ConsumerWidget {
  const CallChatCard({
    super.key,
    required this.chatId,
    required this.peerProfileId,
    required this.peerUsername,
    this.peerDisplayName,
    this.peerAvatarUrl,
    required this.signal,
    required this.createdAt,
    required this.isMine,
  });

  final String chatId;
  final String peerProfileId;
  final String peerUsername;
  final String? peerDisplayName;
  final String? peerAvatarUrl;
  final CallSignalMessage signal;
  final DateTime createdAt;
  final bool isMine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final activeSession = ref.watch(callProvider);
    final liveSnapshot = ref.watch(callSnapshotProvider)[
        CallSnapshotNotifier.snapshotKey(signal.callId, chatId: chatId)];

    final effectiveStatus = _resolveEffectiveStatus(
      activeSession: activeSession,
      liveSnapshot: liveSnapshot,
    );
    final effectiveDuration =
        liveSnapshot?.durationSeconds ?? signal.durationSeconds;

    final cardBg = cs.surfaceContainerHighest;
    final buttonBg = cs.surfaceContainerHigh;
    final titleColor = cs.onSurface;
    final subtitleColor = cs.onSurfaceVariant;

    final bool isMissedOrDeclined =
        effectiveStatus == CallSnapshotStatus.missed ||
            effectiveStatus == CallSnapshotStatus.declined;
    final bool isJoinable = effectiveStatus == CallSnapshotStatus.join;
    final bool isCalling = effectiveStatus == CallSnapshotStatus.calling;

    final Color badgeColor = isMissedOrDeclined
        ? cs.error
        : isJoinable
            ? const Color(0xFF34C759)
            : cs.surfaceContainerHigh;

    final Color badgeIconColor =
        isMissedOrDeclined || isJoinable ? cs.onPrimary : titleColor;

    final List<List<dynamic>> badgeHugeIcon = switch (effectiveStatus) {
      CallSnapshotStatus.declined => signal.isVideo
          ? HugeIcons.strokeRoundedVideoOff
          : HugeIcons.strokeRoundedCallEnd03,
      CallSnapshotStatus.missed => signal.isVideo
          ? HugeIcons.strokeRoundedVideoOff
          : HugeIcons.strokeRoundedCallMissed03,
      CallSnapshotStatus.calling => signal.isVideo
          ? HugeIcons.strokeRoundedVideo01
          : (isMine
              ? HugeIcons.strokeRoundedCalling02
              : HugeIcons.strokeRoundedCallRinging04),
      CallSnapshotStatus.join => signal.isVideo
          ? HugeIcons.strokeRoundedVideo01
          : (isMine
              ? HugeIcons.strokeRoundedCalling02
              : HugeIcons.strokeRoundedCallRinging04),
      CallSnapshotStatus.ended => signal.isVideo
          ? HugeIcons.strokeRoundedVideo01
          : (isMine
              ? HugeIcons.strokeRoundedCallOutgoing04
              : HugeIcons.strokeRoundedCallIncoming04),
    };

    final Widget badgeIconWidget = HugeIcon(
      icon: badgeHugeIcon,
      color: badgeIconColor,
      size: 22,
    );

    final String title = switch (effectiveStatus) {
      CallSnapshotStatus.calling => isMine ? 'Calling...' : signal.titleLabel,
      CallSnapshotStatus.join => signal.titleLabel,
      CallSnapshotStatus.missed => signal.isGroupCall
          ? (signal.isVideo
              ? 'Missed group video call'
              : 'Missed group audio call')
          : (signal.isVideo ? 'Missed video call' : 'Missed audio call'),
      CallSnapshotStatus.declined => signal.isGroupCall
          ? (signal.isVideo
              ? 'Declined group video call'
              : 'Declined group audio call')
          : (signal.isVideo ? 'Declined video call' : 'Declined audio call'),
      CallSnapshotStatus.ended => signal.titleLabel,
    };

    final timeStr =
        DateFormat('h:mm a').format(createdAt.toLocal()).toLowerCase();
    final durationStr = CallSignalMessage(
      callId: signal.callId,
      callType: signal.callType,
      status: effectiveStatus,
      startedAtMs: signal.startedAtMs,
      durationSeconds: effectiveDuration,
    ).formatDuration();
    final String subtitle = isCalling
        ? (signal.isVideo ? 'Video call · $timeStr' : 'Audio call · $timeStr')
        : isJoinable
            ? 'In progress'
            : durationStr.isNotEmpty
                ? '$durationStr · $timeStr'
                : timeStr;

    final bool showActionButton = isJoinable ||
        (isCalling && isMine) ||
        (isCalling && !isMine) ||
        isMissedOrDeclined;
    final String actionLabel = isJoinable
        ? 'Join'
        : isCalling
            ? (isMine ? 'Cancel' : 'Join')
            : isMissedOrDeclined
                ? 'Call back'
                : '';

    final Color actionBg = isJoinable || (isCalling && !isMine)
        ? const Color(0xFF34C759)
        : buttonBg;
    final Color actionFg =
        isJoinable || (isCalling && !isMine) ? Colors.white : titleColor;

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _handleAction(
          ref,
          effectiveStatus: effectiveStatus,
        ),
        child: Container(
          width: 204,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: badgeColor,
                      shape: BoxShape.circle,
                    ),
                    child: Center(child: badgeIconWidget),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: titleColor,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: subtitleColor,
                            fontSize: 13,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (showActionButton) ...[
                const SizedBox(height: 12),
                Material(
                  color: actionBg,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _handleAction(
                      ref,
                      effectiveStatus: effectiveStatus,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Center(
                        child: Text(
                          actionLabel,
                          style: TextStyle(
                            color: actionFg,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  CallSnapshotStatus _resolveEffectiveStatus({
    required CallSession? activeSession,
    required ({CallSnapshotStatus status, int durationSeconds})? liveSnapshot,
  }) {
    if (activeSession != null &&
        activeSession.callId == signal.callId &&
        activeSession.chatId == chatId) {
      if (activeSession.isConnected) return CallSnapshotStatus.join;
      if (activeSession.phase == CallPhase.incomingRinging) {
        return CallSnapshotStatus.join;
      }
      if (activeSession.phase == CallPhase.outgoingRinging) {
        return CallSnapshotStatus.calling;
      }
    }
    if (liveSnapshot != null) return liveSnapshot.status;
    if (signal.status == CallSnapshotStatus.calling ||
        signal.status == CallSnapshotStatus.join) {
      final started = DateTime.fromMillisecondsSinceEpoch(
        signal.startedAtMs > 0
            ? signal.startedAtMs
            : createdAt.millisecondsSinceEpoch,
      );
      if (DateTime.now().difference(started) > const Duration(seconds: 60)) {
        return CallSnapshotStatus.missed;
      }
    }
    return signal.status;
  }

  void _handleAction(
    WidgetRef ref, {
    required CallSnapshotStatus effectiveStatus,
  }) {
    final controller = ref.read(callProvider.notifier);
    final active = ref.read(callProvider);

    if (effectiveStatus == CallSnapshotStatus.calling && isMine) {
      if (active?.callId == signal.callId && active?.chatId == chatId) {
        controller.endCall(reason: 'cancelled');
      }
      return;
    }

    if ((effectiveStatus == CallSnapshotStatus.join ||
            effectiveStatus == CallSnapshotStatus.calling) &&
        active?.callId == signal.callId &&
        active?.chatId == chatId &&
        active?.phase == CallPhase.incomingRinging) {
      controller.acceptIncomingCall();
      return;
    }

    controller.startCall(
      chatId: chatId,
      peerProfileId: peerProfileId,
      peerUsername: peerUsername,
      peerDisplayName: peerDisplayName,
      peerAvatarUrl: peerAvatarUrl,
      type: signal.callType,
    );
  }
}
