import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/shared/widgets/linked_text.dart';

/// A CR posts slides as a link. It has to open, and only what is a link may
/// look like one.
void main() {
  List<String> links(String text) => [
    for (final (_, address) in LinkedText.split(text))
      if (address != null) address.toString(),
  ];

  /// Whatever is found, nothing that was typed may go missing.
  void keepsEverything(String text) =>
      expect(LinkedText.split(text).map((piece) => piece.$1).join(), text);

  test('finds a link in a sentence', () {
    const text = 'Slides are at https://drive.google.com/file/d/1AbC/view now';
    expect(links(text), ['https://drive.google.com/file/d/1AbC/view']);
    keepsEverything(text);
  });

  test('the full stop belongs to the sentence', () {
    const text = 'See https://example.com/a. (Also www.example.com/b)';
    expect(links(text), ['https://example.com/a', 'https://www.example.com/b']);
    keepsEverything(text);
  });

  test('keeps everything after the question mark', () {
    const text = 'https://forms.gle/x?usp=sharing&a=1#top';
    expect(links(text), [text]);
  });

  test('plain words are not links', () {
    for (final text in [
      'Read chapter 3.2 and chapter 4.',
      'Email me at someone@example.com',
      'https://',
      'www.',
      '',
    ]) {
      expect(links(text), isEmpty, reason: text);
      keepsEverything(text);
    }
  });
}
