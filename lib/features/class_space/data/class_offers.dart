import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'class_models.dart';

/// Subjects of their class this phone could join, kept on the phone.
///
/// The server sends them with the class list. Kept here so Home can say "your
/// class has new subjects" without a round trip, and so a subject somebody
/// said is not theirs stays answered.
class ClassOffers {
  const ClassOffers._();

  static const _key = 'classOffers';

  /// Subjects they said are not theirs. Never offered again on this phone;
  /// they can still join one from Your class.
  static const _notMineKey = 'classOffersNotMine';

  /// The offers already announced in a notification, so each is told once.
  static const _toldKey = 'classOffersTold';

  static List<ClassOffer> _all = const [];
  static Set<String> _notMine = const {};

  /// What to offer: everything the server offered that they have not turned
  /// down.
  static List<ClassOffer> get showing =>
      _all.where((o) => !_notMine.contains(o.subjectId)).toList();

  /// Every offer, including the ones they turned down.
  static List<ClassOffer> get all => _all;

  static Future<List<ClassOffer>> read() async {
    final prefs = await SharedPreferences.getInstance();
    _notMine = (prefs.getStringList(_notMineKey) ?? const []).toSet();
    final raw = prefs.getString(_key);
    if (raw == null) {
      _all = const [];
      return showing;
    }
    try {
      _all = [
        for (final item in jsonDecode(raw) as List)
          ?ClassOffer.fromJson((item as Map).cast<String, dynamic>()),
      ];
    } catch (_) {
      _all = const [];
    }
    return showing;
  }

  /// Remember what the server offers now. An offer it no longer makes is
  /// forgotten, along with any answer about it.
  static Future<void> write(List<ClassOffer> offers) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode([for (final o in offers) o.toJson()]),
    );
    _all = offers;
    final ids = {for (final o in offers) o.subjectId};
    final notMine = (prefs.getStringList(_notMineKey) ?? const <String>[])
        .where(ids.contains)
        .toList();
    await prefs.setStringList(_notMineKey, notMine);
    _notMine = notMine.toSet();
  }

  /// They do not take these.
  static Future<void> notMine(Iterable<String> subjectIds) async {
    final prefs = await SharedPreferences.getInstance();
    final set = {
      ...(prefs.getStringList(_notMineKey) ?? const []),
      ...subjectIds,
    };
    await prefs.setStringList(_notMineKey, set.toList());
    _notMine = set;
  }

  /// They joined these, so stop offering them before the server says so.
  static Future<void> taken(Iterable<String> subjectIds) async {
    final gone = subjectIds.toSet();
    await write(_all.where((o) => !gone.contains(o.subjectId)).toList());
  }

  /// The offers showing that no notification has mentioned yet, and remember
  /// that they have now been mentioned.
  static Future<List<ClassOffer>> untold() async {
    final prefs = await SharedPreferences.getInstance();
    final told = (prefs.getStringList(_toldKey) ?? const <String>[]).toSet();
    final fresh = showing.where((o) => !told.contains(o.subjectId)).toList();
    final now = {for (final o in _all) o.subjectId};
    await prefs.setStringList(
      _toldKey,
      {...told.where(now.contains), ...fresh.map((o) => o.subjectId)}.toList(),
    );
    return fresh;
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in [_key, _notMineKey, _toldKey]) {
      await prefs.remove(key);
    }
    _all = const [];
    _notMine = const {};
  }
}
