import 'package:flutter/material.dart';

import '../../../core/di/service_locator.dart';
import '../data/enrolment_store.dart';
import '../services/class_sync.dart';

/// What pulling a list down does: ask the class whether there is anything new.
///
/// It used to read the same list off the same phone again. A student told
/// "it's posted, refresh" pulled it down, saw the spinner, and saw nothing.
///
/// Says so when the class could not be reached, because a spinner that ends
/// quietly means "you have everything".
Future<void> pullFromClass(BuildContext context) async {
  if (!EnrolmentStore.hasAnyClass) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final got = await sl<ClassSync>().run();
  if (got.reached) return;
  messenger
    ?..clearSnackBars()
    ..showSnackBar(
      const SnackBar(
        content: Text(
          'Could not reach your class. Check your internet and pull down '
          'again. Everything already on this phone is still here.',
        ),
      ),
    );
}
