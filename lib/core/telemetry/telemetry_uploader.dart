import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'data_consent.dart';
import 'telemetry_outbox.dart';

/// Sends queued events, when there is a network and permission to.
///
/// Everything here is best-effort by design. A failed upload is not an error
/// the person should ever see or the app should ever retry aggressively: the
/// events stay queued, the next launch tries again, and if the phone is never
/// online they age out of the outbox unsent. Nothing about recording a
/// lecture depends on any of this working.
///
/// Two destinations, because they answer different questions. Supabase holds
/// the rows you write SQL against; PostHog draws the funnels. The same event
/// goes to both rather than one forwarding to the other, so losing one does
/// not silently lose the other.
class TelemetryUploader {
  TelemetryUploader({required TelemetryOutbox outbox, http.Client? client})
    : _outbox = outbox,
      _client = client ?? http.Client();

  final TelemetryOutbox _outbox;
  final http.Client _client;

  /// Rows per request. Small enough to survive a bad connection, big enough
  /// that a term of events does not take a thousand round trips.
  static const batchSize = 100;

  static const _timeout = Duration(seconds: 15);

  bool _busy = false;
  DateTime? _nextAttempt;

  /// Try to send whatever is queued.
  ///
  /// Safe to call on every launch and after any burst of activity; it returns
  /// immediately when there is nothing to do, when a previous attempt failed
  /// recently, or when one is already running.
  Future<void> flush() async {
    if (!AppConfig.canSend) return;
    if (!DataConsentStore.cached.usage) return;
    if (_busy) return;
    if (_nextAttempt != null && DateTime.now().isBefore(_nextAttempt!)) return;

    _busy = true;
    try {
      var sent = 0;
      while (sent < batchSize * 5) {
        final batch = await _outbox.pending(limit: batchSize);
        if (batch.isEmpty) break;

        final ok = await _send(batch);
        if (!ok) {
          // Back off rather than hammer a dead connection. The events keep.
          _nextAttempt = DateTime.now().add(const Duration(minutes: 10));
          break;
        }

        await _outbox.markSent(batch.map((e) => e.id));
        sent += batch.length;
        if (batch.length < batchSize) break;
      }
      if (sent > 0) _nextAttempt = null;
    } catch (e) {
      debugPrint('TelemetryUploader: giving up this round: $e');
      _nextAttempt = DateTime.now().add(const Duration(minutes: 10));
    } finally {
      _busy = false;
    }
  }

  /// True only when the batch is safely stored somewhere.
  ///
  /// Supabase is the system of record, so its failure fails the batch.
  /// PostHog is a convenience on top; if it is down, the rows are still in
  /// Postgres and nothing is lost that cannot be rebuilt.
  Future<bool> _send(List<OutboxEntry> batch) async {
    final stored = await _toSupabase(batch);
    if (!stored) return false;
    unawaited(_toPostHog(batch));
    return true;
  }

  Future<bool> _toSupabase(List<OutboxEntry> batch) async {
    try {
      final rows = batch
          .map((e) {
            final props = Map<String, Object?>.from(e.props);
            final installId = props.remove('install_id');
            // A stable id per event, so a retry after a timeout cannot double
            // count. The unique index in schema.sql is the other half of this.
            props['client_id'] = e.id;
            return {
              'install_id': installId,
              'name': e.name,
              'ts': e.at.toUtc().toIso8601String(),
              'props': props,
            };
          })
          .where((row) => row['install_id'] != null)
          .toList();

      if (rows.isEmpty) return true;

      // Through a function rather than straight at the table: a retry after a
      // lost response must not double count, and doing that with ON CONFLICT
      // from here would need a read policy that anon must never have. See
      // supabase/ingest_function.sql.
      final response = await _client
          .post(
            Uri.parse('${AppConfig.supabaseUrl}/rest/v1/rpc/ingest_events'),
            headers: {
              'apikey': AppConfig.supabaseAnonKey,
              'Authorization': 'Bearer ${AppConfig.supabaseAnonKey}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'payload': rows}),
          )
          .timeout(_timeout);

      final ok = response.statusCode >= 200 && response.statusCode < 300;
      if (!ok) {
        debugPrint(
          'TelemetryUploader: supabase said ${response.statusCode} '
          '${response.body}',
        );
      }
      return ok;
    } on SocketException {
      return false; // offline, which is the normal case in a lecture
    } catch (e) {
      debugPrint('TelemetryUploader: supabase failed: $e');
      return false;
    }
  }

  Future<void> _toPostHog(List<OutboxEntry> batch) async {
    if (!AppConfig.hasProductAnalytics) return;
    try {
      final events = batch.map((e) {
        final props = Map<String, Object?>.from(e.props);
        final installId = props.remove('install_id');
        return {
          'event': e.name,
          'properties': {...props, 'distinct_id': installId},
          'timestamp': e.at.toUtc().toIso8601String(),
        };
      }).toList();

      await _client
          .post(
            Uri.parse('${AppConfig.posthogHost}/batch/'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'api_key': AppConfig.posthogKey,
              'batch': events,
            }),
          )
          .timeout(_timeout);
    } catch (e) {
      debugPrint('TelemetryUploader: posthog failed (harmless): $e');
    }
  }

  /// Ask the server to delete everything belonging to this install.
  ///
  /// Goes through a function because a plain DELETE answers 204 and removes
  /// nothing: PostgREST runs it with RETURNING, SELECT policies apply, and
  /// `anon` can see no rows to delete. Telling somebody their data is gone
  /// when it is all still there is the one failure this button cannot have,
  /// so the server reports how many rows it actually removed and anything
  /// other than a clean answer counts as a failure.
  Future<bool> deleteEverythingFor(String installId) async {
    if (!AppConfig.canSend) return true;
    try {
      final response = await _client
          .post(
            Uri.parse('${AppConfig.supabaseUrl}/rest/v1/rpc/forget_install'),
            headers: {
              'apikey': AppConfig.supabaseAnonKey,
              'Authorization': 'Bearer ${AppConfig.supabaseAnonKey}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'p_install_id': installId}),
          )
          .timeout(_timeout);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint(
          'TelemetryUploader: delete said ${response.statusCode} '
          '${response.body}',
        );
        return false;
      }
      // The body is the number of rows removed. Zero is a perfectly good
      // answer — it means nothing had been sent yet.
      return int.tryParse(response.body.trim()) != null;
    } catch (e) {
      debugPrint('TelemetryUploader: delete failed: $e');
      return false;
    }
  }
}
