import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../core/di/service_locator.dart';
import '../../../core/utils/local_changes.dart';
import '../../recording/data/local/recording_database.dart';
import '../services/class_sync.dart';
import 'class_offers.dart';
import 'class_populator.dart';
import 'class_server.dart';
import 'enrolment_store.dart';

/// The class account: made when somebody joins a class, deleted from
/// Settings → Privacy & data. Google Play requires the second of those of
/// any app that does the first.
///
/// What goes and what stays is decided by `delete_my_class_account()` on the
/// server (supabase/class_api.sql): the name, every enrolment, CR rights and
/// the sign-in go; lectures and announcements already shared stay with the
/// class as "A former classmate".
class ClassAccount {
  const ClassAccount._();

  /// Whether this phone has a class account. Never makes one up.
  static Future<bool> exists() => ClassServer.hasIdentity();

  /// Delete the account on the server, then take the class off this phone.
  ///
  /// Every lecture on the phone stays: the ones recorded here and the ones
  /// the class shared. Throws [ClassError], with a sentence, when the server
  /// refuses (the only CR of a class) or cannot be reached; nothing on the
  /// phone has changed then, so trying again later is safe.
  static Future<void> delete({
    @visibleForTesting Future<void> Function()? server,
  }) async {
    if (server != null || await ClassServer.hasIdentity()) {
      // The server forgets this phone's notification address with the
      // account; notifications stop here in forgetHere, once no class is
      // left. Not before: a refusal must leave the phone exactly as it was.
      await (server ?? _askServer)();
    }
    await forgetHere();
  }

  static Future<void> _askServer() => ClassServer.ask((c, _) async {
    try {
      await c.rpc('delete_my_class_account');
    } on PostgrestException catch (e) {
      // A class server from before the function existed.
      if (e.code != 'PGRST202') rethrow;
      throw const ClassError(
        'Deleting accounts is not switched on yet. Use Send feedback in '
        'Settings and it will be done by hand.',
      );
    }
  });

  /// The class off this phone, as if it had never joined, keeping every
  /// lecture and note.
  @visibleForTesting
  static Future<void> forgetHere() async {
    final db = await RecordingDatabase.database;
    final folders = await db.rawQuery(
      'SELECT DISTINCT class_subject_id FROM subjects '
      'WHERE class_subject_id IS NOT NULL',
    );
    final subjects = {
      for (final s in EnrolmentStore.cached) s.subjectId,
      for (final row in folders) row['class_subject_id'] as String,
    };
    for (final id in subjects) {
      // notes: false — the class's lectures stay, as ordinary lectures.
      await ClassPopulator.removeSubject(id);
    }
    await EnrolmentStore.clear();
    await ClassOffers.clear();
    await ClassPopulator.forgetFeed();
    await ClassServer.forgetIdentity();

    if (sl.isRegistered<ClassSync>()) {
      // Reminders for the class's timetable come off; notifications stop.
      await sl<ClassSync>().left();
    } else {
      LocalChanges.bump();
    }
  }
}
