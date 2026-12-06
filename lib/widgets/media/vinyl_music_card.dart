import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:flexiyo/widgets/conversation/skeleton.dart';
import 'package:flexiyo/widgets/external_link_dialog.dart';
import 'package:flutter/material.dart';

class VinylMusicCard extends StatefulWidget {
  const VinylMusicCard({
    super.key,
    required this.track,
    this.onTapOverride,
  });

  final MusicTrackRef track;
  final VoidCallback? onTapOverride;

  @override
  State<VinylMusicCard> createState() => _VinylMusicCardState();
}

class _VinylMusicCardState extends State<VinylMusicCard>
    with SingleTickerProviderStateMixin {
  final _playback = MusicPlaybackController.instance;
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );

  @override
  void initState() {
    super.initState();
    _playback.state.addListener(_syncSpin);
    _syncSpin();
  }

  void _syncSpin() {
    final pb = _playback.state.value;
    final active = pb.trackId == widget.track.trackId && pb.isActive;
    if (active && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!active && _spin.isAnimating) {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _playback.state.removeListener(_syncSpin);
    _spin.dispose();
    super.dispose();
  }

  Future<void> _openStoreUrl() async {
    final raw = widget.track.storeUrl;
    if (raw.isEmpty) return;
    await confirmAndOpenExternalLink(context, raw);
  }

  @override
  Widget build(BuildContext context) {
    const coverSize = 190.0;
    const discSize = 172.0;

    return ValueListenableBuilder<MusicPlaybackState>(
      valueListenable: _playback.state,
      builder: (context, pb, _) {
        final isThis = pb.trackId == widget.track.trackId;
        final isActive = isThis && pb.isActive;

        return GestureDetector(
          onTap: widget.onTapOverride ??
              () => _playback.togglePlay(widget.track),
          child: SizedBox(
            width: coverSize + 56,
            height: coverSize,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                // Vinyl record peeking out to the right
                Positioned(
                  left: coverSize - (discSize * 0.62),
                  child: RotationTransition(
                    turns: _spin,
                    child: SizedBox(
                      width: discSize,
                      height: discSize,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CustomPaint(
                            size: const Size(discSize, discSize),
                            painter: const _VinylDiscPainter(),
                          ),
                          ClipOval(
                            child: Image.network(
                              widget.track.coverUrl,
                              width: 72,
                              height: 72,
                              fit: BoxFit.cover,
                              loadingBuilder: (ctx, child, progress) =>
                                  progress == null
                                      ? child
                                      : SkeletonBox(
                                          width: 72,
                                          height: 72,
                                          borderRadius:
                                              BorderRadius.circular(36),
                                        ),
                              errorBuilder: (_, __, ___) => Container(
                                width: 72,
                                height: 72,
                                color: Colors.grey.shade800,
                              ),
                            ),
                          ),
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: const Color(0xFF101012),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white24,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Square 190x190 album cover card
                Container(
                  width: coverSize,
                  height: coverSize,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        widget.track.coverUrl,
                        fit: BoxFit.cover,
                        loadingBuilder: (ctx, child, progress) =>
                            progress == null
                                ? child
                                : SkeletonBox(
                                    width: coverSize,
                                    height: coverSize,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                        errorBuilder: (_, __, ___) => Container(
                          color: Colors.grey.shade900,
                          child: const Icon(
                            Icons.music_note_rounded,
                            color: Colors.white54,
                            size: 48,
                          ),
                        ),
                      ),

                      // Subtle bottom dark gradient overlay
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 86,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.86),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Top-left white Play/Pause icon (2 states only)
                      Positioned(
                        top: 10,
                        left: 10,
                        child: Icon(
                          isActive
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 30,
                          shadows: const [
                            Shadow(
                              color: Colors.black54,
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),

                      // Top-right subtle Apple Music link badge
                      if (widget.track.storeUrl.isNotEmpty)
                        Positioned(
                          top: 10,
                          right: 10,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _openStoreUrl,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.apple_rounded,
                                    color: Colors.white,
                                    size: 12,
                                  ),
                                  SizedBox(width: 2.5),
                                  Text(
                                    'Music',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                      // Bottom title + artist
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: 10,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              widget.track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.82),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _VinylDiscPainter extends CustomPainter {
  const _VinylDiscPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            Color(0xFF1F1F23),
            Color(0xFF0A0A0C),
            Color(0xFF17171B),
            Color(0xFF070709),
          ],
          stops: [0.35, 0.58, 0.78, 1.0],
        ).createShader(Offset.zero & size),
    );

    final groovePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = Colors.white.withValues(alpha: 0.08);

    for (double r = radius * 0.48; r < radius * 0.96; r += 5.5) {
      canvas.drawCircle(center, r, groovePaint);
    }

    // Diagonal specular sheen band across the dark vinyl surface
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: radius)));
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.transparent,
            Colors.white.withValues(alpha: 0.04),
            Colors.white.withValues(alpha: 0.14),
            Colors.white.withValues(alpha: 0.04),
            Colors.transparent,
          ],
          stops: const [0.22, 0.40, 0.50, 0.60, 0.78],
        ).createShader(Offset.zero & size),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VinylDiscPainter oldDelegate) => false;
}
