import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/constants/transcription_language.dart';
import '../../../../core/errors/error_messages.dart';
import '../../../../core/routes/app_router.dart';
import '../../../../core/services/ai_share_service.dart';
import '../../../../core/services/notes_parser.dart';
import '../../../class_space/data/class_models.dart';
import '../../../class_space/data/class_server.dart';
import '../../../class_space/data/lecture_posts_repo.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/ui/motion.dart';
import '../../../study_time/data/study_backlog.dart';
import '../../../study_time/services/study_reminder_service.dart';
import '../../../../shared/widgets/export_options_sheet.dart';
import '../../../../shared/widgets/primary_pill_button.dart';
import '../../../../shared/widgets/recording_card.dart';
import '../../../subjects/data/subject_dao.dart';
import '../../data/local/parts_progress.dart';
import '../../data/local/recording_dao.dart';
import '../../data/local/recording_feed.dart';
import '../../data/services/recording_deletion_service.dart';
import '../widgets/paste_notes_sheet.dart';
import '../widgets/recording_audio_player.dart';
import '../widgets/structured_notes_view.dart';
import '../widgets/lecture_parts_sheet.dart';
import '../../../../core/telemetry/telemetry.dart';
import '../../../../core/telemetry/telemetry_events.dart';
import '../widgets/transcript_search.dart';
import 'lecture_photos_screen.dart';

/// One recording: its notes, its study guide and its audio.
///
/// Notes arrive by pasting your AI app's reply back in.
class RecordingDetailScreen extends StatefulWidget {
  final String recordingId;
  final String title;

  const RecordingDetailScreen({
    super.key,
    required this.recordingId,
    required this.title,
  });

  @override
  State<RecordingDetailScreen> createState() => _RecordingDetailScreenState();
}

