// Relative label for a read receipt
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

/// "Seen by username, username, ..." subtitle for the inbox / expanded view.
String seenByLabel(List<String> usernames) {
  if (usernames.isEmpty) return 'Seen by';
  return 'Seen by ${usernames.join(', ')}';
}

// Relative label for a sent message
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
