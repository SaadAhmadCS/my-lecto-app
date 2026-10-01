/// Works out which course a WhatsApp group belongs to, from its name.
///
/// A class group is never called what the course is called. "CA (Lab) BCS 6A"
/// is Introduction to Computer Architecture Lab; "MTH-231 Linear Algebra FA26"
/// is Linear Algebra. The student knows that instantly and should not have to
/// say it ten times in a dropdown, so this makes the obvious match and leaves
/// them to correct the rest.
library;

class SubjectMatcher {
  /// Words that say nothing about which course this is: the programme, the
  /// section, the semester, and the filler inside course titles.
  static const _noise = <String>{
    'bcs',
    'bs',
    'bscs',
    'cs',
    'cui',
    'wah',
    'campus',
    'sec',
    'section',
    'semester',
    'sem',
    'batch',
    'official',
    'group',
    'class',
    'classes',
    'students',
    'announcements',
    'general',
    'the',
    'of',
    'to',
    'and',
    'for',
    'introduction',
    'intro',
    'fundamentals',
    'fundamental',
    'basics',
    'course',
  };

  /// What students actually type instead of the course's name.
  static const _expand = <String, List<String>>{
    'ml': ['machine', 'learning'],
    'ai': ['artificial', 'intelligence'],
    'ca': ['computer', 'architecture'],
    'coa': ['computer', 'architecture'],
    'db': ['database'],
    'dbms': ['database'],
    'adb': ['advanced', 'database'],
    'advance': ['advanced'],
    'os': ['operating', 'systems'],
    'ds': ['data', 'structures'],
    'dld': ['digital', 'logic', 'design'],
    'toa': ['theory', 'automata'],
    'tao': ['theory', 'automata'],
    'maths': ['mathematics'],
    'math': ['mathematics'],
    'mth': ['mathematics'],
    'cyber': ['cyber'],
    'sec_': ['security'],
  };

  /// The words in [name] that carry meaning, abbreviations expanded.
  static Set<String> tokens(String name) {
    final out = <String>{};
    for (final raw in name.toLowerCase().split(RegExp(r'[^a-z0-9]+'))) {
      final word = raw.trim();
      if (word.isEmpty) continue;
      // Course codes and section numbers — "231", "fa26", "6a" — say which
      // class, never which subject.
      if (RegExp(r'\d').hasMatch(word)) continue;
      if (_noise.contains(word)) continue;
      final expanded = _expand[word];
      if (expanded != null) {
        out.addAll(expanded);
      } else {
        out.add(word);
      }
    }
    return out;
  }

  /// The best course for [groupName], or null when nothing fits well enough.
  ///
  /// [subjects] are rows with `id`, `name` and `lab_of`, as the subject table
  /// returns them.
  static String? guess(
    String groupName,
    List<Map<String, dynamic>> subjects, {
    double threshold = 0.5,
  }) {
    final group = tokens(groupName);
    if (group.isEmpty) return null;

    // "Lab" and "theory" in a group's name are the student telling you which
    // half of the course this is; a lab has its own teacher and its own marks.
    final wantsLab = group.contains('lab');
    final wantsTheory = group.contains('theory') && !wantsLab;

    String? best;
    var bestScore = 0.0;

    for (final subject in subjects) {
      final id = subject['id'] as String?;
      final name = subject['name'] as String?;
      if (id == null || name == null || name == 'Unsorted') continue;

      final theirs = tokens(name);
      if (theirs.isEmpty) continue;

      final shared = theirs.intersection(group).length;
      if (shared == 0) continue;

      var score = shared / theirs.length;
      final isLab =
          (subject['lab_of'] as String?) != null || theirs.contains('lab');
      if (wantsLab && isLab) score += 0.25;
      if (wantsLab && !isLab) score -= 0.25;
      if (wantsTheory && isLab) score -= 0.25;

      if (score > bestScore) {
        bestScore = score;
        best = id;
      }
    }

    return bestScore >= threshold ? best : null;
  }
}
