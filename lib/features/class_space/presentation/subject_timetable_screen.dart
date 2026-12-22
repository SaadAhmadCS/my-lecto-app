import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../data/class_admin_repo.dart';
import '../data/class_models.dart';
import '../data/class_server.dart';
import 'class_message.dart';

/// When and where this subject meets.
///
/// The highest-value screen in the whole class feature: a CR fills this in
/// once and forty students stop typing a timetable, start getting reminders
/// before each lecture, and get told when a room changes. It is also the most
/// tedious, so it is built to be fast — pick a day, pick a time, done, and
/// the week so far stays visible above.
class SubjectTimetableScreen extends StatefulWidget {
  const SubjectTimetableScreen({
    super.key,
    required this.subject,
    this.others = const [],
  });

  final ManagedSubject subject;

  /// The class's other subjects, to say when two of them want the same hour.
  final List<ManagedSubject> others;

  @override
  State<SubjectTimetableScreen> createState() => _SubjectTimetableScreenState();
}

class _SubjectTimetableScreenState extends State<SubjectTimetableScreen> {
  static const _repo = ClassAdminRepo();

  late List<ClassSlot> _slots = [...widget.subject.slots];
  bool _saving = false;
  bool _dirty = false;

  /// What else the class has at the same time, or null.
  ///
  /// Only said, never refused: half a section may take one course and half the
  /// other. But far more often it is a typing mistake, and it reaches fifty
  /// phones as two reminders for the same hour.
  String? _clash(ClassSlot slot) {
    for (final other in _slots) {
      if (!identical(other, slot) && other.clashesWith(slot)) {
        return 'Overlaps your other class at ${clockTime(other.startMinute)}';
      }
    }
    for (final subject in widget.others) {
      for (final other in subject.slots) {
        if (other.clashesWith(slot)) {
          return 'Same time as ${subject.name}, '
              '${clockTime(other.startMinute)}';
        }
      }
    }
    return null;
  }

  /// Add a class, or change the one at [index].
  Future<void> _editSlot([int? index]) async {
    Feel.select();
    final old = index == null ? null : _slots[index];
    final slot = await showModalBottomSheet<ClassSlot>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // Suggested from what is already there: a course that meets Monday at
      // half eight usually meets at half eight again, so the second entry is
      // a couple of taps rather than the same four.
      builder: (_) =>
          _SlotSheet(like: old ?? _slots.lastOrNull, changing: old != null),
    );
    if (slot == null || !mounted) return;
    setState(() {
      _slots = [
        for (final (i, s) in _slots.indexed)
          if (i != index) s,
      ];
      final there = _slots.any(
        (s) =>
            s.weekday == slot.weekday &&
            s.startMinute == slot.startMinute &&
            s.endMinute == slot.endMinute,
      );
      if (!there) _slots = [..._slots, slot]..sort(slotOrder);
      _dirty = true;
    });
  }

  void _removeSlot(int index) {
    Feel.tap();
    setState(() {
      _slots = [..._slots]..removeAt(index);
      _dirty = true;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _repo.setSlots(subjectId: widget.subject.id, slots: _slots);
      Feel.done();
      if (!mounted) return;
      setState(() => _dirty = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _slots.isEmpty
                ? 'Timetable cleared'
                : 'Saved. Everyone taking ${widget.subject.name} gets it',
          ),
        ),
      );
      Navigator.of(context).pop();
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _leave() async {
    final sure = await askFirst(
      context,
      title: 'Leave without saving?',
      body: 'The class keeps the timetable it had before.',
      yes: 'Leave',
      danger: true,
    );
    if (!sure || !mounted) return;
    setState(() => _dirty = false);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_dirty,
    onPopInvokedWithResult: (left, _) {
      if (!left && !_saving) _leave();
    },
    child: _page(context),
  );

  Widget _page(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    appBar: AppBar(title: Text(widget.subject.name)),
    floatingActionButton: _dirty
        ? FloatingActionButton.extended(
            onPressed: _saving ? null : _save,
            backgroundColor: AppColors.primary,
            icon: const Icon(Icons.check_rounded, color: Colors.white),
            label: Text(
              _saving ? 'Saving…' : 'Save',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          )
        : null,
    body: ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 90),
      children: [
        PageTitle(
          title: 'When it meets',
          subtitle: _slots.isEmpty
              ? 'This becomes everyone\'s timetable'
              : '${_slots.length} ${_slots.length == 1 ? 'class' : 'classes'} a week',
        ),
        const SizedBox(height: 18),

        if (_slots.isEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(19),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.event_available_rounded,
                  size: 32,
                  color: AppColors.textMuted,
                ),
                const SizedBox(height: 14),
                Text(
                  'Add each class in the week',
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  'Everyone who takes this subject gets these on their '
                  'timetable, with a reminder before each one starts. They '
                  'never type a timetable themselves.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.55,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          )
        else
          for (final (i, slot) in _slots.indexed)
            _SlotRow(
              slot: slot,
              clash: _clash(slot),
              onTap: () => _editSlot(i),
              onRemove: () => _removeSlot(i),
            ),

        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: _editSlot,
          icon: const Icon(Icons.add_rounded, size: 19),
          label: Text(_slots.isEmpty ? 'Add a class' : 'Add another'),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 15),
            side: const BorderSide(color: AppColors.border),
            foregroundColor: AppColors.textPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
          ),
        ),

        if (_dirty) ...[
          const SizedBox(height: 16),
          Text(
            'Not saved yet.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.inkCoral,
            ),
          ),
        ],
      ],
    ),
  );
}

