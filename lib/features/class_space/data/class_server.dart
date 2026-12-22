import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../../core/errors/error_messages.dart';
import '../../../core/constants/user_profile.dart';
import 'class_models.dart';
import 'class_offers.dart';
import 'class_session.dart';
import 'enrolment_store.dart';

/// Something worth putting on screen, rather than a stack trace.
class ClassError implements Exception, ExplainedError {
  const ClassError(this.message);
  @override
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

  /// How long to wait for an answer before saying there is none.
  ///
  /// The client itself waits for ever. On a bad connection that is a button
  /// reading "Asking…" until somebody closes the app, and a class that never
  /// refreshes again because the last refresh is still going.
  static const patience = Duration(seconds: 25);

  static const noSignal =
      'No answer from the class. Check your internet and '
      'try again.';

  /// This phone was in a class and the server no longer knows it.
  ///
  /// Nothing on the phone has gone. The student types the code again and
  /// their CR lets them back in.
  static bool lostPlace = false;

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
  static Future<void> init() => _starting ??= _start().whenComplete(() {
    // It failed: the next call may try again.
    if (!_ready) _starting = null;
  });

  static Future<void>? _starting;

  static Future<void> _start() async {
    if (_ready || !isConfigured) return;
    try {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: AppConfig.supabaseAnonKey,
        authOptions: FlutterAuthClientOptions(
          localStorage: KeptSession.forUrl(AppConfig.supabaseUrl),
          // Nobody signs in through a link, so a link that looks like a
          // sign-in is somebody else's.
          detectSessionInUri: false,
        ),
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
    try {
      return await whoAmI() != null;
    } catch (_) {
      // It has one, and cannot reach the server to prove it.
      return true;
    }
  }

  /// Who this phone is to the class, or null when it is nobody yet.
  ///
  /// Never makes anybody up. Throws when it was somebody and the server
  /// cannot be asked whether it still is: becoming a stranger because of a
  /// bad minute of signal is the one mistake here that cannot be undone from
  /// the phone.
  static Future<String?> whoAmI() async {
    await init();
    final c = client;
    if (c == null) return null;
    final id = c.auth.currentUser?.id;
    if (id != null) return id;

    final spare = await KeptSession.spare();
    if (spare == null) return null;
    try {
      final back = await c.auth.recoverSession(spare).timeout(patience);
      return back.session?.user.id ?? back.user?.id;
    } on AuthException catch (e) {
      if (!KeptSession.isOver(e)) throw const ClassError(noSignal);
      await KeptSession.forgetSpare();
      return null;
    } on TimeoutException {
      throw const ClassError(noSignal);
    }
  }

  /// The signed-in id, creating an anonymous one the first time.
  ///
  /// Null when there is no signal.
  static Future<String?> signIn() async {
    try {
      return (await _signedIn()).me;
    } on ClassError catch (e) {
      debugPrint('ClassServer: could not sign in ($e)');
      return null;
    }
  }

  static Future<({SupabaseClient client, String me})>? _signingIn;

  /// One at a time. Two screens asking at once on a new phone used to make
  /// two people of it, and only one of them was ever let into the class.
  static Future<({SupabaseClient client, String me})> _signedIn() =>
      _signingIn ??= _signInOnce().whenComplete(() => _signingIn = null);

  static Future<({SupabaseClient client, String me})> _signInOnce() async {
    await init();
    final c = client;
    if (c == null) {
      throw const ClassError('This build cannot reach the class server.');
    }
    try {
      final known = await whoAmI();
      if (known != null) return (client: c, me: known);

      final res = await c.auth.signInAnonymously().timeout(patience);
      final me = res.user?.id;
      if (me == null) throw const ClassError(noSignal);
      return (client: c, me: me);
    } catch (e) {
      debugPrint('ClassServer: could not sign in ($e)');
      throw errorFrom(e);
    }
  }

  /// Ask the class server something, as this phone.
  ///
  /// Everything goes through here, so nothing waits for ever and nothing
  /// shows a student a Postgres error. [taken] is what to say when the row is
  /// already there, and [refused] when it is not this phone's to change.
  static Future<T> ask<T>(
    Future<T> Function(SupabaseClient client, String me) question, {
    String? taken,
    String? refused,
  }) async {
    final who = await _signedIn();
    try {
      return await question(who.client, who.me).timeout(patience);
    } catch (e) {
      debugPrint('ClassServer: $e');
      throw errorFrom(e, taken: taken, refused: refused);
    }
  }

  /// Turn whatever went wrong into a sentence.
  ///
  /// The functions raise their own messages for anything a person did — "that
  /// code does not match any class" — and those are written to be read. Any
  /// other failure is ours or the network's, and saying so beats showing a
  /// Postgres error code to a student.
  static ClassError errorFrom(Object e, {String? taken, String? refused}) {
    if (e is ClassError) return e;
    if (e is TimeoutException || e is SocketException) {
      return const ClassError(noSignal);
    }

    if (e is AuthException) {
      if (e.statusCode == '429') {
        return const ClassError(
          'Too many phones are joining from this Wi-Fi right now. Turn Wi-Fi '
          'off, use mobile data, and try again.',
        );
      }
      return const ClassError(noSignal);
    }

    if (e is PostgrestException) {
      final code = e.code ?? '';
      // Raised by one of our own functions, for a person to read.
      if (code == 'P0001') return ClassError(_sentence(e.message));
      if (code == '23505' && taken != null) return ClassError(taken);
      if (code == '42501') {
        return ClassError(
          refused ?? 'Only a CR of this class can change that.',
        );
      }
      // The function or the column is not there yet: this phone was updated
      // before the class server was.
      if (const {
        'PGRST202',
        'PGRST204',
        '42703',
        '42883',
        '42P01',
      }.contains(code)) {
        return const ClassError(
          'The class server has not had its latest update yet. Tell your CR.',
        );
      }
      if ((int.tryParse(code) ?? 0) >= 500) {
        return const ClassError(
          'The class server is asleep. Tell your CR, and try again later.',
        );
      }
      if (code.startsWith('PGRST3')) {
        return const ClassError('Close Lecto, open it again, and try again.');
      }
      return const ClassError('That did not go through. Try again.');
    }
    // What the http client throws when there is no network at all.
    if (e.toString().contains('ClientException')) {
      return const ClassError(noSignal);
    }
    return const ClassError('That did not go through. Try again.');
  }

  /// "you have already created a class" → "You have already created a class."
  static String _sentence(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return 'That did not go through. Try again.';
    final capital = text[0].toUpperCase() + text.substring(1);
    return RegExp(r'[.!?]$').hasMatch(capital) ? capital : '$capital.';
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
  }) => ask(
    (c, _) => c.rpc(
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
    ),
  );

