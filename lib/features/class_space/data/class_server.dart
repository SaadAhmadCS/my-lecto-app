import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import 'class_models.dart';
import 'enrolment_store.dart';

/// Something worth putting on screen, rather than a stack trace.
class ClassError implements Exception {
  const ClassError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The class server: asking to be a CR, making a class, joining one.
///
/// Everything in Lecto before this was private to one phone. A class is the
/// first thing that is shared, so the server has to know who is asking —
/// which it does anonymously. A real identity to the database, and no email,
/// no password and no signup screen to the student. Typing the code is the
/// whole of it.
///
/// Every call here is a database function rather than a table write. The app
/// is not trusted to decide who may do what; it is only the thing that asks.
class ClassServer {
  const ClassServer._();

  static bool _ready = false;

  /// Whether this build has a server to talk to at all. The dev build has no
  /// INTERNET permission, so it never does.
  static bool get isConfigured =>
      AppConfig.supabaseUrl.isNotEmpty && AppConfig.supabaseAnonKey.isNotEmpty;

  /// Start the client. Idempotent, and safe to call when unconfigured.
  ///
  /// Deliberately not called while the app is starting. Most people who
  /// install Lecto are never in a class, and making all of them wait for a
  /// network client before the first frame is a cost paid by everybody for a
  /// feature few of them use.
  static Future<void> init() async {
    if (_ready || !isConfigured) return;
    try {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        anonKey: AppConfig.supabaseAnonKey,
        // Nothing here needs a socket held open through a lecture.
        realtimeClientOptions: const RealtimeClientOptions(eventsPerSecond: 1),
      );
      _ready = true;
    } catch (e) {
      debugPrint('ClassServer: could not start ($e)');
    }
  }

