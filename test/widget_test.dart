import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:holagramx/features/calls/data/services/call_coordinator.dart';
import 'package:holagramx/features/chats/data/repositories/chat_repository.dart';
import 'package:holagramx/features/chats/presentation/controllers/chat_controller.dart';
import 'package:holagramx/features/chats/domain/entities/chat_contact.dart';
import 'package:holagramx/features/chats/domain/entities/chat_message.dart';
import 'package:holagramx/features/chats/domain/entities/group_chat.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Chat synchronization', () {
    late _ChatRepository repository;
    late ChatController controller;

    setUp(() {
      repository = _ChatRepository();
      controller = ChatController(repository);
    });

    tearDown(() async {
      controller.dispose();
      await repository.client.dispose();
    });

    test('reopening fills a gap larger than one page', () async {
      repository.messages = _messages(60);
      await controller.openConversation('conversation');
      expect(controller.messagesFor('conversation').length, 40);

      repository.messages = _messages(155);
      await controller.openConversation('conversation');

      final messages = controller.messagesFor('conversation');
      expect(
        messages.map((message) => message.id),
        _messages(155).skip(20).map((message) => message.id),
      );
      expect(messages.map((message) => message.id).toSet().length, 135);
      expect(controller.hasMoreOlderMessages('conversation'), isTrue);
    });

    test('compound cursor fills gaps with identical timestamps', () async {
      repository.messages = _messages(40, sameTimestamp: true);
      await controller.openConversation('conversation');
      repository.messages = _messages(125, sameTimestamp: true);

      await controller.synchronizeMessages();

      expect(
        controller.messagesFor('conversation').map((message) => message.id),
        repository.messages.map((message) => message.id),
      );
    });

    test('snapshot reconciles deletions and read receipts', () async {
      repository.messages = _messages(12);
      await controller.openConversation('conversation');
      final readAt = DateTime.utc(2026, 12, 31, 12);
      repository.messages = repository.messages
          .where((message) => message.id != 'message-0003')
          .map(
            (message) => message.id == 'message-0005'
                ? message.copyWith(readAt: readAt)
                : message,
          )
          .toList();

      await controller.synchronizeMessages();

      final messages = controller.messagesFor('conversation');
      expect(messages.length, 11);
      expect(messages.any((message) => message.id == 'message-0003'), isFalse);
      expect(
        messages.firstWhere((message) => message.id == 'message-0005').readAt,
        readAt,
      );
    });

    test('an empty server snapshot removes cached messages', () async {
      repository.messages = _messages(12);
      await controller.openConversation('conversation');
      repository.messages = [];
      await controller.synchronizeMessages();

      expect(controller.messagesFor('conversation'), isEmpty);
      expect(controller.hasMoreOlderMessages('conversation'), isFalse);
    });

    test('inbox errors do not block conversation synchronization', () async {
      repository.messages = _messages(10);
      await controller.openConversation('conversation');
      repository.messages = _messages(20);
      repository.failInbox = true;

      await controller.synchronizeMessages();

      expect(controller.messagesFor('conversation').length, 20);
    });

    test('returning to the foreground synchronizes missed messages', () async {
      repository.messages = _messages(10);
      await controller.openConversation('conversation');
      controller.didChangeAppLifecycleState(AppLifecycleState.paused);
      repository.messages = _messages(20);
      controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await controller.synchronizeMessages();

      expect(controller.messagesFor('conversation').length, 20);
    });

    test('concurrent opens share the same request', () async {
      repository.messages = _messages(10);
      final gate = Completer<void>();
      repository.nextPageGate = gate;
      final first = controller.openConversation('conversation');
      final second = controller.openConversation('conversation');
      expect(identical(first, second), isTrue);
      expect(repository.pageRequests, 1);
      gate.complete();
      await Future.wait([first, second]);
      expect(controller.messagesFor('conversation').length, 10);
    });

    test('messages arriving during a refresh are preserved', () async {
      repository.messages = _messages(10);
      await controller.openConversation('conversation');
      final gate = Completer<void>();
      repository.nextPageGate = gate;
      final refresh = controller.openConversation('conversation');
      await controller.sendMessage('conversation', 'arrived during refresh');
      gate.complete();
      await refresh;

      expect(
        controller.messagesFor('conversation').last.text,
        'arrived during refresh',
      );
      expect(controller.messagesFor('conversation').length, 11);
    });

    test('a deletion during a refresh is not undone by the snapshot', () async {
      repository.messages = _messages(10);
      await controller.openConversation('conversation');
      final gate = Completer<void>();
      repository.nextPageGate = gate;
      final refresh = controller.openConversation('conversation');
      await controller.deleteMessageForEveryone(
        'conversation',
        controller.messagesFor('conversation')[3],
      );
      gate.complete();
      await refresh;

      expect(controller.messagesFor('conversation').length, 9);
      expect(
        controller
            .messagesFor('conversation')
            .any((message) => message.id == 'message-0004'),
        isFalse,
      );
    });

    test('older pages remain sorted when a refresh overlaps', () async {
      repository.messages = _messages(100);
      await controller.openConversation('conversation');
      final gate = Completer<void>();
      repository.nextPageGate = gate;
      final older = controller.loadOlderMessages('conversation');
      await controller.openConversation('conversation');
      gate.complete();
      await older;

      expect(
        controller.messagesFor('conversation').map((message) => message.id),
        repository.messages.skip(20).map((message) => message.id),
      );
    });

    test('a failed refresh can be retried', () async {
      repository.messages = _messages(10);
      repository.failNextPage = true;
      await expectLater(
        controller.openConversation('conversation'),
        throwsA(isA<StateError>()),
      );
      await controller.openConversation('conversation');
      expect(controller.messagesFor('conversation').length, 10);
      expect(controller.isLoadingConversation('conversation'), isFalse);
    });
  });

  test(
    'periodic synchronization fills gaps without rereading history',
    () async {
      Timer? syncTimer;
      void Function(Timer)? synchronize;
      await runZoned(
        () async {
          final repository = _ChatRepository();
          final controller = ChatController(repository);
          try {
            repository.messages = _messages(240);
            await controller.openConversation('conversation');
            while (controller.hasMoreOlderMessages('conversation')) {
              await controller.loadOlderMessages('conversation');
            }
            await controller.initialize();
            controller.enterConversation('conversation');
            var requests = repository.pageRequests;
            synchronize!(syncTimer!);
            await controller.openConversation('conversation');
            expect(repository.pageRequests - requests, 1);
            expect(controller.messagesFor('conversation').length, 240);

            repository.messages = _messages(355);
            await controller.sendMessage('conversation', 'latest live message');
            requests = repository.pageRequests;
            synchronize!(syncTimer!);
            await controller.openConversation('conversation');
            expect(repository.pageRequests - requests, 3);
            expect(controller.messagesFor('conversation').length, 356);
            expect(
              controller.messagesFor('conversation').last.text,
              'latest live message',
            );
            expect(controller.hasMoreOlderMessages('conversation'), isFalse);
          } finally {
            controller.dispose();
            await repository.client.dispose();
          }
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createPeriodicTimer(zone, duration, callback);
            if (duration == const Duration(seconds: 15)) {
              syncTimer = timer;
              synchronize = callback;
            }
            return timer;
          },
        ),
      );
    },
  );

  group('Incoming call ringing', () {
    const channel = MethodChannel('flutter_callkit_incoming');
    final nativeCalls = <Map<String, dynamic>>[];
    final shownCalls = <Map<String, dynamic>>[];
    var failToShow = false;

    Map<String, dynamic> invitation({int expiresInSeconds = 40}) => {
      'type': 'incoming_call',
      'call_id': 'incoming-call',
      'caller_id': 'caller',
      'caller_name': 'Caller',
      'conversation_id': 'conversation',
      'call_type': 'audio',
      'expires_at': DateTime.now()
          .toUtc()
          .add(Duration(seconds: expiresInSeconds))
          .toIso8601String(),
    };

    setUpAll(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/shared_preferences'),
            (call) async => call.method == 'getAll' ? <String, Object>{} : true,
          );
      await Supabase.initialize(
        url: 'http://localhost:54321',
        publishableKey: 'test-key',
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          persistSession: false,
          detectSessionInUri: false,
        ),
      );
      final expiresAt = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      final header = base64Url.encode(utf8.encode('{"alg":"HS256"}'));
      final payload = base64Url.encode(
        utf8.encode(jsonEncode({'sub': 'recipient', 'exp': expiresAt})),
      );
      await Supabase.instance.client.auth.setInitialSession(
        jsonEncode({
          'access_token': '$header.$payload.test-signature',
          'refresh_token': 'test-refresh-token',
          'token_type': 'bearer',
          'expires_in': 3600,
          'expires_at': expiresAt,
          'user': {
            'id': 'recipient',
            'aud': 'authenticated',
            'app_metadata': {},
            'user_metadata': {},
            'created_at': '2026-12-31T00:00:00Z',
          },
        }),
      );
    });

    tearDownAll(() async {
      await Supabase.instance.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/shared_preferences'),
            null,
          );
    });

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      nativeCalls.clear();
      shownCalls.clear();
      failToShow = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'activeCalls') return nativeCalls;
            if (call.method == 'showCallkitIncoming') {
              if (failToShow) throw PlatformException(code: 'native_failure');
              final params = Map<String, dynamic>.from(call.arguments as Map);
              shownCalls.add(params);
              nativeCalls.add(params);
            }
            return null;
          });
    });

    tearDown(() async {
      await CallCoordinator.instance.dispose();
      CallCoordinator.pendingIncoming.value = null;
      CallCoordinator.activeCall.value = null;
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('foreground calls use the native system ringtone', () async {
      await CallCoordinator.instance.handleForegroundRemoteMessage(
        invitation(),
      );

      expect(shownCalls, hasLength(1));
      expect(
        (shownCalls.single['android'] as Map)['ringtonePath'],
        'system_ringtone_default',
      );
      expect(CallCoordinator.pendingIncoming.value, isNull);
    });

    test(
      'duplicate push and realtime arrivals do not restart ringing',
      () async {
        final data = invitation();
        await Future.wait([
          CallCoordinator.instance.handleForegroundRemoteMessage(data),
          CallCoordinator.instance.handleForegroundRemoteMessage(data),
        ]);
        await CallCoordinator.instance.handleForegroundRemoteMessage(data);

        expect(shownCalls, hasLength(1));
      },
    );

    test('concurrent native failures keep the fallback invitation', () async {
      failToShow = true;
      final data = invitation();
      await Future.wait([
        CallCoordinator.instance.handleForegroundRemoteMessage(data),
        CallCoordinator.instance.handleForegroundRemoteMessage(data),
      ]);
      expect(CallCoordinator.pendingIncoming.value?.id, 'incoming-call');
    });

    test('group invitations also use the native ringtone', () async {
      await CallCoordinator.instance.handleForegroundRemoteMessage({
        ...invitation(),
        'group_id': 'group',
        'group_name': 'Group',
      });

      expect(shownCalls, hasLength(1));
      expect(shownCalls.single['nameCaller'], 'Caller · Group');
    });

    test(
      'ringing duration is limited to the remaining invitation time',
      () async {
        await CallCoordinator.showIncomingFromBackground(
          invitation(expiresInSeconds: 8),
        );
        expect(shownCalls.single['duration'], inInclusiveRange(1, 8000));
      },
    );

    test('expired invitations never ring', () async {
      await CallCoordinator.showIncomingFromBackground(
        invitation(expiresInSeconds: -1),
      );
      expect(shownCalls, isEmpty);
    });

    test('native failure leaves a usable in-app invitation', () async {
      failToShow = true;
      await CallCoordinator.instance.handleForegroundRemoteMessage(
        invitation(),
      );
      expect(CallCoordinator.pendingIncoming.value?.id, 'incoming-call');
      await CallCoordinator.instance.dispose();
      CallCoordinator.pendingIncoming.value = null;
    });
  });

  group('ChatContact tests', () {
    test('Creates a contact with correct information', () {
      final contact = ChatContact(
        id: 'user-123',
        conversationId: 'conversation-123',
        name: 'Ahmed',
        username: 'ahmed',
        lastMessage: 'Hello',
        lastMessageAt: DateTime(2026, 12, 21),
      );

      expect(contact.id, 'user-123');
      expect(contact.conversationId, 'conversation-123');
      expect(contact.name, 'Ahmed');
      expect(contact.username, 'ahmed');
      expect(contact.lastMessage, 'Hello');
    });

    test('copyWith updates contact information', () {
      final contact = ChatContact(
        id: 'user-123',
        name: 'Ahmed',
        lastMessage: 'Hello',
        lastMessageAt: DateTime(2026, 12, 21),
      );

      final updated = contact.copyWith(lastMessage: 'New message');

      expect(updated.id, 'user-123');
      expect(updated.lastMessage, 'New message');
    });
  });

  group('ChatMessage tests', () {
    test('Creates a text message correctly', () {
      final message = ChatMessage(
        id: 'message-123',
        text: 'Hello HolagramX',
        isMe: true,
        createdAt: DateTime(2026, 12, 21),
        senderId: 'user-123',
        conversationId: 'conversation-123',
      );

      expect(message.id, 'message-123');
      expect(message.text, 'Hello HolagramX');
      expect(message.isMe, true);
      expect(message.senderId, 'user-123');
      expect(message.conversationId, 'conversation-123');
      expect(message.messageType, 'text');
    });
  });

  group('Group chat entities', () {
    test('parses a mutual-follow candidate', () {
      final candidate = GroupCandidate.fromMap({
        'id': 'user-456',
        'full_name': 'Sara Ali',
        'username': 'sara',
        'avatar_url': null,
      });

      expect(candidate.id, 'user-456');
      expect(candidate.name, 'Sara Ali');
      expect(candidate.username, 'sara');
    });

    test('parses a group message and identifies its sender', () {
      final message = GroupChatMessage.fromMap(
        {
          'id': 'message-456',
          'group_id': 'group-123',
          'sender_id': 'user-456',
          'content': 'Hello everyone',
          'message_type': 'text',
          'media_path': null,
          'created_at': '2026-12-23T10:00:00.000Z',
        },
        currentUserId: 'user-456',
        senderName: 'Sara',
      );

      expect(message.groupId, 'group-123');
      expect(message.senderName, 'Sara');
      expect(message.isMe, isTrue);
      expect(message.content, 'Hello everyone');
    });
  });
}

