import 'dart:ui' show ImageFilter;

import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

// Partition top rows first and bottom most row last while capping at 2 cards per row.
List<int> computeGroupRowPartition(int remoteCount) {
  switch (remoteCount) {
    case 0:
      return const <int>[];
    case 1:
      return const <int>[1];
    case 2:
      return const <int>[1, 1];
    case 3:
      return const <int>[1, 2];
    case 4:
      return const <int>[2, 2];
    case 5:
      return const <int>[2, 2, 1];
    case 6:
      return const <int>[2, 2, 2];
    default:
      return const <int>[2, 2, 2, 1];
  }
}

class GroupCallGrid extends StatelessWidget {
  const GroupCallGrid({
    super.key,
    required this.participants,
    required this.maximizedProfileId,
    required this.onDoubleTapParticipant,
    required this.onTapStripParticipant,
    required this.renderersByProfile,
    this.localProfileId,
    this.mirrorLocal = false,
    this.onStopSharing,
  });

  final List<CallParticipant> participants;
  final String? maximizedProfileId;
  final ValueChanged<String> onDoubleTapParticipant;
  final ValueChanged<String> onTapStripParticipant;
  final Map<String, RTCVideoRenderer> renderersByProfile;
  final String? localProfileId;
  final bool mirrorLocal;
  final VoidCallback? onStopSharing;

