
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

@DataClassName('ChatRow')
class Chats extends Table {
  TextColumn get id => text()();

  TextColumn get name => text()();

  TextColumn get lastMessage => text().withDefault(const Constant(''))();

  DateTimeColumn get lastMessageAt => dateTime()();

  IntColumn get unreadCount => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('MessageRow')
class Messages extends Table {
  TextColumn get id => text()();

  TextColumn get chatId =>
      text().references(Chats, #id, onDelete: KeyAction.cascade)();

  TextColumn get content => text()();

  BoolColumn get isMe => boolean()();

  DateTimeColumn get createdAt => dateTime()();

  // نوع الرسالة: نص أو صورة
  TextColumn get messageType => text().withDefault(const Constant('text'))();

  // مسار الصورة، ويكون فارغاً للرسائل النصية
  TextColumn get mediaPath => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('UserProfileRow')
class UserProfiles extends Table {
  TextColumn get id => text()();

  TextColumn get name => text()();

  TextColumn get username => text()();

  TextColumn get bio => text()();

  TextColumn get imagePath => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PostRow')
class Posts extends Table {
  TextColumn get id => text()();

  TextColumn get userId => text().withDefault(const Constant('main_user'))();

  TextColumn get caption => text().withDefault(const Constant(''))();

  TextColumn get mediaPath => text()();

  TextColumn get mediaType => text().withDefault(const Constant('image'))();

  DateTimeColumn get createdAt => dateTime()();

  IntColumn get likesCount => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [Chats, Messages, UserProfiles, Posts])
class AppDatabase extends _$AppDatabase {
  AppDatabase()
      : super(
          driftDatabase(
            name: 'holagramx',
            web: DriftWebOptions(
              sqlite3Wasm: Uri.parse('sqlite3.wasm'),
              driftWorker: Uri.parse('drift_worker.js'),
            ),
          ),
        );

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(userProfiles);
          }

          if (from < 3) {
            await m.createTable(posts);
          }

          if (from < 4) {
            await m.addColumn(messages, messages.messageType);
            await m.addColumn(messages, messages.mediaPath);
          }
        },
      );
}
