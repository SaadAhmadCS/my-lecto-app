import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../class_space/data/class_server.dart';
import 'handoff_bundle.dart';
import 'handoff_crypto.dart';

/// What the screen needs to know about a hand-off in progress.
class Handoff {
  const Handoff({
    required this.code,
    required this.expiresAt,
    required this.lectures,
    required this.bytes,
  });

  final String code;
  final DateTime expiresAt;
  final int lectures;
  final int bytes;

  Duration get left {
    final d = expiresAt.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  bool get expired => left == Duration.zero;

  /// "GMHA JV7H" — easier to read off a screen and type than eight in a row.
  String get spaced => '${code.substring(0, 4)} ${code.substring(4)}';
}

/// Sending your own notes to the laptop in front of you.
///
/// The phone does all three things that matter here: it decides the code, it
/// derives the key from that code alone, and it encrypts before anything is
/// uploaded. The server is handed a blob and an id and learns nothing else —
/// not whose notes these are, not what subject they are for, not how many
/// there are.
///
/// Nothing is kept afterwards. The code is not stored, so it cannot be found
/// on a lost phone; closing the screen forgets it, and the row on the server
/// deletes itself.
class HandoffService {
  const HandoffService();

  static const _minutes = 30;

  /// Build, encrypt and upload. Returns the code to read off the screen.
  ///
  /// The expensive step is the key derivation — two hundred thousand rounds,
  /// about a fifth of a second — and it happens off the main thread so the
  /// screen does not freeze on a cheap phone.
  Future<Handoff> send({String? deviceName}) async {
    final bundle = await HandoffBundle.build(deviceName: deviceName);
    final about = HandoffBundle.describe(bundle);
    final json = await HandoffBundle.json(deviceName: deviceName);

    final code = HandoffCrypto.newCode();
    final sealed = await compute(_seal, (code: code, json: json));

    // Through the class server's front door: it starts the connection,
    // signs the phone in (the upload is only open to a signed-in phone), gives
    // up after a while rather than spinning, and turns a failure into a
    // sentence. Going straight to the client, as this used to, failed for
    // everybody who had never opened the class screens, because nothing had
    // started the connection yet.
    await ClassServer.ask(
      (client, _) => client.rpc(
        'put_handoff',
        params: {
          'p_id': HandoffCrypto.idFor(code),
          'p_payload': sealed,
          'p_minutes': _minutes,
        },
      ),
    );

    return Handoff(
      code: code,
      expiresAt: DateTime.now().add(const Duration(minutes: _minutes)),
      lectures: about.lectures,
      bytes: about.bytes,
    );
  }

  /// Take it back early, for somebody who changes their mind.
  Future<void> cancel(String code) async {
    try {
      await ClassServer.ask(
        (client, _) => client.rpc(
          'drop_handoff',
          params: {'p_id': HandoffCrypto.idFor(code)},
        ),
      );
    } catch (e) {
      // It expires by itself within the half hour either way, so a failure
      // here is not worth putting in front of anybody.
      debugPrint('Handoff: could not take it back ($e)');
    }
  }
}

/// Runs on a background isolate. Top level because `compute` needs it to be.
Map<String, dynamic> _seal(({String code, String json}) work) =>
    HandoffCrypto.seal(work.code, work.json);
