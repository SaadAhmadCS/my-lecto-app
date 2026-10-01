import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/telemetry/telemetry.dart';
import '../../../core/telemetry/telemetry_outbox.dart';

/// The actual queue, in full, in the order it happened.
///
/// Most apps answer "what do you collect?" with a paragraph. This answers it
/// with the rows. If the list is boring — and it is: counts, seconds, short
/// codes — then the promise on the screen before this one is visibly true,
/// and no amount of policy text would have been as convincing.
class SentDataScreen extends StatefulWidget {
  const SentDataScreen({super.key});

  @override
  State<SentDataScreen> createState() => _SentDataScreenState();
}

class _SentDataScreenState extends State<SentDataScreen> {
  List<OutboxEntry> _entries = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await Telemetry.i.outbox.recent();
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _loading = false;
    });
  }

  Future<void> _copyAll() async {
    final text = _entries
        .map((e) => '${e.at.toIso8601String()}  ${e.plainText}')
        .join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied. Check it against anything.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('What has been sent'),
        actions: [
          if (_entries.isNotEmpty)
            IconButton(
              onPressed: _copyAll,
              icon: const Icon(Icons.copy_rounded),
              tooltip: 'Copy it all',
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
          ? _empty()
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              itemCount: _entries.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                if (index == 0) return _header();
                return _row(_entries[index - 1]);
              },
            ),
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      '${_entries.length} ${_entries.length == 1 ? 'line' : 'lines'}, newest '
      'first. A tick means it reached the server; a clock means it is still '
      'waiting for a connection.',
      style: TextStyle(
        fontSize: 12.5,
        height: 1.45,
        color: AppColors.textSecondary,
      ),
    ),
  );

  Widget _empty() => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.inbox_rounded, size: 44, color: AppColors.textMuted),
          const SizedBox(height: 14),
          const Text(
            'Nothing has been sent',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            'Either sharing is off, or nothing has happened worth counting '
            'yet. Both look the same from here, which is the point.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _row(OutboxEntry entry) => Container(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          entry.sent ? Icons.check_circle_rounded : Icons.schedule_rounded,
          size: 16,
          color: entry.sent ? AppColors.inkMint : AppColors.textMuted,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.name,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                ),
              ),
              if (entry.props.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  entry.props.entries
                      .map((e) => '${e.key}: ${e.value}')
                      .join('   '),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    fontFamily: 'monospace',
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                _when(entry.at),
                style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  static String _when(DateTime at) {
    final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final m = at.minute.toString().padLeft(2, '0');
    final ampm = at.hour < 12 ? 'am' : 'pm';
    return '${at.day}/${at.month} · $h:$m $ampm';
  }
}
