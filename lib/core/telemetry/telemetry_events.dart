/// Every event the app is allowed to record, in one place.
///
/// Four questions are worth answering, and an event only earns its place here
/// by answering one of them:
///
///   1. Why are classes missed?    → the reminder-to-recording chain
///   2. Where is it hard?          → the share and paste flow, step by step
///   3. Where do people give up?   → screens, retries, backing out
///   4. Is any of this helping?    → recording to notes, and the backlog trend
///
/// Anything that answers none of them is noise, costs trust, and should not
/// be added. The names are snake_case because that is what reads well in a
/// SQL `group by`.
class Ev {
  const Ev._();

  // --- Lifecycle and onboarding ------------------------------------------

  static const appOpened = 'app_opened';
  static const onboardingStep = 'onboarding_step';
  static const onboardingFinished = 'onboarding_finished';
  static const onboardingSkipped = 'onboarding_skipped';
  static const permissionAsked = 'permission_asked';
  static const permissionResult = 'permission_result';

  /// One row per install per day it was used. The cheapest possible basis for
  /// retention: no session tracking needed to answer "did they come back".
  static const dayActive = 'day_active';

  // --- Question 1: why classes get missed ---------------------------------

  static const timetableImported = 'timetable_imported';
  static const classReminderFired = 'class_reminder_fired';
  static const classReminderTapped = 'class_reminder_tapped';

  /// Recorded against a timetable slot after it has passed: did a recording
  /// happen in its window or not? This is the whole of question 1, and it
  /// needs `weekday` and `start_min` to be worth anything — the answer is
  /// almost certainly about a specific hour of a specific day.
  static const classOutcome = 'class_outcome';

  // --- Question 2: where the work gets hard -------------------------------

  static const recordingStarted = 'recording_started';
  static const recordingStopped = 'recording_stopped';
  static const recordingFailed = 'recording_failed';
  static const recordingInterrupted = 'recording_interrupted';

  static const shareStarted = 'share_started';
  static const sharePartCompleted = 'share_part_completed';
  static const shareAbandoned = 'share_abandoned';

  static const notesPasted = 'notes_pasted';
  static const notesParseFailed = 'notes_parse_failed';

  /// Seconds from the recording stopping to notes existing. The single most
  /// useful number in the whole set: it is what the app is actually for.
  static const timeToNotes = 'time_to_notes';

  // --- Question 3: where people give up -----------------------------------

  static const screenView = 'screen_view';
  static const backOutWithoutAction = 'back_out_without_action';
  static const retry = 'retry';
  static const rageTap = 'rage_tap';
  static const errorShown = 'error_shown';

  // --- Question 4: whether it helps ---------------------------------------

  static const lectureMarkedStudied = 'lecture_marked_studied';
  static const studyReminderFired = 'study_reminder_fired';
  static const studyReminderTapped = 'study_reminder_tapped';

  /// Taken once a day: how much is waiting, and how old the oldest is. A
  /// falling line here is the app working; a rising one is it failing, and
  /// either way it is visible before anybody complains.
  static const backlogSnapshot = 'backlog_snapshot';

  static const taskCompleted = 'task_completed';
  static const prepPackBuilt = 'prep_pack_built';
  static const groupMessageFlagged = 'group_message_flagged';
  static const groupMessageFiled = 'group_message_filed';

  // --- Consent itself ------------------------------------------------------

  /// Recorded when someone turns sharing on, and — importantly — when they
  /// turn it off. The "off" event is the last thing sent, and sending it is
  /// what lets the server stop counting them as active rather than guessing.
  static const consentChanged = 'consent_changed';

  /// Every name above. A test asserts that nothing is recorded that is not
  /// on this list, so a stray `record('oops')` fails the build rather than
  /// quietly starting a new column in production.
  static const all = <String>{
    appOpened,
    onboardingStep,
    onboardingFinished,
    onboardingSkipped,
    permissionAsked,
    permissionResult,
    dayActive,
    timetableImported,
    classReminderFired,
    classReminderTapped,
    classOutcome,
    recordingStarted,
    recordingStopped,
    recordingFailed,
    recordingInterrupted,
    shareStarted,
    sharePartCompleted,
    shareAbandoned,
    notesPasted,
    notesParseFailed,
    timeToNotes,
    screenView,
    backOutWithoutAction,
    retry,
    rageTap,
    errorShown,
    lectureMarkedStudied,
    studyReminderFired,
    studyReminderTapped,
    backlogSnapshot,
    taskCompleted,
    prepPackBuilt,
    groupMessageFlagged,
    groupMessageFiled,
    consentChanged,
  };
}
