import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Events waiting for a network, in their own database.
///
/// Deliberately not a table inside the recordings database. Two reasons, and
/// both are about trust rather than tidiness: "delete everything I've sent"
/// becomes deleting one file that provably contains no lecture, and a bug in
/// this code can never corrupt somebody's term of recordings.
///
/// A phone in a lecture theatre has no signal, so nothing here assumes the
/// network exists. Events queue, get sent when they can, and are thrown away
/// if they get old — a fortnight-late event answers no question worth asking.
class TelemetryOutbox {
  TelemetryOutbox({this.fileName = 'lecto_telemetry.db'});

  final String fileName;

  static const _table = 'outbox';

  /// Beyond this the queue is trimmed oldest-first. A phone that never gets
  /// online must not fill up because of analytics.
  static const maxRows = 2000;

  /// Events older than this are dropped unsent.
  static const maxAge = Duration(days: 14);

  Database? _db;

  Future<Database> get _database async {
    if (_db != null) return _db!;
    final path = p.join(await getDatabasesPath(), fileName);
    return _db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE $_table (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            ts TEXT NOT NULL,
            props TEXT NOT NULL,
            sent_at TEXT
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_outbox_sent ON $_table (sent_at, id)',
        );
      },
    );
  }

  /// Queue one event. Returns its row id.
  Future<int> add(
    String name,
    Map<String, Object?> props, {
    DateTime? at,
  }) async {
    final db = await _database;
    final id = await db.insert(_table, {
      'name': name,
      'ts': (at ?? DateTime.now()).toUtc().toIso8601String(),
      'props': jsonEncode(props),
      'sent_at': null,
    });
    await _trim(db);
    return id;
  }

  /// The next batch to send, oldest first.
  Future<List<OutboxEntry>> pending({int limit = 100}) async {
    final db = await _database;
    final rows = await db.query(
      _table,
      where: 'sent_at IS NULL',
      orderBy: 'id ASC',
      limit: limit,
    );
    return rows.map(OutboxEntry.fromRow).toList();
  }

  /// Everything still on the phone, newest first — what the "see what's been
  /// sent" screen shows. Being able to read it back in plain words is the
  /// point: a claim about what is collected that can be checked beats a
  /// privacy policy nobody reads.
  Future<List<OutboxEntry>> recent({int limit = 200}) async {
    final db = await _database;
    final rows = await db.query(_table, orderBy: 'id DESC', limit: limit);
    return rows.map(OutboxEntry.fromRow).toList();
  }

  Future<void> markSent(Iterable<int> ids) async {
    if (ids.isEmpty) return;
    final db = await _database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      _table,
      {'sent_at': now},
      where: 'id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids.toList(),
    );
  }

  Future<int> unsentCount() async {
    final db = await _database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM $_table WHERE sent_at IS NULL',
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  /// Drop everything, sent or not.
  Future<void> clear() async {
    final db = await _database;
    await db.delete(_table);
  }

  /// Age out and cap the queue.
  Future<void> _trim(Database db) async {
    final cutoff = DateTime.now().toUtc().subtract(maxAge).toIso8601String();
    await db.delete(_table, where: 'ts < ?', whereArgs: [cutoff]);
    // Sent rows are kept only so the person can see them; they go first.
    await db.delete(
      _table,
      where:
          '''
        id NOT IN (
          SELECT id FROM $_table ORDER BY sent_at IS NULL DESC, id DESC
          LIMIT $maxRows
        )
      ''',
    );
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

/// One queued event.
class OutboxEntry {
  const OutboxEntry({
    required this.id,
    required this.name,
    required this.at,
    required this.props,
    required this.sent,
  });

  final int id;
  final String name;
  final DateTime at;
  final Map<String, Object?> props;
  final bool sent;

  factory OutboxEntry.fromRow(Map<String, Object?> row) => OutboxEntry(
    id: row['id'] as int,
    name: row['name'] as String,
    at:
        DateTime.tryParse(row['ts'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    props: (jsonDecode(row['props'] as String? ?? '{}') as Map)
        .cast<String, Object?>(),
    sent: row['sent_at'] != null,
  );

  /// How this reads on the "see what's been sent" screen — deliberately the
  /// whole truth, not a summary of it.
  String get plainText {
    if (props.isEmpty) return name;
    final parts = props.entries.map((e) => '${e.key}=${e.value}').join(', ');
    return '$name · $parts';
  }
}