  @override
  Widget build(BuildContext context) {
    if (participants.isEmpty) {
      return const SizedBox.shrink();
    }

    final maximized = maximizedProfileId != null
        ? participants
            .where((p) => p.profileId == maximizedProfileId)
            .firstOrNull
        : null;

    if (maximized != null) {
      final others = participants
          .where((p) => p.profileId != maximized.profileId)
          .toList();
      final stripCardWidth = (MediaQuery.sizeOf(context).width - 36) / 2;

      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: Column(
          key: ValueKey('max_${maximized.profileId}'),
          children: [
            Expanded(
              child: GestureDetector(
                onDoubleTap: () => onDoubleTapParticipant(maximized.profileId),
                child: _GridParticipantCard(
                  participant: maximized,
                  renderer: renderersByProfile[maximized.profileId],
                  isMaximized: true,
                  isLocal: maximized.profileId == localProfileId,
                  mirror: maximized.profileId == localProfileId && mirrorLocal,
                  onStopSharing: onStopSharing,
                ),
              ),
            ),
            if (others.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 118,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: others.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final peer = others[index];
                    return SizedBox(
                      width: stripCardWidth,
                      child: GestureDetector(
                        onTap: () => onTapStripParticipant(peer.profileId),
                        onDoubleTap: () =>
                            onDoubleTapParticipant(peer.profileId),
                        child: _GridParticipantCard(
                          participant: peer,
                          renderer: renderersByProfile[peer.profileId],
                          isCompact: true,
                          isLocal: peer.profileId == localProfileId,
                          mirror:
                              peer.profileId == localProfileId && mirrorLocal,
                          onStopSharing: onStopSharing,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      );
    }

    final rowCounts = computeGroupRowPartition(participants.length);
    var offset = 0;
    final rows = <Widget>[];
    for (var r = 0; r < rowCounts.length; r++) {
      final count = rowCounts[r];
      final rowItems = participants.skip(offset).take(count).toList();
      offset += count;
      if (r > 0) rows.add(const SizedBox(height: 8));
      rows.add(
        Expanded(
          child: Row(
            children: [
              for (var c = 0; c < rowItems.length; c++) ...[
                if (c > 0) const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onDoubleTap: () =>
                        onDoubleTapParticipant(rowItems[c].profileId),
                    child: _GridParticipantCard(
                      participant: rowItems[c],
                      renderer: renderersByProfile[rowItems[c].profileId],
                      isLocal: rowItems[c].profileId == localProfileId,
                      mirror: rowItems[c].profileId == localProfileId &&
                          mirrorLocal,
                      onStopSharing: onStopSharing,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: Padding(
        key: ValueKey('grid_${participants.length}'),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Column(children: rows),
      ),
    );
  }
}

class _GridParticipantCard extends StatelessWidget {
  const _GridParticipantCard({
    required this.participant,
    required this.renderer,
    this.isMaximized = false,
    this.isCompact = false,
    this.isLocal = false,
    this.mirror = false,
    this.onStopSharing,
  });

  final CallParticipant participant;
  final RTCVideoRenderer? renderer;
  final bool isMaximized;
  final bool isCompact;
  final bool isLocal;
  final bool mirror;
  final VoidCallback? onStopSharing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasTrack = renderer != null &&
        renderer!.srcObject != null &&
        renderer!.srcObject!.getVideoTracks().any((t) => t.enabled);
    final showVideo = !(isLocal && participant.screenSharing) &&
        hasTrack &&
        (participant.cameraOn || participant.screenSharing);
    final avatarUrl = participant.avatarUrl?.trim();
    final hasAvatar = avatarUrl != null && avatarUrl.isNotEmpty;

    final videoView = showVideo
        ? RTCVideoView(
            renderer!,
            mirror: mirror,
            // Preserve aspect ratio when maximized; fill smaller cards completely.
            objectFit: isMaximized
                ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
          )
        : null;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1D),
        borderRadius: BorderRadius.circular(isMaximized ? 16 : 14),
        border: Border.all(
          color: participant.isSpeaking
              ? cs.primary
              : Colors.white.withValues(alpha: 0.12),
          width: participant.isSpeaking ? 2 : 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isLocal && participant.screenSharing)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedScreenShare,
                    color: Colors.white,
                    size: isCompact ? 24 : 38,
                  ),
                  if (!isCompact) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'You are sharing your screen',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (isMaximized && onStopSharing != null) ...[
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: onStopSharing,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFFF3B30),
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.stop_rounded, size: 18),
                        label: const Text('Stop Sharing'),
                      ),
                    ],
                  ],
                ],
              ),
            )
          else if (videoView != null)
            (isMaximized && participant.screenSharing)
                ? InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 4.0,
                    child: videoView,
                  )
                : videoView
          else ...[
            if (hasAvatar)
              Image.network(
                avatarUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: ColoredBox(
                color: Colors.black.withValues(alpha: hasAvatar ? 0.36 : 0.18),
              ),
            ),
            Center(
              child: UserAvatar(
                username: participant.username,
                avatarUrl: participant.avatarUrl,
                radius: isCompact ? 24 : (isMaximized ? 56 : 36),
              ),
            ),
          ],
          Positioned(
            left: 10,
            bottom: 10,
            right: 10,
            child: Row(
              children: [
                if (!participant.micOn)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.54),
                      shape: BoxShape.circle,
                    ),
                    child: const HugeIcon(
                      icon: HugeIcons.strokeRoundedMicOff01,
                      size: 13,
                      color: Colors.white,
                    ),
                  ),
                if (participant.screenSharing)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF34C759).withValues(alpha: 0.85),
                      shape: BoxShape.circle,
                    ),
                    child: const HugeIcon(
                      icon: HugeIcons.strokeRoundedScreenShare,
                      size: 12,
                      color: Colors.white,
                    ),
                  ),
                Flexible(
                  child: Builder(
                    builder: (context) {
                      final isDark =
                          Theme.of(context).brightness == Brightness.dark;
                      final pillBg = isDark
                          ? Colors.black.withValues(alpha: 0.68)
                          : Colors.white.withValues(alpha: 0.82);
                      final textColor =
                          isDark ? Colors.white : const Color(0xFF0F172A);
                      return Container(
                        padding: EdgeInsets.fromLTRB(
                          participant.isSpeaking ? 4 : 10,
                          4,
                          10,
                          4,
                        ),
                        decoration: BoxDecoration(
                          color: pillBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (participant.isSpeaking) ...[
                              _SpeakingBarsPill(
                                bgColor: cs.primary,
                                barColor: cs.onPrimary,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text(
                                participant.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: textColor,
                                  fontSize: isCompact ? 11.5 : 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SpeakingBarsPill extends StatefulWidget {
  const _SpeakingBarsPill({
    required this.bgColor,
    required this.barColor,
  });

  final Color bgColor;
  final Color barColor;

  @override
  State<_SpeakingBarsPill> createState() => _SpeakingBarsPillState();
}

class _SpeakingBarsPillState extends State<_SpeakingBarsPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: widget.bgColor,
        shape: BoxShape.circle,
      ),
      child: Center(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value;
            final h1 = 3.5 + 5.5 * t;
            final h2 = 9.0 - 5.0 * t;
            final h3 = 4.0 + 5.0 * (1.0 - (t - 0.5).abs() * 2);
            return SizedBox(
              height: 9,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _bar(h1),
                  const SizedBox(width: 1.5),
                  _bar(h2),
                  const SizedBox(width: 1.5),
                  _bar(h3),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _bar(double height) {
    return Container(
      width: 1.8,
      height: height.clamp(3.0, 9.0),
      decoration: BoxDecoration(
        color: widget.barColor,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}