List<ChatMessage> _messages(int count, {bool sameTimestamp = false}) {
  return List.generate(
    count,
    (index) => ChatMessage(
      id: 'message-${(index + 1).toString().padLeft(4, '0')}',
      text: 'Message ${index + 1}',
      isMe: false,
      createdAt: DateTime.utc(
        2026,
        12,
        31,
      ).add(Duration(seconds: sameTimestamp ? 0 : index)),
      senderId: 'peer',
      conversationId: 'conversation',
    ),
  );
}

class _ChatRepository extends ChatRepository {
  _ChatRepository()
    : super(client: SupabaseClient('http://localhost:54321', 'test-key'));

  List<ChatMessage> messages = [];
  Completer<void>? nextPageGate;
  int pageRequests = 0;
  bool failInbox = false;
  bool failNextPage = false;

  @override
  String get currentUserId => 'recipient';

  @override
  Future<void> initialize() async {}

  @override
  Future<List<ChatContact>> getContacts() async {
    if (failInbox) throw StateError('Inbox unavailable');
    return [];
  }

  @override
  Future<List<ChatMessage>> getMessages(
    String conversationId, {
    ChatMessage? beforeMessage,
    int limit = 40,
  }) async {
    pageRequests++;
    if (failNextPage) {
      failNextPage = false;
      throw StateError('Connection interrupted');
    }
    final eligible =
        messages.where((message) {
          if (beforeMessage == null) return true;
          final byTime = message.createdAt.compareTo(beforeMessage.createdAt);
          return byTime < 0 ||
              (byTime == 0 && message.id.compareTo(beforeMessage.id) < 0);
        }).toList()..sort((a, b) {
          final byTime = b.createdAt.compareTo(a.createdAt);
          return byTime != 0 ? byTime : b.id.compareTo(a.id);
        });
    final page = eligible.take(limit).toList().reversed.toList();
    final gate = nextPageGate;
    nextPageGate = null;
    if (gate != null) await gate.future;
    return page;
  }

  @override
  Future<void> deleteMessageForEveryone(ChatMessage message) async {
    messages.removeWhere((item) => item.id == message.id);
  }

  @override
  Future<void> markConversationRead(String conversationId) async {}

  @override
  Future<ChatMessage> sendMessage(String conversationId, String text) async {
    final message = ChatMessage(
      id: 'sent-message',
      text: text,
      isMe: true,
      createdAt: messages.last.createdAt.add(const Duration(seconds: 1)),
      conversationId: conversationId,
    );
    messages.add(message);
    return message;
  }
}
