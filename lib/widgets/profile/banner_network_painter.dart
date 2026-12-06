import 'dart:math' as math;

import 'package:flexiyo/services/media/network_media_cache.dart';
import 'package:flexiyo/widgets/conversation/avatar.dart';
import 'package:flexiyo/widgets/media/cached_network_image.dart';
import 'package:flutter/material.dart';

class BannerNetworkFallback extends StatelessWidget {
  const BannerNetworkFallback({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _NetworkPatternPainter(),
      child: const SizedBox.expand(),
    );
  }
}

class _NetworkPatternPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF0A435C),
          Color(0xFF082E42),
          Color(0xFF0A3950),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    final nodes = <Offset>[
      Offset(size.width * 0.04, size.height * 0.18),
      Offset(size.width * 0.14, size.height * 0.56),
      Offset(size.width * 0.23, size.height * 0.22),
      Offset(size.width * 0.34, size.height * 0.44),
      Offset(size.width * 0.48, size.height * 0.26),
      Offset(size.width * 0.54, size.height * 0.62),
      Offset(size.width * 0.68, size.height * 0.34),
      Offset(size.width * 0.78, size.height * 0.14),
      Offset(size.width * 0.86, size.height * 0.52),
      Offset(size.width * 0.96, size.height * 0.28),
      Offset(size.width * 0.92, size.height * 0.84),
      Offset(size.width * 0.62, size.height * 0.88),
      Offset(size.width * 0.28, size.height * 0.82),
    ];

    final linePaint = Paint()
      ..color = const Color(0xFF38BDF8).withValues(alpha: 0.22)
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;

    for (var i = 0; i < nodes.length; i++) {
      for (var j = i + 1; j < nodes.length; j++) {
        final dist = (nodes[i] - nodes[j]).distance;
        if (dist < math.max(size.width, size.height) * 0.30) {
          canvas.drawLine(nodes[i], nodes[j], linePaint);
        }
      }
    }

    final dotPaint = Paint()
      ..color = const Color(0xFF7DD3FC).withValues(alpha: 0.45);
    for (var i = 0; i < nodes.length; i++) {
      final r = i == 4 ? 4.2 : (i.isEven ? 2.6 : 1.8);
      canvas.drawCircle(nodes[i], r, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class ProfileAvatarImage extends StatelessWidget {
  const ProfileAvatarImage({
    super.key,
    required this.username,
    this.avatarUrl,
    this.radius = 24,
  });

  final String username;
  final String? avatarUrl;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final url = avatarUrl;
    if (url == null || url.isEmpty) {
      return UserAvatar(username: username, radius: radius);
    }
    return ClipOval(
      child: SizedBox(
        width: radius * 2,
        height: radius * 2,
        child: CachedNetworkImageView(
          url: url,
          width: radius * 2,
          height: radius * 2,
          fit: BoxFit.cover,
          ttl: NetworkMediaCache.profileTtl,
          refreshOnManualReload: true,
          placeholder: UserAvatar(username: username, radius: radius),
          errorWidget: UserAvatar(username: username, radius: radius),
        ),
      ),
    );
  }
}
