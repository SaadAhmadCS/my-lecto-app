import 'package:shared_preferences/shared_preferences.dart';

/// How far a long lecture has got on its way through the AI app: which parts
/// were sent, and which replies came back.
///
/// Written down rather than remembered by the screen. Sending a part means
/// leaving for the AI app and waiting several minutes, and Android closes this
/// app in the meantime on any phone that is short of memory. The student came
/// back to "Not sent yet" beside a part whose notes they had already pasted.
class PartsProgress {
  const PartsProgress._();

  static String _key(String recordingId) => 'parts_$recordingId';

  static Future<({Set<int> sent, Set<int> pasted})> of(
    String recordingId,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final sides = (prefs.getString(_key(recordingId)) ?? '').split('|');
    Set<int> read(int side) => {
      if (side < sides.length)
        for (final n in sides[side].split(',')) ?int.tryParse(n),
    };
    return (sent: read(0), pasted: read(1));
  }

  static Future<void> save(
    String recordingId, {
    required Set<int> sent,
    required Set<int> pasted,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key(recordingId),
      '${sent.join(',')}|${pasted.join(',')}',
    );
  }

  static Future<void> forget(String recordingId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(recordingId));
  }
}