/// One class in the week. Tapping it changes it.
class _SlotRow extends StatelessWidget {
  const _SlotRow({
    required this.slot,
    required this.clash,
    required this.onTap,
    required this.onRemove,
  });

  final ClassSlot slot;
  final String? clash;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 13, 6, 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: clash == null ? AppColors.border : AppColors.warning,
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 44,
                child: Text(
                  weekdayNames[slot.weekday],
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: AppColors.primary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${clockTime(slot.startMinute)} – '
                      '${clockTime(slot.endMinute)}',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (slot.room != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        slot.room!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                    if (clash != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        clash!,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                          color: AppColors.warning,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                onPressed: onRemove,
                icon: const Icon(
                  Icons.close_rounded,
                  size: 19,
                  color: AppColors.textMuted,
                ),
                tooltip: 'Remove this class',
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// One class in the week: which day, from when to when, and where.
class _SlotSheet extends StatefulWidget {
  const _SlotSheet({this.like, this.changing = false});

  /// The one being changed, or the last one added, used for the defaults.
  final ClassSlot? like;
  final bool changing;

  @override
  State<_SlotSheet> createState() => _SlotSheetState();
}

class _SlotSheetState extends State<_SlotSheet> {
  late int _weekday = widget.like?.weekday ?? 1;
  late int _start = widget.like?.startMinute ?? 8 * 60 + 30;
  late int _end = widget.like?.endMinute ?? 10 * 60;
  late final _room = TextEditingController(text: widget.like?.room ?? '');

  @override
  void dispose() {
    _room.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool start}) async {
    final current = start ? _start : _end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
      helpText: start ? 'Class starts' : 'Class ends',
    );
    if (picked == null || !mounted) return;
    setState(() {
      final minutes = picked.hour * 60 + picked.minute;
      if (start) {
        _start = minutes;
        // A start pushed past the end would be rejected by the database with
        // nothing on screen to explain it, so the end follows along.
        if (_end <= _start) _end = (_start + 90).clamp(0, 1440);
      } else {
        _end = minutes <= _start ? (_start + 30).clamp(0, 1440) : minutes;
      }
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
    child: Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              widget.changing ? 'Change this class' : 'Add a class',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 20),

            Text(
              'DAY',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (var d = 1; d <= 7; d++)
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        Feel.tap();
                        setState(() => _weekday = d);
                      },
                      child: Container(
                        margin: const EdgeInsets.only(right: 5),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _weekday == d
                              ? AppColors.primary
                              : AppColors.surface,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: _weekday == d
                                ? AppColors.primary
                                : AppColors.border,
                          ),
                        ),
                        child: Text(
                          weekdayNames[d],
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: _weekday == d
                                ? Colors.white
                                : AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 22),

            Row(
              children: [
                Expanded(
                  child: _TimeBox(
                    label: 'STARTS',
                    value: clockTime(_start),
                    onTap: () => _pick(start: true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _TimeBox(
                    label: 'ENDS',
                    value: clockTime(_end),
                    onTap: () => _pick(start: false),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            Text(
              'ROOM',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 9),
            TextField(
              controller: _room,
              textCapitalization: TextCapitalization.characters,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
              ),
              decoration: InputDecoration(
                hintText: 'e.g. Lab-4, G-09',
                hintStyle: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textMuted,
                ),
                filled: true,
                fillColor: AppColors.surface,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 15,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                  borderSide: const BorderSide(
                    color: AppColors.primary,
                    width: 1.6,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  final room = _room.text.trim();
                  Navigator.pop(
                    context,
                    ClassSlot(
                      weekday: _weekday,
                      startMinute: _start,
                      endMinute: _end,
                      room: room.isEmpty ? null : room,
                    ),
                  );
                },
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
                child: Text(
                  widget.changing ? 'Change it' : 'Add',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _TimeBox extends StatelessWidget {
  const _TimeBox({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w900,
            letterSpacing: 1,
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 9),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 15),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: AppColors.border),
          ),
          child: Text(
            value,
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    ),
  );
}
