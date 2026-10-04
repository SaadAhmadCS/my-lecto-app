import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';

/// Sending feedback to somewhere it will actually be read.
///
/// This used to open the share sheet and leave it to the person to decide who
/// to send it to. That was right when the app had no network permission and
/// no address to send anything to, but it stopped being right the moment
/// there was a support address — and what it meant in practice was that a
/// student tapped Send feedback, got a share sheet, and either sent a bug
/// report to a group chat or gave up.
///
/// So it opens their mail app, addressed, with a subject and the details that
/// make a bug reproducible already written. The share sheet is still there as
/// a fallback for a phone with no mail app set up, which is commoner on a
/// student's phone than you would think.
class FeedbackService {
  /// Where it goes. From AppConfig so a build can point it somewhere else.
  static String get address => AppConfig.supportEmail;

  /// Open a mail app with the report ready to send.
  ///
  /// [recordingCount] and [awaitingCount] say how much the person has
  /// actually used the app, which separates "tried it once" from "used it all
  /// term" — the difference that usually explains a bug.
  static Future<void> send({
    required String appVersion,
    int? recordingCount,
    int? awaitingCount,
  }) async {
    final subject = 'Lecto feedback · $appVersion';
    final body = _body(
      appVersion: appVersion,
      recordingCount: recordingCount,
      awaitingCount: awaitingCount,
    );

    // Everything after the ? has to be percent-encoded, and the whole address
    // has to not be: Uri's own encoding of a query string turns spaces into
    // plus signs, which several mail apps paste in literally.
    final mail = Uri.parse(
      'mailto:$address'
      '?subject=${Uri.encodeComponent(subject)}'
      '&body=${Uri.encodeComponent(body)}',
    );

    try {
      final opened = await launchUrl(mail, mode: LaunchMode.externalApplication);
      if (opened) return;
    } catch (e) {
      debugPrint('Feedback: no mail app took it ($e)');
    }

    // No mail app, or it refused. Rather than tell somebody their feedback
    // cannot be sent, hand them the share sheet with the address in the text
    // so they can send it however they like.
    await SharePlus.instance.share(
      ShareParams(
        text: 'To: $address\n\n$body',
        subject: subject,
      ),
    );
  }

  static String _body({
    required String appVersion,
    int? recordingCount,
    int? awaitingCount,
  }) {
    final buffer = StringBuffer()
      ..writeln('What I was doing:')
      ..writeln()
      ..writeln('What happened:')
      ..writeln()
      ..writeln('What I expected:')
      ..writeln()
      ..writeln('---')
      ..writeln('These lines help me find the problem — please leave them in.')
      ..writeln('App version: $appVersion')
      ..writeln('Android: ${_androidVersion()}')
      ..writeln('Device: ${_deviceLabel()}');

    if (recordingCount != null) {
      buffer.writeln(
        'Recordings: $recordingCount'
        '${awaitingCount != null ? ' ($awaitingCount without notes)' : ''}',
      );
    }
    return buffer.toString();
  }

  static String _androidVersion() {
    if (!Platform.isAndroid) return Platform.operatingSystem;
    // operatingSystemVersion is verbose but needs no extra dependency.
    final raw = Platform.operatingSystemVersion;
    final api = RegExp(r'API level (\d+)').firstMatch(raw)?.group(1);
    return api == null ? raw : 'API $api';
  }

  static String _deviceLabel() {
    final raw = Platform.operatingSystemVersion;
    final model = RegExp(r"on '([^']+)'").firstMatch(raw)?.group(1);
    return model ?? 'unknown';
  }
}
