import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Goes up each time something on this phone changes: a lecture recorded,
/// notes pasted, a box ticked, the class arriving.
///
/// Every list used to be read when its screen opened and never again. A
/// lecture deleted from its own page was still on the list behind it, and one
/// that arrived from the class while Home was open was announced in a
/// notification and shown nowhere.
class LocalChanges {
  const LocalChanges._();

  static final ValueNotifier<int> notifier = ValueNotifier(0);

  /// Something was written. Called by whatever wrote it.
  static void bump() => notifier.value++;
}

/// Reads its list again whenever something on this phone changed.
///
/// A tenth of a second after the last change rather than on each one: a class
/// arriving is forty writes, and nobody needs forty lists.
mixin ReloadsOnChange<T extends StatefulWidget> on State<T> {
  Timer? _soon;

  /// Read it again. Must not write anything itself, or it never ends.
  Future<void> reload();

  @override
  void initState() {
    super.initState();
    LocalChanges.notifier.addListener(_changed);
  }

  @override
  void dispose() {
    LocalChanges.notifier.removeListener(_changed);
    _soon?.cancel();
    super.dispose();
  }

  void _changed() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 100), () {
      if (mounted) reload();
    });
  }
}
