
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Requests a server-side push notification after a message is committed.
class ChatNotificationService {
  ChatNotificationService._();

  static Future<void> notifyDirectMessage({
    required String messageId,
  }) async {
    await _invoke({
      'kind': 'direct',
      'message_id': messageId,
    });
  }

  static Future<void> notifyGroupMessage({
    required String messageId,
  }) async {
    await _invoke({
      'kind': 'group',
      'message_id': messageId,
    });
  }

  static Future<void> _invoke(Map<String, String> body) async {
    try {
      debugPrint('HolagramX PUSH REQUEST: $body');

      final response = await Supabase.instance.client.functions.invoke(
        'send-message-notification',
        body: body,
      );

      debugPrint('HolagramX PUSH RESPONSE: ${response.status}');
      debugPrint('HolagramX PUSH DATA: ${response.data}');
    } on FunctionException catch (error, stackTrace) {
      debugPrint('HolagramX PUSH FUNCTION ERROR: ${error.status}');
      debugPrint('HolagramX PUSH ERROR DETAILS: ${error.details}');
      debugPrintStack(stackTrace: stackTrace);
    } catch (error, stackTrace) {
      debugPrint('HolagramX PUSH ERROR: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }
}
