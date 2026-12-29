/// Fallback name shown when a profile has neither a full name nor a username.
const String kFallbackUserName = 'HolagramX User';

/// Returns the best name to show for a user.
String displayNameOf(String? fullName, String? username) {
  final name = fullName?.trim() ?? '';
  if (name.isNotEmpty) return name;

  final handle = username?.trim() ?? '';
  if (handle.isNotEmpty) return handle;

  return kFallbackUserName;
}

/// "Just now", "5m ago", "3h ago", "2d ago" or a short date.
String timeAgo(DateTime date) {
  final difference = DateTime.now().difference(date);

  if (difference.inMinutes < 1) return 'Just now';
  if (difference.inHours < 1) return '${difference.inMinutes}m ago';
  if (difference.inDays < 1) return '${difference.inHours}h ago';
  if (difference.inDays < 7) return '${difference.inDays}d ago';

  return '${date.day}/${date.month}/${date.year}';
}
