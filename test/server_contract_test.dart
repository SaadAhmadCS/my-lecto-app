import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_models.dart';
import 'package:my_lecto/features/class_space/data/class_populator.dart';
import 'package:my_lecto/features/class_space/data/enrolment_store.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// What the server really says, read by the app's own code.
///
/// The files in test/fixtures/server are answers the class server gave in a
/// throwaway database, during a walk through every kind of person (the SQL
/// files, upgraded the way the live project was). A field renamed on one side
/// and not the other passes every test written against the app's own guess
/// of the shape; it does not pass these.
void main() {
  sqfliteFfiInit();

  dynamic fixture(String name) =>
      jsonDecode(File('test/fixtures/server/$name.json').readAsStringSync());
  Map<String, dynamic> map(String name) =>
      (fixture(name) as Map).cast<String, dynamic>();

  List<EnrolledSubject> subjectsOf(dynamic rows) => [
    for (final raw in rows as List)
      ?EnrolledSubject.fromJson((raw as Map).cast<String, dynamic>()),
  ];

  group('what the app reads from the server', () {
    test('its classes, in the shape 1.3.4 asks for', () {
      final answer = map('my_classes_v2');
      final rows = answer['subjects'] as List;
      final mine = subjectsOf(rows);
      expect(mine, hasLength(rows.length), reason: 'none may be dropped');
      expect(mine.every((s) => s.isApproved), isTrue);
      expect(mine.every((s) => s.slots.length == 1), isTrue);
      expect(mine.map((s) => s.className).toSet(), {'BCS-6A'});
      expect(mine.every((s) => !s.isEnded), isTrue);
      expect(answer['offers'], isEmpty);
    });

    test('its classes, in the shape older phones ask for', () {
      final rows = fixture('my_classes_v1') as List;
      expect(subjectsOf(rows), hasLength(rows.length));
    });

    test('a new semester: last one filed, this one offered', () {
      final answer = map('my_classes_offers');
      final mine = subjectsOf(answer['subjects']);
      final ended = mine.where((s) => s.isEnded).toList();
      expect(ended, isNotEmpty);
      expect(ended.every((s) => s.endedAs == 'BCS-6A'), isTrue);
      expect(ended.every((s) => s.slots.isEmpty), isTrue);

      final offers = [
        for (final raw in answer['offers'] as List)
          ?ClassOffer.fromJson((raw as Map).cast<String, dynamic>()),
      ];
      expect(offers, hasLength((answer['offers'] as List).length));
      expect(offers.map((o) => o.name).toSet(), {
        'Machine Learning',
        'Compilers',
      });
      expect(offers.every((o) => o.className == 'BCS-7A'), isTrue);
    });

    test('a class looked up by its code', () {
      final stranger = ClassPreview.fromJson(map('class_by_code'))!;
      expect(stranger.name, 'BCS-6A');
      expect(stranger.subjects, hasLength(3));
      expect(stranger.member, isFalse);

      final member = ClassPreview.fromJson(map('class_by_code_member'))!;
      expect(member.member, isTrue);
      expect(
        member.subjects.map((s) => s.name).toSet(),
        {'Machine Learning', 'Compilers'},
        reason: 'only this semester is open to join',
      );
    });

    test('asking to join, and starting a semester', () {
      final enrol = map('enrol');
      expect(enrol['class_name'], 'BCS-6A');
      expect(enrol['asked'], 2);
      expect(enrol['let_in'], 0);
      expect(map('start_next_term')['ended'], 3);
      expect(map('create_class')['join_code'], isA<String>());
    });

    test('a verified CR', () {
      final status = CrStatus.fromJson(map('my_cr_status'));
      expect(status.state, CrState.verified);
      expect(status.hasClass, isTrue, reason: 'read after making the class');
    });
  });

  group('the class feed, through the populator', () {
    late Database db;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await EnrolmentStore.clear();
      db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await RecordingDatabase.createForTesting(db);
      RecordingDatabase.overrideForTesting(db);
    });

    tearDown(() async {
      RecordingDatabase.overrideForTesting(null);
      await db.close();
    });

    test('lectures and announcements land, and a correction replaces the '
        'notes', () async {
      final mine = subjectsOf(map('my_classes_v2')['subjects']);
      await EnrolmentStore.write(mine);

      final first = await const ClassPopulator().fill(
        mine,
        page: (since, limit) async => map('feed_first'),
      );
      expect(first.lectures, 1);
      final lecture = (await db.query(
        'recordings',
        where: 'from_note_id IS NOT NULL',
      )).single;
      expect(lecture['notes_markdown'], contains('Packets'));
      expect(lecture['notes_markdown'], isNot(contains('Good morning')));

      final second = await const ClassPopulator().fill(
        mine,
        page: (since, limit) async => map('feed_since'),
      );
      expect(second.posts, 3);
      final posts = await db.query('class_posts');
      expect(posts.map((p) => p['kind']).toSet(), {
        'assignment',
        'quiz',
        'cancelled',
      });
      final corrected = (await db.query(
        'recordings',
        where: 'from_note_id IS NOT NULL',
      )).single;
      expect(corrected['notes_markdown'], contains('corrected'));
      expect(
        await db.query('recordings', where: 'from_note_id IS NOT NULL'),
        hasLength(1),
        reason: 'the correction is the same lecture, not a second one',
      );
    });
  });
}