  /// Where that ask got to, or null when the server could not be asked.
  ///
  /// The two are different to look at. "Never asked" is an empty form, and
  /// showing that to somebody who applied yesterday reads as their request
  /// having been lost.
  static Future<CrStatus?> crStatus() async {
    try {
      return await ask((c, me) async {
        final answers = await Future.wait<Object?>([
          c.rpc('my_cr_status'),
          c.from('class_crs').select('class_id').eq('user_id', me).limit(1),
        ]);
        final row = answers.first;
        final asked = row is Map
            ? CrStatus.fromJson(row.cast<String, dynamic>())
            : CrStatus.unknown;
        return (answers.last! as List).isEmpty ? asked : asked.running;
      });
    } on ClassError catch (e) {
      debugPrint('ClassServer: could not read the CR status ($e)');
      return null;
    }
  }

  /// Make the class. Refused by the server unless the admin approved them.
  static Future<({String id, String name, String joinCode})> createClass({
    required String name,
    String? university,
    String? department,
  }) => ask((c, _) async {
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
  });

  // -------------------------------------------------------------------------
  // Joining
  // -------------------------------------------------------------------------

  /// What a class looks like from its code, before you are in it.
  static Future<ClassPreview> lookUp(String code) => ask((c, _) async {
    final row = await c.rpc('class_by_code', params: {'p_code': code.trim()});
    final preview = row is Map
        ? ClassPreview.fromJson(row.cast<String, dynamic>())
        : null;
    if (preview == null) {
      throw const ClassError('That code does not match any class.');
    }
    return preview;
  });

