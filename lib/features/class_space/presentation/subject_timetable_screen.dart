import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../data/class_admin_repo.dart';
import '../data/class_models.dart';
import '../data/class_server.dart';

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
    required this.subjectId,
    required this.subjectName,
    required this.slots,
  });

  final String subjectId;
  final String subjectName;
  final List<ClassSlot> slots;

  @override
  State<SubjectTimetableScreen> createState() => _SubjectTimetableScreenState();
}

class _SubjectTimetableScreenState extends State<SubjectTimetableScreen> {
  static const _repo = ClassAdminRepo();
  static const _days = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  late List<ClassSlot> _slots = [...widget.slots];
  bool _saving = false;
  bool _dirty = false;

  static String _time(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    final suffix = h < 12 ? 'am' : 'pm';
    final hour = h % 12 == 0 ? 12 : h % 12;
    return m == 0
        ? '$hour$suffix'
        : '$hour:${m.toString().padLeft(2, '0')}$suffix';
  }

  Future<void> _addSlot() async {
    final added = await showModalBottomSheet<ClassSlot>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // Suggested from what is already there: a course that meets Monday at
      // half eight usually meets at half eight again, so the second entry is
      // a couple of taps rather than the same four.
      builder: (_) => _SlotSheet(like: _slots.isEmpty ? null : _slots.last),
    );
    if (added == null) return;
    setState(() {
      _slots = [..._slots, added]
        ..sort((a, b) {
          final day = a.weekday.compareTo(b.weekday);
          return day != 0 ? day : a.startMinute.compareTo(b.startMinute);
        });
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
      await _repo.setSlots(subjectId: widget.subjectId, slots: _slots);
      Feel.done();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _slots.isEmpty
                ? 'Timetable cleared'
                : 'Saved — everyone taking ${widget.subjectName} now has it',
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

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    appBar: AppBar(title: Text(widget.subjectName)),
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
            Container(
              margin: const EdgeInsets.only(bottom: 9),
              padding: const EdgeInsets.fromLTRB(16, 13, 6, 13),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    alignment: Alignment.center,
                    child: Text(
                      _days[slot.weekday],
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
                          '${_time(slot.startMinute)} – ${_time(slot.endMinute)}',
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (slot.room != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            slot.room!,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => _removeSlot(i),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 19,
                      color: AppColors.textMuted,
                    ),
                    tooltip: 'Remove',
                  ),
                ],
              ),
            ),

        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: () {
            Feel.select();
            _addSlot();
          },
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

/// One class in the week: which day, from when to when, and where.
class _SlotSheet extends StatefulWidget {
  const _SlotSheet({this.like});

  /// The last slot added, used for the defaults.
  final ClassSlot? like;

  @override
  State<_SlotSheet> createState() => _SlotSheetState();
}

class _SlotSheetState extends State<_SlotSheet> {
  static const _days = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  late int _weekday = widget.like?.weekday ?? 1;
  late int _start = widget.like?.startMinute ?? 8 * 60 + 30;
  late int _end = widget.like?.endMinute ?? 10 * 60;
  late final _room = TextEditingController(text: widget.like?.room ?? '');

  @override
  void dispose() {
    _room.dispose();
    super.dispose();
  }

  static String _label(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    final suffix = h < 12 ? 'am' : 'pm';
    final hour = h % 12 == 0 ? 12 : h % 12;
    return '$hour:${m.toString().padLeft(2, '0')} $suffix';
  }

  Future<void> _pick({required bool start}) async {
    final current = start ? _start : _end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
      helpText: start ? 'Class starts' : 'Class ends',
    );
    if (picked == null) return;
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
            const Text(
              'Add a class',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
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
                          _days[d],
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
                    value: _label(_start),
                    onTap: () => _pick(start: true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _TimeBox(
                    label: 'ENDS',
                    value: _label(_end),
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
                child: const Text(
                  'Add',
                  style: TextStyle(fontWeight: FontWeight.w800),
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
