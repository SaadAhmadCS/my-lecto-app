import 'package:flutter/widgets.dart';

import 'telemetry.dart';
import 'telemetry_events.dart';

/// Records which screens are opened, and how long they held someone.
///
/// A navigator observer rather than a line in every screen's `initState`:
/// forty call sites would drift the moment somebody added a screen and forgot,
/// and the drift is invisible — the chart just quietly stops mentioning it.
///
/// Only the route's path is recorded, never its parameters. `/recording/:id`
/// is useful; the id is not, and it identifies a specific lecture.
class ScreenObserver extends NavigatorObserver {
  final List<_Visit> _stack = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _open(route);
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _close(route);
    super.didPop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _close(route);
    super.didRemove(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _close(oldRoute);
    if (newRoute != null) _open(newRoute);
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }

  void _open(Route<dynamic> route) {
    final name = _nameOf(route);
    if (name == null) return;
    _stack.add(_Visit(route, name, DateTime.now()));
    Telemetry.i.record(Ev.screenView, {'screen': name});
  }

  void _close(Route<dynamic> route) {
    final index = _stack.lastIndexWhere((v) => identical(v.route, route));
    if (index < 0) return;
    final visit = _stack.removeAt(index);

    final ms = DateTime.now().difference(visit.openedAt).inMilliseconds;
    // Under a second and straight back out is not a visit, it is a wrong
    // turn — and a wrong turn on the same screen over and over is a finding.
    if (ms < 1000) {
      Telemetry.i.record(Ev.backOutWithoutAction, {
        'screen': visit.name,
        'ms': ms,
      });
    }
  }

  static String? _nameOf(Route<dynamic> route) =>
      screenNameOf(route.settings.name);

  /// The route's path with anything identifying stripped out.
  ///
  /// Exposed because this is the one function standing between a lecture's id
  /// and the network; it is worth a test of its own.
  @visibleForTesting
  static String? screenNameOf(String? name) {
    if (name == null || name.isEmpty) return null;

    // go_router hands over the matched location, so `/recording/abc-123`
    // arrives with the real id in it. Keep the shape, drop the value.
    final path = Uri.tryParse(name)?.path ?? name;
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '/';

    return '/${parts.map((p) => _looksLikeAnId(p) ? ':id' : p).join('/')}';
  }

  static bool _looksLikeAnId(String part) {
    if (part.length >= 16) return true;
    return RegExp(r'^\d+$').hasMatch(part);
  }
}

class _Visit {
  _Visit(this.route, this.name, this.openedAt);

  final Route<dynamic> route;
  final String name;
  final DateTime openedAt;
}