  /// Ask for the subjects you take. One call, so six ticks cannot half-send.
  ///
  /// [letIn] is how many of them let you straight in, because you are already
  /// in the class. The rest wait for the CR.
  static Future<({String className, int asked, int letIn})> enrol({
    required String code,
    required List<String> subjectIds,
    required String name,
  }) async {
    final result = await ask((c, _) async {
      final row = await c.rpc(
        'enrol',
        params: {
          'p_code': code.trim(),
          'p_subjects': subjectIds,
          'p_name': name.trim(),
        },
      );
      final map = (row as Map).cast<String, dynamic>();
      return (
        className: map['class_name'] as String? ?? 'your class',
        asked: (map['asked'] as num?)?.toInt() ?? 0,
        letIn: (map['let_in'] as num?)?.toInt() ?? 0,
      );
    });
    lostPlace = false;
    await ClassOffers.taken(subjectIds);
    return result;
  }

  /// Join more subjects of a class you are already in: the new semester's,
  /// usually. No code, because the server knows you are in the class, and no
  /// waiting, unless it is a subject you once left or were taken out of.
  static Future<({int asked, int letIn})> enrolMore(
    List<String> subjectIds,
  ) async {
    final result = await ask((c, _) async {
      final row = await c.rpc('enrol_more', params: {'p_subjects': subjectIds});
      final map = (row as Map).cast<String, dynamic>();
      return (
        asked: (map['asked'] as num?)?.toInt() ?? 0,
        letIn: (map['let_in'] as num?)?.toInt() ?? 0,
      );
    });
    await ClassOffers.taken(subjectIds);
    return result;
  }

  // -------------------------------------------------------------------------
  // What a CR announces
  // -------------------------------------------------------------------------

  static const _crOnly = 'Only a CR of this class can tell it something.';

  /// Post an assignment, a quiz or a notice to everybody taking a subject.
  ///
  /// Written straight to the table rather than through a function: the policy
  /// on `class_posts` already refuses an insert from anybody who is not a CR
  /// of that subject, which is the only rule there is to enforce.
  ///
  /// [id] belongs to one draft, however many times it is sent. When the
  /// answer is lost and the CR presses the button again, the server already
  /// has that one, and the class is told once instead of twice.
  static Future<void> announce({
    required String id,
    required String subjectId,
    required String kind,
    required String title,
    String? body,
    DateTime? dueAt,
    bool urgent = false,
  }) async {
    final name = await myName();
    await ask((c, me) async {
      try {
        await c.from('class_posts').insert({
          'id': id,
          'subject_id': subjectId,
          ..._announcement(kind: kind, title: title, body: body, dueAt: dueAt),
          'author_id': me,
          'author_name': name,
          'urgent': urgent,
        });
      } on PostgrestException catch (e) {
        if (e.code != '23505') rethrow;
      }
    }, refused: _crOnly);
  }

  /// Correct one that is already out. It reaches every phone as an edit, and
  /// anybody who has ticked it off keeps their tick.
  static Future<void> editAnnouncement({
    required String id,
    required String kind,
    required String title,
    String? body,
    DateTime? dueAt,
  }) async {
    final name = await myName();
    final changed = await ask(
      (c, _) => c
          .from('class_posts')
          .update({
            ..._announcement(
              kind: kind,
              title: title,
              body: body,
              dueAt: dueAt,
            ),
            'edited_at': DateTime.now().toUtc().toIso8601String(),
            'edited_by': name,
          })
          .eq('id', id)
          .select('id'),
      refused: _crOnly,
    );
    if (changed.isEmpty) {
      throw const ClassError('That announcement is not there any more.');
    }
  }

  static Map<String, dynamic> _announcement({
    required String kind,
    required String title,
    required String? body,
    required DateTime? dueAt,
  }) => {
    'kind': kind,
    'title': title.trim(),
    'body': (body?.trim().isEmpty ?? true) ? null : body!.trim(),
    // Kept as a date at midday rather than midnight: "due 6 October" means
    // the sixth, and a midnight timestamp reads as the fifth in any time zone
    // behind the one it was written in.
    'due_at': dueAt == null
        ? null
        : DateTime(
            dueAt.year,
            dueAt.month,
            dueAt.day,
            12,
          ).toUtc().toIso8601String(),
  };

