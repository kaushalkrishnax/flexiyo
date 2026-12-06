/// Relative label for a read receipt, e.g. "Seen just now" / "Seen 12m ago".
///
/// Falls back to plain "Seen" when the timestamp is unknown or older than
/// 10 weeks, where a relative age stops being useful.
String seenStatusLabel(DateTime? seenAt) {
  if (seenAt == null) return 'Seen';
  final elapsed = DateTime.now().difference(seenAt);
  if (elapsed.isNegative || elapsed.inMinutes < 1) return 'Seen just now';
  if (elapsed.inHours < 1) return 'Seen ${elapsed.inMinutes}m ago';
  if (elapsed.inDays < 1) return 'Seen ${elapsed.inHours}h ago';
  if (elapsed.inDays < 7) return 'Seen ${elapsed.inDays}d ago';
  if (elapsed.inDays <= 70) return 'Seen ${elapsed.inDays ~/ 7}w ago';
  return 'Seen';
}

/// Relative label for a sent message, e.g. "Sent 12m ago", or "Sent" > 10 weeks.
String sentStatusLabel(DateTime? sentAt) {
  if (sentAt == null) return 'Sent';
  final elapsed = DateTime.now().difference(sentAt);
  if (elapsed.isNegative || elapsed.inMinutes < 1) return 'Sent just now';
  if (elapsed.inHours < 1) return 'Sent ${elapsed.inMinutes}m ago';
  if (elapsed.inDays < 1) return 'Sent ${elapsed.inHours}h ago';
  if (elapsed.inDays < 7) return 'Sent ${elapsed.inDays}d ago';
  if (elapsed.inDays <= 70) return 'Sent ${elapsed.inDays ~/ 7}w ago';
  return 'Sent';
}
