import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/call_models.dart';

class CallRepository {
  CallRepository({SupabaseClient? client}) : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  Future<Map<String, dynamic>> startCall({
    required String conversationId,
    required String callType,
  }) async {
    final result = await _invoke({
      'action': 'start',
      'conversation_id': conversationId,
      'call_type': callType,
    });
    final call = _asMap(result['call']);
    if (call == null || call['id'] == null) {
      throw const FormatException('The call could not be created.');
    }
    return call;
  }

  Future<({Map<String, dynamic> call, CallCredentials credentials})> startGroupCall({
    required String groupId,
    required String callType,
  }) async {
    final result = await _invoke({
      'action': 'start_group',
      'group_id': groupId,
      'call_type': callType,
    });
    final call = _asMap(result['call']);
    if (call == null || call['id'] == null) {
      throw const FormatException('The group call could not be created.');
    }
    return (call: call, credentials: CallCredentials.fromMap(result));
  }

  Future<({Map<String, dynamic> call, CallCredentials credentials})> acceptCall(
    String callId,
  ) async {
    final result = await _invoke({'action': 'accept', 'call_id': callId});
    final call = _asMap(result['call']);
    if (call == null) throw const FormatException('The call details are missing.');
    return (call: call, credentials: CallCredentials.fromMap(result));
  }

  Future<({Map<String, dynamic> call, CallCredentials credentials})> acceptGroupCall(
    String callId,
  ) async {
    final result = await _invoke({'action': 'accept_group', 'call_id': callId});
    final call = _asMap(result['call']);
    if (call == null) throw const FormatException('The group call details are missing.');
    return (call: call, credentials: CallCredentials.fromMap(result));
  }

  Future<CallCredentials> joinCall(String callId) async {
    final result = await _invoke({'action': 'join', 'call_id': callId});
    return CallCredentials.fromMap(result);
  }

  Future<CallCredentials> joinGroupCall(String callId) async {
    final result = await _invoke({'action': 'join_group', 'call_id': callId});
    return CallCredentials.fromMap(result);
  }

  Future<void> declineCall(String callId) async {
    await _invoke({'action': 'decline', 'call_id': callId});
  }

  Future<void> declineGroupCall(String callId) async {
    await _invoke({'action': 'decline_group', 'call_id': callId});
  }

  Future<void> leaveGroupCall(String callId) async {
    await _invoke({'action': 'leave_group', 'call_id': callId});
  }

  Future<void> endGroupCall(String callId) async {
    await _invoke({'action': 'end_group', 'call_id': callId});
  }

  Future<void> endCall(String callId) async {
    await _invoke({'action': 'end', 'call_id': callId});
  }

  Future<void> cancelCall(String callId) async {
    await _invoke({'action': 'cancel', 'call_id': callId});
  }

  Future<void> timeoutCall(String callId) async {
    await _invoke({'action': 'timeout', 'call_id': callId});
  }

  Future<bool> isGroupCall(String callId) async {
    final row = await _client
        .from('group_calls')
        .select('id')
        .eq('id', callId)
        .maybeSingle();
    return row != null;
  }

  Future<Map<String, dynamic>> getCall(String callId) async {
    final row = await _client
        .from('calls')
        .select()
        .eq('id', callId)
        .maybeSingle();
    if (row == null) throw const FormatException('This call is no longer available.');
    return Map<String, dynamic>.from(row);
  }

  Future<Map<String, dynamic>> getGroupCall(String callId) async {
    final row = await _client
        .from('group_calls')
        .select('*, chat_groups(name)')
        .eq('id', callId)
        .maybeSingle();
    if (row == null) throw const FormatException('This group call is no longer available.');
    return Map<String, dynamic>.from(row);
  }

  RealtimeChannel watchCall(
    String callId,
    void Function(Map<String, dynamic> call) onUpdate,
  ) {
    return _client
        .channel('holagramx-call-$callId')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'calls',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: callId,
          ),
          callback: (payload) {
            onUpdate(Map<String, dynamic>.from(payload.newRecord));
          },
        )
        .subscribe();
  }

  RealtimeChannel watchGroupCall(
    String callId,
    void Function(Map<String, dynamic> call) onUpdate,
  ) {
    return _client
        .channel('holagramx-group-call-$callId')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'group_calls',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: callId,
          ),
          callback: (payload) {
            onUpdate(Map<String, dynamic>.from(payload.newRecord));
          },
        )
        .subscribe();
  }

  Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
    final response = await _client.functions.invoke('call-control', body: body);
    final result = _asMap(response.data);
    if (response.status < 200 || response.status >= 300) {
      throw StateError(_errorText(result) ?? 'Call service failed (${response.status}).');
    }
    if (result == null) throw const FormatException('Unexpected response from the call service.');
    if (result['error'] != null) {
      throw StateError(_errorText(result) ?? 'Call service failed.');
    }
    return result;
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static String? _errorText(Map<String, dynamic>? value) {
    final error = value?['error'] ?? value?['message'];
    return error?.toString();
  }
}