  static SupabaseClient? get client {
    if (!_ready) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// Whether this phone has ever touched the class system.
  ///
  /// True once an anonymous identity exists, which only happens when somebody
  /// asks to be a CR, looks up a code, or enrols. It is the honest signal for
  /// "is any of this relevant to this phone?" — unlike holding an enrolment,
  /// which a CR who has not joined their own subjects does not.
  ///
  /// Cheap: starting the client reads a stored session off disk and makes no
  /// network call, and nobody who has never used the class gets an identity
  /// minted just so a settings row can be drawn.
  static Future<bool> hasIdentity() async {
    if (!isConfigured) return false;
    await init();
    return client?.auth.currentSession != null;
  }

  /// The signed-in id, creating an anonymous one the first time.
  static Future<String?> signIn() async {
    await init();
    final c = client;
    if (c == null) return null;
    final existing = c.auth.currentUser?.id;
    if (existing != null) return existing;
    try {
      final res = await c.auth.signInAnonymously();
      return res.user?.id;
    } catch (e) {
      debugPrint('ClassServer: could not sign in ($e)');
      return null;
    }
  }

  static Future<SupabaseClient> _signedIn() async {
    await init();
    final c = client;
    if (c == null) {
      throw const ClassError('This build cannot reach the class server.');
    }
    if (await signIn() == null) {
      throw const ClassError('Could not reach the server. Check your signal.');
    }
    return c;
  }

  /// Turn a database error into a sentence.
  ///
  /// The functions raise their own messages for anything a person did — "that
  /// code does not match any class" — and those are written to be read. Any
  /// other failure is ours or the network's, and saying so beats showing a
  /// Postgres error code to a student.
  static ClassError _asError(Object e) {
    if (e is PostgrestException) {
      final m = e.message;
      if (m.isNotEmpty && !m.contains('{') && m.length < 160) {
        return ClassError(m);
      }
    }
    if (e is ClassError) return e;
    return const ClassError('That did not go through. Try again.');
  }

  // -------------------------------------------------------------------------
  // Becoming a CR
  // -------------------------------------------------------------------------

  /// Ask the admin to verify that you are the CR of your section.
  static Future<void> requestCr({
    required String fullName,
    required String rollNo,
    required String university,
    required String department,
    required String sectionName,
    required String contact,
    String? vouchedBy,
  }) async {
    final c = await _signedIn();
    try {
      await c.rpc(
        'request_cr',
        params: {
          'p_full_name': fullName.trim(),
          'p_roll_no': rollNo.trim(),
          'p_university': university.trim(),
          'p_department': department.trim(),
          'p_section_name': sectionName.trim(),
          'p_contact': contact.trim(),
          'p_vouched_by': vouchedBy?.trim(),
        },
      );
    } catch (e) {
      throw _asError(e);
    }
  }

  /// Where that ask got to. Returns [CrStatus.unknown] with no signal, so the
  /// screen says "never asked" rather than inventing an approval.
  static Future<CrStatus> crStatus() async {
    try {
      final c = await _signedIn();
      final row = await c.rpc('my_cr_status');
      if (row is Map) {
        return CrStatus.fromJson(row.cast<String, dynamic>());
      }
    } catch (e) {
      debugPrint('ClassServer: could not read the CR status ($e)');
    }
    return CrStatus.unknown;
  }

  /// Make the class. Refused by the server unless the admin approved them.
  static Future<({String id, String name, String joinCode})> createClass({
    required String name,
    String? university,
    String? department,
  }) async {
    final c = await _signedIn();
    try {
      final row = await c.rpc(
        'create_class',
        params: {
          'p_name': name.trim(),
          'p_university': university?.trim(),
          'p_department': department?.trim(),
        },
      );
      final map = (row as Map).cast<String, dynamic>();
      return (
        id: map['id'] as String,
        name: map['name'] as String,
        joinCode: map['join_code'] as String,
      );
    } catch (e) {
      throw _asError(e);
    }
  }

  // -------------------------------------------------------------------------
  // Joining
  // -------------------------------------------------------------------------

  /// What a class looks like from its code, before you are in it.
  static Future<ClassPreview> lookUp(String code) async {
    final c = await _signedIn();
    try {
      final row = await c.rpc('class_by_code', params: {'p_code': code});
      final preview = row is Map
          ? ClassPreview.fromJson(row.cast<String, dynamic>())
          : null;
      if (preview == null) {
        throw const ClassError('That code does not match any class.');
      }
      return preview;
    } catch (e) {
      throw _asError(e);
    }
  }

  /// Ask for the subjects you take. One call, so six ticks cannot half-send.
  static Future<({String className, int asked})> enrol({
    required String code,
    required List<String> subjectIds,
    required String name,
  }) async {
    final c = await _signedIn();
    try {
      final row = await c.rpc(
        'enrol',
        params: {
          'p_code': code,
          'p_subjects': subjectIds,
          'p_name': name.trim(),
        },
      );
      final map = (row as Map).cast<String, dynamic>();
      return (
        className: map['class_name'] as String? ?? 'your class',
        asked: (map['asked'] as num?)?.toInt() ?? 0,
      );
    } catch (e) {
      throw _asError(e);
    }
  }

  // -------------------------------------------------------------------------
  // What a CR announces
  // -------------------------------------------------------------------------

  /// Post an assignment, a quiz or a notice to everybody taking a subject.
  ///
  /// Written straight to the table rather than through a function: the policy
  /// on `class_posts` already refuses an insert from anybody who is not a CR
  /// of that subject, which is the only rule there is to enforce.
  static Future<void> announce({
    required String subjectId,
    required String kind,
    required String title,
    String? body,
    DateTime? dueAt,
    bool urgent = false,
  }) async {
    final c = await _signedIn();
    final me = await signIn();
    try {
      await c.from('class_posts').insert({
        'subject_id': subjectId,
        'kind': kind,
        'title': title.trim(),
        if (body != null && body.trim().isNotEmpty) 'body': body.trim(),
        // Kept as a date at midday rather than midnight: "due 6 October"
        // means the sixth, and a midnight timestamp reads as the fifth in
        // any time zone behind the one it was written in.
        if (dueAt != null)
          'due_at': DateTime(
            dueAt.year,
            dueAt.month,
            dueAt.day,
            12,
          ).toUtc().toIso8601String(),
        'author_id': me,
        'author_name': await myName(),
        'urgent': urgent,
      });
    } catch (e) {
      throw _asError(e);
    }
  }

  /// The name the class sees on anything this phone posts.
  static Future<String> myName() async {
    final me = await signIn();
    final c = client;
    if (c == null || me == null) return 'a classmate';
    try {
      final rows = await c
          .from('profiles')
          .select('display_name')
          .eq('user_id', me)
          .limit(1);
      final list = rows as List;
      if (list.isNotEmpty) {
        final name = (list.first as Map)['display_name'] as String?;
        if (name != null && name.trim().isNotEmpty) return name.trim();
      }
    } catch (_) {
      // Falls through. A vague byline beats a post that failed over a name.
    }
    return 'a classmate';
  }

  // -------------------------------------------------------------------------
  // What this phone is in
  // -------------------------------------------------------------------------

  /// Every subject this phone is enrolled in or waiting for, with its weekly
  /// classes. One call, because it runs at every launch on a phone that may
  /// have one bar.
  ///
  /// The result is cached, so the caller gets what it already had when there
  /// is no signal rather than an empty class.
  static Future<List<EnrolledSubject>> refresh() async =>
      await fetchMine() ?? EnrolmentStore.cached;

  /// The same, but says whether it actually reached the server.
  ///
  /// Null means no signal. The caller needs to tell that apart from "the
  /// server says you are in nothing", because the second one means taking a
  /// subject off somebody's timetable and the first one must not.
  static Future<List<EnrolledSubject>?> fetchMine() async {
    try {
      final c = await _signedIn();
      final rows = await c.rpc('my_classes');
      final fresh = [
        for (final raw in (rows as List? ?? const []))
          ?EnrolledSubject.fromJson((raw as Map).cast<String, dynamic>()),
      ];
      await EnrolmentStore.write(fresh);
      return fresh;
    } catch (e) {
      // Offline is the normal case in a lecture theatre, and what the phone
      // already knows is still true.
      debugPrint('ClassServer: could not refresh the class ($e)');
      return null;
    }
  }

  /// Leave a subject. The local copy goes whether or not the server answers.
  static Future<void> drop(String subjectId) async {
    final userId = await signIn();
    final c = client;
    if (c != null && userId != null) {
      try {
        await c
            .from('enrollments')
            .delete()
            .eq('subject_id', subjectId)
            .eq('user_id', userId);
      } catch (e) {
        debugPrint('ClassServer: could not drop the subject ($e)');
      }
    }
    await EnrolmentStore.write(
      EnrolmentStore.cached.where((s) => s.subjectId != subjectId).toList(),
    );
  }
}
