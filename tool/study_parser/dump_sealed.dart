// Seals a known payload with a known code and prints what would be uploaded,
// so the website's JavaScript can be tested against something the app really
// produced rather than against a second implementation of the same idea.
//
//   dart run tool/study_parser/dump_sealed.dart <code> <plaintext-file>

import 'dart:convert';
import 'dart:io';

import 'package:my_lecto/features/handoff/data/handoff_crypto.dart';

void main(List<String> args) {
  final code = args[0];
  final plain = File(args[1]).readAsStringSync();
  final sealed = HandoffCrypto.seal(code, plain);
  stdout.write(jsonEncode({
    'code': code,
    'id': HandoffCrypto.idFor(code),
    'sealed': sealed,
  }));
}
