class CallInvitation {
  final String id;
  final String callerId;
  final String callerName;
  final String? callerAvatarUrl;
  final String conversationId;
  final String? groupId;
  final String? groupName;
  final String callType;
  final DateTime? expiresAt;

  const CallInvitation({
    required this.id,
    required this.callerId,
    required this.callerName,
    required this.conversationId,
    required this.callType,
    this.callerAvatarUrl,
    this.groupId,
    this.groupName,
    this.expiresAt,
  });

  bool get isVideo => callType == 'video';
  bool get isGroup => groupId != null && groupId!.isNotEmpty;

  factory CallInvitation.fromMap(Map<String, dynamic> map) {
    return CallInvitation(
      id: _stringValue(map['call_id'] ?? map['group_call_id'] ?? map['id']),
      callerId: _stringValue(map['caller_id']),
      callerName: _stringValue(map['caller_name'], fallback: 'HolagramX user'),
      callerAvatarUrl: _nullableString(map['caller_avatar'] ?? map['caller_avatar_url']),
      conversationId: _stringValue(map['conversation_id']),
      groupId: _nullableString(map['group_id']),
      groupName: _nullableString(map['group_name']),
      callType: _stringValue(map['call_type'], fallback: 'audio'),
      expiresAt: DateTime.tryParse(_stringValue(map['expires_at'])),
    );
  }

  Map<String, dynamic> toMap() => {
        'call_id': id,
        'caller_id': callerId,
        'caller_name': callerName,
        'caller_avatar': callerAvatarUrl ?? '',
        'conversation_id': conversationId,
        if (isGroup) 'group_id': groupId,
        if (groupName != null) 'group_name': groupName,
        'is_group_call': isGroup ? 'true' : 'false',
        'call_type': callType,
        if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
      };
}

class CallCredentials {
  final String serverUrl;
  final String token;

  const CallCredentials({required this.serverUrl, required this.token});

  factory CallCredentials.fromMap(Map<String, dynamic> map) {
    final url = _stringValue(map['livekit_url']);
    final token = _stringValue(map['token']);
    if (url.isEmpty || token.isEmpty) {
      throw const FormatException('The call server did not return a valid connection token.');
    }
    return CallCredentials(serverUrl: url, token: token);
  }
}

String _stringValue(dynamic value, {String fallback = ''}) {
  if (value == null) return fallback;
  final result = value.toString().trim();
  return result.isEmpty ? fallback : result;
}

String? _nullableString(dynamic value) {
  final result = value?.toString().trim();
  return result == null || result.isEmpty ? null : result;
}