  /// Take one back. It leaves everybody's phone the next time they are online.
  static Future<void> deleteAnnouncement(String id) => ask(
    (c, _) => c.from('class_posts').delete().eq('id', id),
    refused: _crOnly,
  );

  /// Everything announced to one subject, newest first, as the CR sees it.
  static Future<List<Announcement>> announcements(String subjectId) =>
      ask((c, _) async {
        final rows = await c
            .from('class_posts')
            .select(
              'id, kind, title, body, due_at, author_name, created_at, '
              'edited_at',
            )
            .eq('subject_id', subjectId)
            .order('created_at', ascending: false)
            .limit(100);
        return [for (final row in rows) ?Announcement.fromJson(row)];
      });

  /// The name the class sees on anything this phone posts.
  static Future<String> myName() async {
    try {
      final rows = await ask(
        (c, me) => c
            .from('profiles')
            .select('display_name')
            .eq('user_id', me)
            .limit(1),
      );
      final name = (rows.firstOrNull?['display_name'] as String?)?.trim();
      if (name != null && name.isNotEmpty) return name;
    } on ClassError {
      // Falls through. A vague byline beats a post that failed over a name.
    }
    final here = await UserProfile.name();
    return here.isEmpty ? 'a classmate' : here;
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
  /// Null means no answer that can be trusted. The caller needs to tell that
  /// apart from "the server says you are in nothing", because the second one
  /// means taking a subject off somebody's timetable and the first one must
  /// not.
  ///
  /// Never signs anybody in. A phone whose place in the class was lost would
  /// otherwise become a new person here, quietly, be told that the new person
  /// is in no class, and clear the timetable of the old one.
  static Future<List<EnrolledSubject>?> fetchMine() async {
    try {
      final me = await whoAmI();
      if (me == null) {
        lostPlace = EnrolmentStore.hasAnyClass;
        return null;
      }
      final answer = await ask((c, _) async {
        try {
          // Version 2 also says which of the class's subjects they could
          // join, which is how a new semester reaches them.
          return await c.rpc('my_classes', params: {'p_version': 2});
        } on PostgrestException catch (e) {
          // A class server from before semesters: the plain list.
          if (e.code != 'PGRST202') rethrow;
          return await c.rpc('my_classes');
        }
      });
      final rows = answer is Map ? answer['subjects'] : answer;
      final fresh = [
        for (final raw in (rows as List? ?? const []))
          ?EnrolledSubject.fromJson((raw as Map).cast<String, dynamic>()),
      ];
      await EnrolmentStore.write(fresh, owner: me);
      if (answer is Map) {
        await ClassOffers.write([
          for (final raw in (answer['offers'] as List? ?? const []))
            ?ClassOffer.fromJson((raw as Map).cast<String, dynamic>()),
        ]);
      }
      lostPlace = false;
      return fresh;
    } catch (e) {
      // Offline is the normal case in a lecture theatre, and what the phone
      // already knows is still true.
      debugPrint('ClassServer: could not refresh the class ($e)');
      return null;
    }
  }

  /// Sign this phone out of the class, once its account has been deleted.
  ///
  /// Only here: the account is already gone, so there is nothing on the server
  /// to sign out of. The kept copy goes too, or it would bring the deleted
  /// person straight back. Joining again later makes a new person.
  static Future<void> forgetIdentity() async {
    try {
      await init();
      await client?.auth.signOut(scope: SignOutScope.local);
    } catch (e) {
      debugPrint('ClassServer: could not sign out here ($e)');
    }
    await KeptSession.forgetSpare();
  }

  /// Leave a subject.
  ///
  /// The server first. Taking it off the phone alone looks as if it worked,
  /// and then the subject is back the next morning.
  static Future<void> drop(String subjectId) async {
    await ask(
      (c, me) => c
          .from('enrollments')
          .delete()
          .eq('subject_id', subjectId)
          .eq('user_id', me),
    );
    await EnrolmentStore.forget(subjectId);
  }
}
