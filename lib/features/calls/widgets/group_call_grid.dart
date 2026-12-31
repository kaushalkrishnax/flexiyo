import 'package:flexiyo/features/calls/models/call_models.dart';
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
  });

  final List<CallParticipant> participants;
  final String? maximizedProfileId;
  final ValueChanged<String> onDoubleTapParticipant;
  final ValueChanged<String> onTapStripParticipant;
  final Map<String, RTCVideoRenderer> renderersByProfile;

  @override
  Widget build(BuildContext context) {
    if (participants.isEmpty) {
      return const SizedBox.shrink();
    }

    final maximized = maximizedProfileId != null
        ? participants.where((p) => p.profileId == maximizedProfileId).firstOrNull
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
                        onDoubleTap: () => onDoubleTapParticipant(peer.profileId),
                        child: _GridParticipantCard(
                          participant: peer,
                          renderer: renderersByProfile[peer.profileId],
                          isCompact: true,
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
  });

  final CallParticipant participant;
  final RTCVideoRenderer? renderer;
  final bool isMaximized;
  final bool isCompact;

  @override
  Widget build(BuildContext context) {
    final showVideo = renderer != null &&
        (participant.cameraOn || participant.screenSharing);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1D),
        borderRadius: BorderRadius.circular(isMaximized ? 16 : 14),
        border: Border.all(
          color: participant.isSpeaking
              ? const Color(0xFF34C759)
              : Colors.white.withValues(alpha: 0.12),
          width: participant.isSpeaking ? 2 : 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showVideo)
            RTCVideoView(
              renderer!,
              mirror: false,
              objectFit: participant.screenSharing
                  ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                  : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            )
          else
            Center(
              child: UserAvatar(
                username: participant.username,
                avatarUrl: participant.avatarUrl,
                radius: isCompact ? 24 : 36,
              ),
            ),
          Positioned(
            left: 8,
            bottom: 8,
            right: 8,
            child: Row(
              children: [
                if (!participant.micOn)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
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
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.56),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      participant.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: isCompact ? 11 : 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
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
