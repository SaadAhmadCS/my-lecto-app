import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Text somebody typed, that can be selected and whose links open.
///
/// A CR posts the slides as a link. As plain text it had to be typed into a
/// browser by hand, forty times over.
class LinkedText extends StatefulWidget {
  const LinkedText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  /// [text] in pieces, with the address of each piece that is a link.
  ///
  /// Only web addresses. The full stop or bracket after one belongs to the
  /// sentence, not to the link.
  @visibleForTesting
  static List<(String, Uri?)> split(String text) {
    final pieces = <(String, Uri?)>[];
    var from = 0;
    for (final match in _link.allMatches(text)) {
      final said = match.group(0)!.replaceFirst(_afterwards, '');
      final address = Uri.tryParse(
        said.contains('://') ? said : 'https://$said',
      );
      if (address == null || !address.host.contains('.')) continue;
      if (match.start > from) {
        pieces.add((text.substring(from, match.start), null));
      }
      pieces.add((said, address));
      from = match.start + said.length;
    }
    if (from < text.length) pieces.add((text.substring(from), null));
    return pieces;
  }

  static final _link = RegExp(
    r'(?:https?://|www\.)[^\s<>"]+',
    caseSensitive: false,
  );
  static final _afterwards = RegExp(r'''[.,;:!?)\]}'*_]+$''');

  @override
  State<LinkedText> createState() => _LinkedTextState();
}

class _LinkedTextState extends State<LinkedText> {
  final _taps = <TapGestureRecognizer>[];
  late List<InlineSpan> _spans = _build();

  @override
  void didUpdateWidget(LinkedText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _forget();
      _spans = _build();
    }
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  void _forget() {
    for (final tap in _taps) {
      tap.dispose();
    }
    _taps.clear();
  }

  List<InlineSpan> _build() => [
    for (final (piece, address) in LinkedText.split(widget.text))
      if (address == null)
        TextSpan(text: piece)
      else
        TextSpan(
          text: piece,
          style: const TextStyle(
            color: Color(0xFF2563EB),
            decoration: TextDecoration.underline,
            decorationColor: Color(0x662563EB),
          ),
          recognizer: _tap(address),
        ),
  ];

  TapGestureRecognizer _tap(Uri address) {
    final tap = TapGestureRecognizer()..onTap = () => _open(address);
    _taps.add(tap);
    return tap;
  }

  Future<void> _open(Uri address) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var opened = false;
    try {
      opened = await launchUrl(address, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!opened) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('No app on this phone opens that link.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) =>
      SelectableText.rich(TextSpan(children: _spans), style: widget.style);
}