class _RecordingDetailScreenState extends State<RecordingDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final RecordingDao _dao = context.read<RecordingDao>();
  late final SubjectDao _subjectDao = context.read<SubjectDao>();
  late final RecordingDeletionService _deleter = RecordingDeletionService(
    dao: _dao,
  );
  ParsedNotes? _localNotes;

  /// There is no such lecture. Reached from an old notification, or from a
  /// list that was drawn before the lecture was deleted.
  bool _missing = false;

  /// These notes came from the class rather than from this phone's microphone.
  bool _fromClass = false;

  /// Who in the class shared it. The join screen promises everyone gets the
  /// notes "with their name on them", and this page never said whose.
  String? _sharedBy;
  bool _hasAudio = false;
  List<({String path, Duration at})> _photos = const [];

  /// A paste is on its way in. The button is right under the thumb, and the
  /// second tap used to open the same reply again on top of itself.
  bool _pasting = false;

  /// Asking the class what it has, or giving it these notes.
  bool _posting = false;

  /// Whether this lecture already had notes when the screen opened. Time to
  /// notes is only meaningful for the first set; pasting a better reply a
  /// week later is not a slower app.
  bool _notesExistedBefore = false;
  bool _isSharing = false;

  /// Sends the player to where a line of the notes was said.
  final AudioJump _jump = AudioJump();

  /// How far down the study guide the student has read, 0 to 1.
  final ValueNotifier<double> _guideProgress = ValueNotifier(0);

  /// A long lecture goes to the AI in parts; these track how far that got.
  List<LecturePart> _parts = const [];
  final Set<int> _sharedParts = {};
  bool _sentThisVisit = false;
  final Set<int> _pastedParts = {};

  // State
  String _processingStatus = 'pending';
  String? _transcriptContent;
  String? _summaryContent;

  /// The full study guide, on its own tab.
  String? get _studyGuide => _localNotes?.studyGuide;

  /// What search looks through: the study guide as plain text, or for a
  /// lecture from before study guides, its transcript.
  String? get _searchText {
    final guide = _studyGuide;
    if (guide != null) {
      return guide
          .replaceAll(RegExp(r'^#+\s*', multiLine: true), '')
          .replaceAll('**', '');
    }
    return _transcriptContent;
  }

  /// Words in what the second tab shows.
  int get _wordCount =>
      RegExp(r'\S+').allMatches(_studyGuide ?? _transcriptContent ?? '').length;
  bool _isLoading = true;

  /// Whether this lecture has been gone over. Clearing it is what takes the
  /// lecture out of the study reminder.
  bool _studied = false;
  String? _error;
  late String _title = widget.title;
  Map<String, dynamic>? _subject;
  DateTime? _recordedAt;
  Duration? _duration;

  // Search within the study guide (ORG-013)
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  TranscriptSearchIndex? _searchIndex;
  List<TranscriptMatch> _matches = const [];
  int _currentMatch = 0;
  List<GlobalKey> _paragraphKeys = const [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    // Notes ↔ Study guide: a small click, however the tab was changed.
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) Feel.select();
    });
    _load();
    _loadStudied();
  }

  Future<void> _loadStudied() async {
    final studied = await StudyBacklog.isStudied(widget.recordingId);
    if (mounted) setState(() => _studied = studied);
  }

  Future<void> _toggleStudied() async {
    Feel.select();
    final next = !_studied;
    setState(() => _studied = next);
    await StudyBacklog.setStudied(widget.recordingId, next);
    final recordedAt = _recordedAt;
    if (next && recordedAt != null) {
      // How long a lecture sat before anyone went back to it. The gap between
      // recording and studying is the pile-up the app exists to prevent, so
      // it is the number that says whether it is working.
      unawaited(
        Telemetry.i.record(Ev.lectureMarkedStudied, {
          'age_days': DateTime.now().difference(recordedAt).inDays,
          'has_notes': _localNotes != null,
        }),
      );
    }
    // The nudges name what is left, so they are rebuilt as soon as that
    // changes rather than waiting for the next launch.
    await sl<StudyReminderService>().reschedule();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(next ? 'Marked as studied' : 'Back on the study list'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Load everything this recording has. There is nowhere else to look.
  Future<void> _load() async {
    try {
      final row = await _dao.getRecording(widget.recordingId);
      final notes = await _dao.getNotes(widget.recordingId);
      final chunks = await _dao.getChunks(widget.recordingId);
      final photos = await _dao.getPhotos(widget.recordingId);
      final progress = await PartsProgress.of(widget.recordingId);
      final subject = row == null
          ? null
          : await _subjectDao.getSubject(row['subject_id'] as String);

      if (!mounted) return;
      setState(() {
        _missing = row == null;
        _fromClass = row?['from_note_id'] != null;
        final by = (row?['from_author'] as String?)?.trim();
        _sharedBy = by == null || by.isEmpty ? null : by;
        _hasAudio = chunks.isNotEmpty;
        _photos = [
          for (final photo in photos)
            (
              path: photo['file_path'] as String,
              at: Duration(milliseconds: (photo['timestamp_ms'] as int?) ?? 0),
            ),
        ];
        _sharedParts.addAll(progress.sent);
        _pastedParts.addAll(progress.pasted);
        if (notes != null) {
          _localNotes = NotesParser.parse(notes.notesMarkdown);
          _notesExistedBefore = true;
          _summaryContent = notes.notesMarkdown;
          _transcriptContent ??= notes.transcriptMarkdown;
        }
        if (row != null) {
          _title = row['title'] as String? ?? _title;
          final durationMs = row['total_duration_ms'] as int?;
          if (durationMs != null && durationMs > 0) {
            _duration ??= Duration(milliseconds: durationMs);
          }
          _recordedAt ??= DateTime.tryParse(row['created_at'] as String? ?? '');
        }
        _subject = subject;
        _parts = AiShareService.needsParts(_duration)
            ? AiShareService.planParts([
                for (final chunk in chunks)
                  (
                    path: chunk['file_path'] as String,
                    length: Duration(
                      milliseconds: (chunk['duration_ms'] as int?) ?? 0,
                    ),
                  ),
              ])
            : const [];
        _processingStatus = _localNotes == null
            ? RecordingFeed.awaitingNotes
            : RecordingFeed.ready;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('RecordingDetail: load failed: $e');
      if (!mounted) return;
      setState(() {
        _error = ErrorMessages.from(e, action: 'open this recording');
        _isLoading = false;
      });
    }
  }

  /// Send this recording's audio and the prompt to the student's AI app.
  Future<void> _shareToAiApp() async {
    if (_isSharing) return;
    setState(() => _isSharing = true);

    try {
      final chunks = await _dao.getChunks(widget.recordingId);
      final paths = chunks
          .map((chunk) => chunk['file_path'] as String)
          .toList(growable: false);

      if (paths.isEmpty) {
        _showSnack('This recording has no audio left on the device.');
        return;
      }

      final prompt = AiShareService.buildPrompt(
        title: _title,
        subjectName: _subject?['name'] as String?,
        teacher: _subject?['teacher'] as String?,
        isLab: _subject?['isLab'] == true,
        recordingDate: _recordedAt,
        duration: _duration,
        // Tells the AI what it is listening to and what to write back in.
        language: await TranscriptionLanguage.load(),
      );

      _sayIfNotAllSent(
        await AiShareService.shareToAiApp(
          recordingId: widget.recordingId,
          audioPaths: paths,
          prompt: prompt,
          subjectLabel: _title,
        ),
      );
    } catch (e) {
      _showSnack(ErrorMessages.from(e, action: 'share this recording'));
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  void _sayIfNotAllSent(AiShareResult result) {
    switch (result) {
      case AiShareResult.noAudio:
        _showSnack('The audio of this lecture is not on this phone any more.');
      case AiShareResult.sentInPart:
        _showSnack(
          'Only the first part of the audio could be sent. Restart the phone '
          'and share it again, or the end of the lecture will be missing from '
          'the notes.',
        );
      case AiShareResult.sent || AiShareResult.cancelled:
        break;
    }
  }

  void _keepProgress() => unawaited(
    PartsProgress.save(
      widget.recordingId,
      sent: _sharedParts,
      pasted: _pastedParts,
    ),
  );

  /// Share one part of a long lecture, with a prompt saying which part it is.
  Future<bool> _sharePart(LecturePart part) async {
    try {
      final result = await AiShareService.shareToAiApp(
        recordingId: widget.recordingId,
        audioPaths: part.chunkPaths,
        prompt: AiShareService.buildPrompt(
          title: _title,
          subjectName: _subject?['name'] as String?,
          teacher: _subject?['teacher'] as String?,
          isLab: _subject?['isLab'] == true,
          recordingDate: _recordedAt,
          duration: _duration,
          part: part,
          language: await TranscriptionLanguage.load(),
        ),
        subjectLabel: '$_title · ${part.label}',
      );
      _sayIfNotAllSent(result);
      if (result.wentOut) {
        // The first part leaving is the start of the flow; the rest are
        // progress through it.
        if (_sharedParts.isEmpty) {
          unawaited(
            Telemetry.i.record(Ev.shareStarted, {
              'parts': _parts.length,
              'minutes': _duration?.inMinutes ?? 0,
            }),
          );
        }
        unawaited(
          Telemetry.i.record(Ev.sharePartCompleted, {
            'index': part.index,
            'parts': _parts.length,
          }),
        );
        _sentThisVisit = true;
        if (mounted) setState(() => _sharedParts.add(part.index));
        _keepProgress();
      }
      return result.wentOut;
    } catch (e) {
      _showSnack(ErrorMessages.from(e, action: 'share this part'));
      return false;
    }
  }

  void _openParts() {
    LecturePartsSheet.show(
      context,
      parts: _parts,
      shared: _sharedParts,
      pasted: _pastedParts,
      onShare: _sharePart,
      onPaste: (part) async {
        final done = await _pasteNotesFromClipboard(
          // Going back to a part that is in already means the reply is better
          // this time. Any other part is the next piece of the lecture.
          suggestAdding: !_pastedParts.contains(part.index),
        );
        if (done == null) return false;
        if (mounted) {
          setState(() {
            // Replacing all the notes with one part leaves only that part.
            if (done == PasteChoice.replace) _pastedParts.clear();
            _pastedParts.add(part.index);
          });
        }
        _keepProgress();
        return true;
      },
    );
  }

  /// What happened when notes finally landed.
  ///
  /// [Ev.timeToNotes] is the headline: a recording is worth nothing until it
  /// is notes, and the hours in between are the part of the product that can
  /// actually be improved. It is only recorded the first time, so redoing a
  /// lecture does not restart the clock.
  Future<void> _recordNotesSaved({
    required ParsedNotes parsed,
    required int chars,
    required bool addedToExisting,
  }) async {
    await Telemetry.i.record(Ev.notesPasted, {
      'chars': chars,
      'structured': parsed.isStructured,
      'has_transcript': parsed.hasTranscript,
      'added_to_existing': addedToExisting,
      'parts': _parts.length,
    });

    if (_notesExistedBefore) return;
    _notesExistedBefore = true;

    // Without a recording time there is no gap to measure, and a guess would
    // quietly skew the one number this is all for.
    final recordedAt = _recordedAt;
    if (recordedAt == null) return;
    final seconds = DateTime.now().difference(recordedAt).inSeconds;
    if (seconds <= 0) return;

    await Telemetry.i.record(Ev.timeToNotes, {
      'seconds': seconds,
      'lecture_minutes': _duration?.inMinutes ?? 0,
      'parts': _parts.length,
    });
  }

  /// Shared it to the AI, never pasted anything back, and left.
  ///
  /// Recorded on the way out rather than at a tap, because giving up does not
  /// have a button. Only counted when this visit did the sharing, so coming
  /// back to a half-finished lecture is not reported as a fresh failure.
  void _recordShareAbandonedIfSo() {
    if (!_sentThisVisit) return;
    if (_pastedParts.isNotEmpty) return;
    if (_localNotes != null) return;
    unawaited(
      Telemetry.i.record(Ev.shareAbandoned, {
        'at_part': _sharedParts.length,
        'parts': _parts.length,
        'minutes': _duration?.inMinutes ?? 0,
      }),
    );
  }

  /// Take the AI's reply off the clipboard and turn it into this recording's
  /// notes. Says what was done with it, or null when nothing was.
  ///
  /// A lecture that has notes already is never guessed about. The student is
  /// asked whether this is more of them or a better version, with
  /// [suggestAdding] saying which is likelier.
  Future<PasteChoice?> _pasteNotesFromClipboard({
    bool suggestAdding = false,
  }) async {
    if (_pasting) return null;
    _pasting = true;
    try {
      return await _paste(suggestAdding: suggestAdding);
    } finally {
      _pasting = false;
    }
  }

  Future<PasteChoice?> _paste({required bool suggestAdding}) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    // Nothing is done yet, whatever boxes the AI ticked.
    final text = NotesParser.untickAll(data?.text?.trim() ?? '');

    if (text.isEmpty) {
      unawaited(
        Telemetry.i.record(Ev.notesParseFailed, {'reason': 'clipboard_empty'}),
      );
      _showSnack('Copy your AI\'s reply first, then tap Paste notes.');
      return null;
    }
    if (text.length < 40) {
      unawaited(
        Telemetry.i.record(Ev.notesParseFailed, {
          'reason': 'too_short',
          'chars': text.length,
        }),
      );
      _showSnack('That looks too short to be a set of notes.');
      return null;
    }

    final existing = _summaryContent;
    final transcriptBefore = _transcriptContent;
    final parsed = NotesParser.parse(text);

    if (!mounted) return null;
    // Show what is about to be saved first. A stray tap used to overwrite a
    // lecture's notes with whatever happened to be on the clipboard.
    final choice = await PasteNotesSheet.show(
      context,
      notes: parsed,
      markdownStyle: _markdownStyleSheet(context),
      hasNotes: existing != null,
      suggestAdding: suggestAdding,
    );
    if (choice == null || !mounted) return null;
    final adding = choice == PasteChoice.add && existing != null;
    final combined = adding ? '$existing\n\n$text' : text;

    try {
      final merged = NotesParser.parse(combined);
      await _dao.saveNotes(
        id: widget.recordingId,
        notesMarkdown: combined,
        transcriptMarkdown: merged.transcript,
      );

      if (!mounted) return choice;
      setState(() {
        _localNotes = merged;
        _summaryContent = combined;
        if (merged.hasTranscript) _transcriptContent = merged.transcript;
        // Built from the old notes; the next search rebuilds it.
        _searchIndex = null;
        _processingStatus = RecordingFeed.ready;
        _error = null;
      });

      unawaited(
        _recordNotesSaved(
          parsed: parsed,
          chars: text.length,
          addedToExisting: adding,
        ),
      );

      if (choice == PasteChoice.replace && existing != null) {
        _offerUndo(notes: existing, transcript: transcriptBefore);
      } else {
        _showSnack(
          !parsed.isStructured
              ? 'Notes saved, though they did not follow the expected format.'
              : adding
              ? 'Added to this lecture\'s notes.'
              : 'Notes saved.',
        );
      }
      return choice;
    } catch (e) {
      _showSnack(ErrorMessages.from(e, action: 'save these notes'));
      return null;
    }
  }

  /// The notes that were just replaced, one tap away for a while.
  ///
  /// They exist nowhere else. A student who pastes Tuesday's reply into
  /// Monday's lecture sees it the moment it is done, not before.
  void _offerUndo({required String notes, required String? transcript}) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('Notes replaced.'),
          duration: const Duration(seconds: 12),
          // A message with a button stays up until it is answered unless told
          // otherwise, and this one lies over the audio player.
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _putBack(notes: notes, transcript: transcript),
          ),
        ),
      );
  }

  Future<void> _putBack({required String notes, String? transcript}) async {
    try {
      await _dao.saveNotes(
        id: widget.recordingId,
        notesMarkdown: notes,
        transcriptMarkdown: transcript,
      );
      if (!mounted) return;
      setState(() {
        _summaryContent = notes;
        _localNotes = NotesParser.parse(notes);
        _transcriptContent = transcript;
        _searchIndex = null;
      });
      _showSnack('The notes you had are back.');
    } catch (e) {
      _showSnack(ErrorMessages.from(e, action: 'bring the notes back'));
    }
  }

  /// Tick or untick a task, rewriting the stored markdown so the change
  /// survives a restart and flows through to PDF export.
  Future<void> _toggleTask(NoteTask task) async {
    final current = _summaryContent;
    if (current == null) return;

    final updated = NotesParser.toggleTask(current, task);
    if (updated == current) return;

    setState(() {
      _summaryContent = updated;
      _localNotes = NotesParser.parse(updated);
    });

    try {
      await _dao.updateNotesMarkdown(
        id: widget.recordingId,
        notesMarkdown: updated,
      );
    } catch (e) {
      debugPrint('RecordingDetail: failed to persist task toggle: $e');
      if (!mounted) return;
      // A tick that is only on the screen comes undone by itself later, and
      // then nothing the app says is done can be believed.
      setState(() {
        _summaryContent = current;
        _localNotes = NotesParser.parse(current);
      });
      _showSnack(ErrorMessages.from(e, action: 'save that tick'));
    }
  }

  @override
  void dispose() {
    _recordShareAbandonedIfSo();
    _tabController.dispose();
    _searchController.dispose();
    _guideProgress.dispose();
    super.dispose();
  }

  void _openSearch() {
    final text = _searchText;
    if (text == null) return;

    final index = _searchIndex ??= TranscriptSearchIndex(text);
    setState(() {
      _isSearching = true;
      _paragraphKeys = List.generate(
        index.paragraphs.length,
        (_) => GlobalKey(),
      );
    });
    _tabController.animateTo(1); // Study guide tab
  }

  void _closeSearch() {
    _searchController.clear();
    setState(() {
      _isSearching = false;
      _matches = const [];
      _currentMatch = 0;
    });
  }

  void _onSearchChanged(String query) {
    setState(() {
      _matches = _searchIndex?.findMatches(query) ?? const [];
      _currentMatch = 0;
    });
    _scrollToCurrentMatch();
  }

  /// Move to the next (+1) or previous (-1) match, wrapping around.
  void _jumpToMatch(int delta) {
    if (_matches.isEmpty) return;
    setState(() {
      _currentMatch = (_currentMatch + delta) % _matches.length;
    });
    _scrollToCurrentMatch();
  }

  void _scrollToCurrentMatch() {
    if (_matches.isEmpty) return;
    final key = _paragraphKeys[_matches[_currentMatch].paragraph];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = key.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.3,
        duration: const Duration(milliseconds: 250),
      );
    });
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      autofocus: true,
      textInputAction: TextInputAction.search,
      onChanged: _onSearchChanged,
      onSubmitted: (_) => _jumpToMatch(1),
      style: Theme.of(context).textTheme.bodyLarge,
      decoration: const InputDecoration(
        hintText: 'Search the study guide',
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        filled: false,
      ),
    );
  }

  List<Widget> _buildSearchActions() {
    final hasQuery = _searchController.text.trim().isNotEmpty;
    return [
      if (hasQuery)
        Center(
          child: Text(
            _matches.isEmpty
                ? 'No matches'
                : '${_currentMatch + 1} of ${_matches.length}',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondaryDark),
          ),
        ),
      IconButton(
        icon: const Icon(Icons.keyboard_arrow_up_rounded),
        tooltip: 'Previous match',
        onPressed: _matches.isEmpty ? null : () => _jumpToMatch(-1),
      ),
      IconButton(
        icon: const Icon(Icons.keyboard_arrow_down_rounded),
        tooltip: 'Next match',
        onPressed: _matches.isEmpty ? null : () => _jumpToMatch(1),
      ),
      IconButton(
        icon: const Icon(Icons.close_rounded),
        tooltip: 'Close search',
        onPressed: _closeSearch,
      ),
    ];
  }

  void _onMenuAction(_DetailAction action) {
    switch (action) {
      case _DetailAction.rename:
        _renameRecording();
      case _DetailAction.move:
        _moveRecording();
      case _DetailAction.copy:
        Clipboard.setData(
          ClipboardData(text: _summaryContent ?? _transcriptContent ?? ''),
        );
        _showSnack('Notes copied to clipboard');
      case _DetailAction.shareInParts:
        _openParts();
      case _DetailAction.shareToAi:
        _shareToAiApp();
      case _DetailAction.pasteNotes:
        _pasteNotesFromClipboard();
      case _DetailAction.shareWithClass:
        _shareWithClass();
      case _DetailAction.delete:
        _deleteRecording();
    }
  }

  /// The class subject this lecture belongs to, if the class has one.
  EnrolledSubject? get _classSubject => const LecturePostsRepo().subjectFor(
    _subject?['name'] as String?,
    classSubjectId: _subject?['classSubjectId'] as String?,
  );

  /// Send this lecture's notes to everyone who takes the subject.
  ///
  /// Notes only — never the recording. Audio is hundreds of megabytes, and
  /// passing a teacher's actual voice around is a different question from
  /// sharing the notes somebody made from it.
  Future<void> _shareWithClass() async {
    final notes = _summaryContent;
    final subject = _classSubject;
    if (notes == null || subject == null || _posting) return;
    setState(() => _posting = true);
    try {
      await _post(notes, subject);
    } on ClassError catch (e) {
      _showSnack(e.message);
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  Future<void> _post(String notes, EnrolledSubject subject) async {
    const repo = LecturePostsRepo();
    final when = _recordedAt ?? DateTime.now();

    // Asked before anything is written, and before the confirmation, so the
    // answer to "has somebody already done this?" arrives while it can still
    // save an evening rather than after one.
    final posted = await repo.postedOn(subjectId: subject.subjectId, day: when);
    if (!mounted) return;
    final (:same, :unsure) = LecturePostsRepo.sameClass(
      posted,
      slots: subject.slots,
      at: when,
    );

    // The one this would replace, if it turns out to be the same class.
    var there = same;
    if (there == null && unsure != null) {
      // The subject meets twice today and the other lecture does not say
      // which of the two it was. Only somebody who was there can.
      final sameOne = await _ask(
        title: 'Is it the same class?',
        body:
            '${unsure.authorIsMe ? 'You' : unsure.author} already shared a '
            '${subject.name} lecture for this day, "${unsure.title}". This '
            'subject meets more than once that day.',
        no: 'A different class',
        yes: 'The same one',
      );
      if (sameOne == null) return;
      if (sameOne) there = unsure;
    }
    if (!mounted) return;

    if (there != null && !there.authorIsMe) {
      final anyway = await _ask(
        title: 'Your class has this one',
        body:
            '${there.author} shared "${there.title}" for ${subject.name} on '
            'this day, so there is nothing you need to do. Share yours as well '
            'only if it is a different lecture, or theirs is missing a lot.',
        no: 'Share mine too',
        yes: 'Leave it',
      );
      if (anyway != false) return;
      there = null;
    } else {
      final go = await _ask(
        title: there != null ? 'Replace your notes?' : 'Share these notes?',
        body: there != null
            ? 'Everyone who takes ${subject.name} will see this version '
                  'instead of the one you shared before.'
            : 'Everyone who takes ${subject.name} gets these notes, with your '
                  'name on them. The assignments and quizzes in them turn up '
                  'in their app.\n\nOnly the notes go. Not the recording, and '
                  'not the word-for-word transcript.',
        no: 'Cancel',
        yes: there != null ? 'Replace' : 'Share',
      );
      if (go != true) return;
    }

    await repo.publish(
      subjectId: subject.subjectId,
      recordedAt: when,
      title: _title,
      notesMarkdown: notes,
      hasTranscript: (_transcriptContent ?? '').trim().isNotEmpty,
      minutes: _duration?.inMinutes,
      replace: there,
    );
    Feel.done();
    _showSnack('Sent to everyone taking ${subject.name}');
  }

  /// One question with two answers. Null when they tapped outside it, which
  /// is neither.
  Future<bool?> _ask({
    required String title,
    required String body,
    required String no,
    required String yes,
  }) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(title),
      content: Text(body, style: const TextStyle(fontSize: 14, height: 1.5)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(no),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(yes),
        ),
      ],
    ),
  );

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _renameRecording() async {
    final newTitle = await showDialog<String>(
      context: context,
      builder: (_) => _RenameRecordingDialog(initialTitle: _title),
    );

    if (newTitle == null || newTitle.isEmpty || newTitle == _title) return;

    try {
      await _dao.updateRecordingDetails(
        id: widget.recordingId,
        title: newTitle,
      );
      if (!mounted) return;
      setState(() => _title = newTitle);
      _showSnack('Recording renamed');
    } catch (e) {
      _showSnack(ErrorMessages.from(e, action: 'rename the recording'));
    }
  }

  Future<void> _moveRecording() async {
    final currentSubjectId = _subject?['id'] as String?;

    final target = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: AppColors.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: FutureBuilder<List<Map<String, dynamic>>>(
          // Past semesters too, after this one's: a lecture filed in the
          // wrong course last term is still worth moving.
          future: _subjectDao.listSubjects(past: true),
          builder: (ctx, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(AppSpacing.xxl),
                child: Center(
                  child: CircularProgressIndicator(color: AppColors.primary),
                ),
              );
            }
            if (snapshot.hasError) {
              return const Padding(
                padding: EdgeInsets.all(AppSpacing.xxl),
                child: Text(
                  'Could not load subjects',
                  textAlign: TextAlign.center,
                ),
              );
            }

            final subjects = [
              ...snapshot.data!.where((s) => s['endedAs'] == null),
              ...snapshot.data!.where((s) => s['endedAs'] != null),
            ];
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.base),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xl,
                    0,
                    AppSpacing.xl,
                    AppSpacing.sm,
                  ),
                  child: Text(
                    'Move to…',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                for (final subject in subjects)
                  ListTile(
                    leading: Icon(
                      Icons.folder_rounded,
                      color: _parseColor(subject['color'] as String?),
                    ),
                    title: Text(subject['name'] as String? ?? 'Untitled'),
                    subtitle: subject['endedAs'] == null
                        ? null
                        : Text(subject['endedAs'] as String),
                    trailing: subject['id'] == currentSubjectId
                        ? const Icon(
                            Icons.check_rounded,
                            color: AppColors.primary,
                          )
                        : null,
                    enabled: subject['id'] != currentSubjectId,
                    onTap: () => Navigator.of(ctx).pop(subject),
                  ),
              ],
            );
          },
        ),
      ),
    );

    if (target == null) return;

    try {
      await _dao.updateRecordingDetails(
        id: widget.recordingId,
        subjectId: target['id'] as String,
      );
      if (!mounted) return;
      setState(() => _subject = target);
      _showSnack('Moved to ${target['name']}');
    } catch (e) {
      _showSnack(ErrorMessages.from(e, action: 'move the recording'));
    }
  }

  Future<void> _deleteRecording() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.darkSurface,
        title: Text(
          _fromClass ? 'Remove this lecture?' : 'Delete this lecture?',
        ),
        content: Text(
          _fromClass
              ? 'These notes came from your class. They come off this phone '
                    'and do not arrive again.'
              // This device holds the only copy there is.
              : 'The audio, photos and notes are only on this phone, so this '
                    'cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await _deleter.delete(widget.recordingId);
      if (!mounted) return;
      _leave();
      messenger
        ..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Lecture deleted')));
    } catch (e) {
      _showSnack(ErrorMessages.from(e, action: 'delete the recording'));
    }
  }

  /// Back to wherever this was opened from. Opened from a notification with
  /// the app closed, that is nowhere, and going back to it is a black screen.
  void _leave() =>
      context.canPop() ? context.pop() : context.go(AppRoutes.home);

  static Color _parseColor(String? hex) {
    try {
      return Color(int.parse((hex ?? '#6366F1').replaceFirst('#', '0xFF')));
    } catch (_) {
      return AppColors.primary;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Back out of the search first, then out of the lecture.
    canPop: !_isSearching,
    onPopInvokedWithResult: (left, _) {
      if (!left) _closeSearch();
    },
    child: _buildPage(context),
  );

  Widget _buildPage(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        // Always offer a way out. Arriving from a notification tap on a cold
        // start leaves nothing to pop, which previously stranded the user here.
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          tooltip: _isSearching ? 'Close search' : 'Back',
          onPressed: _isSearching ? _closeSearch : _leave,
        ),
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        // The title lives in the header below, big; the bar stays for actions.
        title: _isSearching ? _buildSearchField() : null,
        actions: _isSearching
            ? _buildSearchActions()
            : _missing || _isLoading
            ? null
            : [
                if (_processingStatus == RecordingFeed.ready &&
                    _searchText != null)
                  IconButton(
                    icon: const Icon(Icons.search_rounded),
                    tooltip: 'Search the study guide',
                    onPressed: _openSearch,
                  ),
                if (_processingStatus == RecordingFeed.ready &&
                    _summaryContent != null)
                  IconButton(
                    icon: const Icon(Icons.download_rounded),
                    tooltip: 'Download PDF',
                    onPressed: _exportPdf,
                  ),
                PopupMenuButton<_DetailAction>(
                  tooltip: 'More',
                  onSelected: _onMenuAction,
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: _DetailAction.rename,
                      child: ListTile(
                        leading: Icon(Icons.edit_outlined),
                        title: Text('Rename'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: _DetailAction.move,
                      child: ListTile(
                        leading: Icon(Icons.drive_file_move_outline),
                        title: Text('Move to…'),
                      ),
                    ),
                    // Only once there are notes worth reading, and only for
                    // a subject the class actually shares. Not for what the
                    // class sent in the first place.
                    if (_summaryContent != null &&
                        _classSubject != null &&
                        !_fromClass)
                      PopupMenuItem(
                        enabled: !_posting,
                        value: _DetailAction.shareWithClass,
                        child: const ListTile(
                          leading: Icon(Icons.groups_rounded),
                          title: Text('Share with class'),
                        ),
                      ),
                    if (_processingStatus == RecordingFeed.ready &&
                        (_summaryContent != null || _transcriptContent != null))
                      const PopupMenuItem(
                        value: _DetailAction.copy,
                        child: ListTile(
                          leading: Icon(Icons.copy_rounded),
                          title: Text('Copy notes'),
                        ),
                      ),
                    if (_hasAudio)
                      PopupMenuItem(
                        value: _parts.length > 1
                            ? _DetailAction.shareInParts
                            : _DetailAction.shareToAi,
                        child: ListTile(
                          leading: const Icon(Icons.ios_share_rounded),
                          title: Text(
                            _parts.length > 1
                                ? 'Share audio in parts'
                                : 'Share audio to your AI',
                          ),
                        ),
                      ),
                    const PopupMenuItem(
                      value: _DetailAction.pasteNotes,
                      child: ListTile(
                        leading: Icon(Icons.content_paste_rounded),
                        title: Text('Paste notes'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: _DetailAction.delete,
                      child: ListTile(
                        leading: Icon(
                          Icons.delete_outline_rounded,
                          color: AppColors.error,
                        ),
                        title: Text(
                          'Delete',
                          style: TextStyle(color: AppColors.error),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
      ),
      body: _buildBody(),
      // Plays the audio kept on this device, on every tab and state
      bottomNavigationBar: RecordingAudioPlayerBar(
        recordingId: widget.recordingId,
        jump: _jump,
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      // The lecture's own shape: header, tabs, then its cards.
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: const [
          Skeleton(height: 132, radius: 24),
          SizedBox(height: 14),
          Skeleton(height: 46, radius: 100),
          SizedBox(height: 14),
          Skeleton(height: 120, radius: 22),
          SizedBox(height: 14),
          Skeleton(height: 160, radius: 22),
        ],
      );
    }

    if (_error != null) {
      return _buildProblem(
        icon: Icons.error_outline_rounded,
        title: 'Could not open this lecture',
        body: _error!,
        action: 'Try again',
        onAction: () {
          setState(() {
            _isLoading = true;
            _error = null;
          });
          _load();
        },
      );
    }

    if (_missing) {
      return _buildProblem(
        icon: Icons.delete_outline_rounded,
        title: 'This lecture is not on this phone',
        body: 'It was deleted, or it was never saved here.',
        action: 'Go back',
        onAction: _leave,
      );
    }

    if (_processingStatus == RecordingFeed.ready) {
      return Column(
        children: [
          // Searching needs the room; the header comes back after.
          if (!_isSearching) _buildHeader(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: _buildTabs(),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [_buildSummaryView(), _buildStudyGuideView()],
            ),
          ),
        ],
      );
    }

    return _buildAwaitingPasteView();
  }

  /// Subject, title and when, in the subject's colour. Tap the title to
  /// rename it.
  Widget _buildHeader() {
    final color = AppColors.fromHex(_subject?['color'] as String?);
    final ink = Color.lerp(color, Colors.black, 0.35)!;
    final recordedAt = _recordedAt;
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final duration = _duration;

    Widget chip(IconData icon, String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: ink),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
        ],
      ),
    );

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The block that was on the lecture's card in the list.
              Hero(
                tag: 'lecture-date-${widget.recordingId}',
                child: RecordingDateBlock(
                  date: recordedAt,
                  color: color,
                  width: 62,
                  height: 68,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_subject != null)
                      Text(
                        (_subject!['name'] as String? ?? '').toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.9,
                          color: ink,
                        ),
                      ),
                    const SizedBox(height: 4),
                    GestureDetector(
                      onTap: _renameRecording,
                      child: Text(
                        _title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 21,
                          height: 1.2,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.5,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (recordedAt != null)
                chip(Icons.event_rounded, days[recordedAt.weekday - 1]),
              if (duration != null)
                chip(Icons.timer_outlined, formatRecordingDuration(duration)),
              if (_sharedBy != null)
                chip(Icons.person_outline_rounded, 'From $_sharedBy'),
              if (_localNotes?.assignments.isNotEmpty ?? false)
                chip(
                  Icons.assignment_rounded,
                  '${_localNotes!.assignments.length} '
                  'assignment${_localNotes!.assignments.length == 1 ? '' : 's'}',
                ),
              if (_localNotes?.quizzes.isNotEmpty ?? false)
                chip(
                  Icons.quiz_rounded,
                  '${_localNotes!.quizzes.length} '
                  'quiz${_localNotes!.quizzes.length == 1 ? '' : 'zes'}',
                ),
              if (_photos.isNotEmpty)
                GestureDetector(
                  onTap: () => LecturePhotosScreen.open(context, _photos),
                  child: chip(
                    Icons.photo_library_rounded,
                    '${_photos.length} '
                    '${_photos.length == 1 ? 'photo' : 'photos'}',
                  ),
                ),
              // Ticking this is what clears the lecture from the study
              // reminder, so it sits with the other facts about the lecture
              // rather than being buried in a menu.
              GestureDetector(
                onTap: _toggleStudied,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _studied
                        ? AppColors.success
                        : AppColors.surfaceMuted,
                    borderRadius: BorderRadius.circular(100),
                    border: Border.all(
                      color: _studied ? AppColors.success : AppColors.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _studied
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        size: 13,
                        color: _studied
                            ? AppColors.textOnPrimary
                            : AppColors.textSecondary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _studied ? 'Studied' : 'Mark studied',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: _studied
                              ? AppColors.textOnPrimary
                              : AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // The quickest way to a PDF, where the eye already is.
              if (_summaryContent != null)
                GestureDetector(
                  onTap: _exportPdf,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.download_rounded,
                          size: 13,
                          color: AppColors.textOnPrimary,
                        ),
                        SizedBox(width: 5),
                        Text(
                          'PDF',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textOnPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _exportPdf() {
    final summary = _summaryContent;
    if (summary == null) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ExportOptionsSheet(
        title: _title,
        subjectName: _subject?['name'] as String?,
        recordingDate: _recordedAt,
        duration: _duration,
        summaryContent: summary,
      ),
    );
  }

  /// Notes | Study guide, as the same dark pill switch the Tasks tab uses.
  Widget _buildTabs() {
    return Container(
      height: 46,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(100),
      ),
      child: TabBar(
        controller: _tabController,
        indicator: BoxDecoration(
          color: AppColors.navBar,
          borderRadius: BorderRadius.circular(100),
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        labelColor: AppColors.textOnPrimary,
        unselectedLabelColor: AppColors.textSecondary,
        labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
        splashBorderRadius: BorderRadius.circular(100),
        tabs: const [
          Tab(text: 'Notes'),
          Tab(text: 'Study guide'),
        ],
      ),
    );
  }

  /// Shown for a recording with no notes yet. Walks through the round trip in
  /// the order you actually do it.
  Widget _buildAwaitingPasteView() {
    final long = _duration != null && _duration! > _freeTierAudioLimit;

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _buildHeader(),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Container(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
            decoration: BoxDecoration(
              color: AppColors.tintCoral,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: const BoxDecoration(
                        color: AppColors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.auto_awesome_rounded,
                        color: AppColors.textOnPrimary,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Make notes with your AI',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                              color: AppColors.inkCoral,
                            ),
                          ),
                          Text(
                            'Stays on your phone until you share it',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.inkCoral,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (!_hasAudio)
                  const Padding(
                    padding: EdgeInsets.only(bottom: AppSpacing.md),
                    child: Text(
                      'The audio of this lecture is not on this phone. If you '
                      'have notes for it, copy them and paste them here.',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.inkCoral,
                      ),
                    ),
                  )
                else ...[
                  _StepRow(
                    number: '1',
                    text: _parts.length > 1
                        ? 'Share part 1 — the instructions go with it. A long '
                              'lecture goes over in parts, or the AI skims it.'
                        : 'Share the audio — the instructions go with it.',
                  ),
                  _StepRow(
                    number: '2',
                    text:
                        'In a NEW chat, pick '
                        '${AiShareService.audioCapableApps.join(', ')}, '
                        'wait for the upload, then send.',
                  ),
                  _StepRow(
                    number: '3',
                    text: _parts.length > 1
                        ? 'Copy the whole reply, paste it back, then do the '
                              'next part.'
                        : 'Copy the whole reply and tap Paste notes.',
                  ),
                  const SizedBox(height: 8),
                  if (_parts.length > 1)
                    PrimaryPillButton(
                      label: 'Share in ${_parts.length} parts',
                      icon: Icons.ios_share_rounded,
                      onPressed: _openParts,
                    )
                  else
                    PrimaryPillButton(
                      label: _isSharing
                          ? 'Preparing audio…'
                          : 'Share audio to your AI',
                      icon: Icons.ios_share_rounded,
                      onPressed: _isSharing ? null : _shareToAiApp,
                    ),
                  const SizedBox(height: 10),
                ],
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: OutlinedButton.icon(
                    onPressed: _pasteNotesFromClipboard,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      backgroundColor: AppColors.surface,
                      side: const BorderSide(color: AppColors.primary),
                      shape: const StadiumBorder(),
                      textStyle: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    icon: const Icon(Icons.content_paste_rounded),
                    label: const Text('Paste notes'),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_hasAudio)
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 14, 28, 0),
            child: Text(
              long
                  // A free Gemini account caps audio at 10 minutes. Without
                  // this the rejection looks like a bug in this app.
                  ? 'This one is ${_duration!.inMinutes} minutes. Gemini takes '
                        '${_freeTierAudioLimit.inMinutes} minutes of audio on a '
                        'free account — 3 hours on a paid plan. ChatGPT can\'t '
                        'take audio at all.'
                  : 'ChatGPT can\'t take audio, so it won\'t appear in the '
                        'share sheet.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: long ? AppColors.warning : AppColors.textMuted,
              ),
            ),
          ),
      ],
    );
  }

  /// Audio a free Gemini account will accept in one go.
  static const Duration _freeTierAudioLimit = Duration(minutes: 10);

  Widget _buildSummaryView() {
    if (_summaryContent == null || _summaryContent!.isEmpty) {
      return const Center(child: Text('Summary not available'));
    }

    // Notes that follow the expected shape get real UI — tickable tasks and a
    // deadlines section. Anything else falls back to plain markdown inside
    // StructuredNotesView, so nothing is ever hidden.
    final parsed = _localNotes ?? NotesParser.parse(_summaryContent!);

    return StructuredNotesView(
      notes: parsed,
      markdownStyle: _markdownStyleSheet(context),
      onToggleTask: _toggleTask,
      onOpenStudyGuide: () => _tabController.animateTo(1),
      onPlayAt: _jump.playFrom,
    );
  }

  Widget _buildStudyGuideView() {
    final guide = _studyGuide;
    final transcript = _transcriptContent;

    if (guide == null && (transcript == null || transcript.isEmpty)) {
      // Notes made before study guides existed, or an AI that skipped it.
      return ListView(
        padding: const EdgeInsets.fromLTRB(28, 40, 28, 24),
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.tintCoral,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.menu_book_rounded,
              size: 30,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'No study guide yet',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _hasAudio
                ? 'Your AI left it out of its reply. Share the audio again and '
                      'paste the new reply to get everything that was taught, '
                      'topic by topic.'
                : 'These notes came without one. Everything there is, is under '
                      'Notes.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.5,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 20),
          if (_hasAudio) ...[
            PrimaryPillButton(
              label: _parts.length > 1
                  ? 'Share in ${_parts.length} parts'
                  : _isSharing
                  ? 'Preparing audio…'
                  : 'Share audio to your AI',
              icon: Icons.ios_share_rounded,
              onPressed: _parts.length > 1
                  ? _openParts
                  : _isSharing
                  ? null
                  : _shareToAiApp,
            ),
            const SizedBox(height: 10),
          ],
          SizedBox(
            height: 52,
            child: OutlinedButton.icon(
              onPressed: () => _pasteNotesFromClipboard(),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primary,
                side: const BorderSide(color: AppColors.primary),
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.content_paste_rounded),
              label: const Text('Paste the new reply'),
            ),
          ),
        ],
      );
    }

    final topics = guide == null ? 0 : StructuredNotesView.topicCount(guide);
    return Column(
      children: [
        // Length, as a quiet line above the text.
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Row(
            children: [
              const Icon(
                Icons.menu_book_rounded,
                size: 15,
                color: AppColors.textMuted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  [
                    if (guide == null) 'Transcript',
                    if (topics > 0) '$topics topics',
                    '$_wordCount words',
                    '${(_wordCount / 200).ceil()} min read',
                  ].join(' · '),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
        // A hairline that fills as you read: a long guide otherwise gives
        // no sense of how much is left.
        ValueListenableBuilder<double>(
          valueListenable: _guideProgress,
          builder: (context, value, _) => Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(100),
              child: LinearProgressIndicator(
                value: value,
                minHeight: 3,
                backgroundColor: AppColors.surfaceMuted,
                valueColor: const AlwaysStoppedAnimation(AppColors.primary),
              ),
            ),
          ),
        ),
        Expanded(
          child: _isSearching && _searchController.text.trim().isNotEmpty
              ? SearchableTranscriptView(
                  index: _searchIndex!,
                  matches: _matches,
                  currentMatch: _currentMatch,
                  paragraphKeys: _paragraphKeys,
                )
              : NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    final m = notification.metrics;
                    if (m.maxScrollExtent > 0) {
                      _guideProgress.value = (m.pixels / m.maxScrollExtent)
                          .clamp(0.0, 1.0);
                    }
                    return false;
                  },
                  child: Markdown(
                    data: guide ?? transcript!,
                    padding: const EdgeInsets.fromLTRB(22, 4, 22, 32),
                    styleSheet: StructuredNotesView.studyGuideStyle(
                      _markdownStyleSheet(context),
                    ),
                    selectable: true,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildProblem({
    required IconData icon,
    required String title,
    required String body,
    required String action,
    required VoidCallback onAction,
  }) => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 48, color: AppColors.textMuted),
          const SizedBox(height: AppSpacing.base),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            body,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.xl),
          OutlinedButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    ),
  );

  // ─── Helpers ─────────────────────────────────────────────────

  MarkdownStyleSheet _markdownStyleSheet(BuildContext context) {
    return MarkdownStyleSheet(
      h1: Theme.of(context).textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimaryDark,
      ),
      h2: Theme.of(context).textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: AppColors.primary,
      ),
      h3: Theme.of(context).textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimaryDark,
      ),
      p: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: AppColors.textPrimaryDark,
        height: 1.6,
      ),
      listBullet: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(color: AppColors.textSecondaryDark),
      code: Theme.of(context).textTheme.bodySmall?.copyWith(
        fontFamily: 'monospace',
        backgroundColor: AppColors.darkSurfaceLight,
        color: AppColors.accent,
      ),
      blockquote: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: AppColors.textSecondaryDark,
        fontStyle: FontStyle.italic,
      ),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: AppColors.primary.withValues(alpha: 0.5),
            width: 3,
          ),
        ),
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.darkBorder, width: 1)),
      ),
    );
  }
}

enum _DetailAction {
  rename,
  move,
  copy,
  shareToAi,
  shareInParts,
  pasteNotes,
  shareWithClass,
  delete,
}

/// Owns its controller so it's disposed only after the dialog's close
/// animation finishes, not while the TextField is still on screen.
class _RenameRecordingDialog extends StatefulWidget {
  final String initialTitle;

  const _RenameRecordingDialog({required this.initialTitle});

  @override
  State<_RenameRecordingDialog> createState() => _RenameRecordingDialogState();
}

class _RenameRecordingDialogState extends State<_RenameRecordingDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialTitle,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.darkSurface,
      title: const Text('Rename recording'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: AppConstants.maxRecordingTitleLength,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Recording title'),
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// One numbered step in the "make notes with your AI" walkthrough.
class _StepRow extends StatelessWidget {
  final String number;
  final String text;

  const _StepRow({required this.number, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.surface,
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: AppColors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                height: 1.45,
                fontWeight: FontWeight.w600,
                color: AppColors.inkCoral,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
