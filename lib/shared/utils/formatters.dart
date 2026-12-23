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
