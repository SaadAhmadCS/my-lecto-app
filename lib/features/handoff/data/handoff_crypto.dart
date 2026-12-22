import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:pointycastle/export.dart' as pc;

/// Handing your own notes to a laptop, without handing them to anybody else.
///
/// The phone encrypts a bundle of its notes and puts it somewhere the laptop
/// can fetch it. In between it sits on a server, so the whole design rests on
/// one rule: **the server must never be able to read it.** Not Supabase, not
/// the admin, not anybody who gets at the database.
///
/// So the key never leaves the two devices. It is derived from the eight
/// characters the student reads off their phone and types into the laptop,
/// and nothing else. What is uploaded is the salt, the nonce and the
/// ciphertext — enough to decrypt only for somebody who already has the code.
///
/// The format, which the website's JavaScript must match exactly:
///
///   code    8 characters of CODE_ALPHABET, upper case
///   id      sha256("lecto-handoff-v1:" + code), first 32 hex characters
///   salt    16 random bytes, fresh for every bundle
///   key     PBKDF2-HMAC-SHA256(code, salt, 200000 iterations, 32 bytes)
///   nonce   12 random bytes
///   body    AES-256-GCM(key, nonce, utf8(json)) with the 16-byte tag appended
///
/// `id` is deliberately derived without the salt, because the laptop has to
/// compute it before it has fetched anything. That makes it guessable in
/// principle — but only by guessing the code itself, and the search space is
/// thirty to the eighth, against a row that deletes itself after half an
/// hour.
///
/// The iteration count is what makes the uploaded blob worth nothing to
/// somebody who takes a copy of it: 200,000 rounds turns a guess-every-code
/// attack from minutes into years, and costs about a fifth of a second once
/// on each device.
class HandoffCrypto {
  /// No O/0, no I/1, no S/5 — the same alphabet as the join and view codes,
  /// because this gets read off a phone screen and typed on a keyboard.
  static const codeAlphabet = 'ABCDEFGHJKLMNPQRTUVWXYZ2346789';
  static const codeLength = 8;

  static const _iterations = 200000;
  static const _keyBytes = 32;
  static const _saltBytes = 16;
  static const _nonceBytes = 12;
  static const _tagBits = 128;

  /// Version of the format above. The website refuses anything it does not
  /// know, rather than showing half a bundle.
  static const version = 1;

  static final _random = Random.secure();

  /// A fresh code. Eight characters, from a source that cannot be predicted.
  static String newCode() => List.generate(
    codeLength,
    (_) => codeAlphabet[_random.nextInt(codeAlphabet.length)],
  ).join();

  /// Where the bundle is put, so the laptop can find it knowing only the code.
  static String idFor(String code) => hash.sha256
      .convert(utf8.encode('lecto-handoff-v1:${code.toUpperCase().trim()}'))
      .toString()
      .substring(0, 32);

  static Uint8List _bytes(int n) =>
      Uint8List.fromList(List.generate(n, (_) => _random.nextInt(256)));

  /// PBKDF2-HMAC-SHA256, the slow step that protects the uploaded blob.
  static Uint8List keyFor(String code, Uint8List salt) {
    final kdf = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))
      ..init(pc.Pbkdf2Parameters(salt, _iterations, _keyBytes));
    return kdf.process(
      Uint8List.fromList(utf8.encode(code.toUpperCase().trim())),
    );
  }

  /// Encrypt [plainJson] for whoever types [code].
  ///
  /// Returns exactly what gets uploaded: no key material, and nothing that
  /// says whose notes these are.
  static Map<String, dynamic> seal(String code, String plainJson) {
    final salt = _bytes(_saltBytes);
    final nonce = _bytes(_nonceBytes);
    final key = keyFor(code, salt);

    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        true,
        pc.AEADParameters(pc.KeyParameter(key), _tagBits, nonce, Uint8List(0)),
      );
    final body = cipher.process(Uint8List.fromList(utf8.encode(plainJson)));

    return {
      'v': version,
      'enc': 'A256GCM',
      'kdf': 'PBKDF2-SHA256-$_iterations',
      'salt': base64.encode(salt),
      'nonce': base64.encode(nonce),
      'body': base64.encode(body),
    };
  }

  /// The other direction. Only used by the tests — the laptop does this in
  /// JavaScript — but having it here is what lets a test prove the two agree.
  static String open(String code, Map<String, dynamic> sealed) {
    if (sealed['v'] != version) {
      throw const FormatException('That bundle came from a different version.');
    }
    final salt = base64.decode(sealed['salt'] as String);
    final nonce = base64.decode(sealed['nonce'] as String);
    final body = base64.decode(sealed['body'] as String);
    final key = keyFor(code, salt);

    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        false,
        pc.AEADParameters(pc.KeyParameter(key), _tagBits, nonce, Uint8List(0)),
      );
    return utf8.decode(cipher.process(body));
  }
}
