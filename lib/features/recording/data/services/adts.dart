import 'dart:typed_data';

/// Plain AAC sound: small pieces, each with a seven-byte header saying how
/// long it is and how fast it was recorded.
///
/// Reading those headers gives the exact length of what was really recorded,
/// where a clock only says how long the recorder was open.
abstract final class Adts {
  static const _rates = [
    96000,
    88200,
    64000,
    48000,
    44100,
    32000,
    24000,
    22050,
    16000,
    12000,
    11025,
    8000,
  ];

  /// How many samples one piece holds.
  static const _samplesPerFrame = 1024;

  static const _headerBytes = 7;

  /// What is in [audio]: the pieces found, how fast they were recorded, and
  /// how many bytes from the start are whole pieces.
  ///
  /// A phone that died while writing leaves half a piece at the end, which is
  /// simply not counted.
  static ({int frames, int rate, int wholeBytes}) read(Uint8List audio) {
    var frames = 0;
    var rate = 0;
    var at = 0;
    while (at + _headerBytes <= audio.length) {
      final marked = audio[at] == 0xFF && (audio[at + 1] & 0xF6) == 0xF0;
      if (!marked) break;
      final rateIndex = (audio[at + 2] >> 2) & 0x0F;
      final bytes =
          ((audio[at + 3] & 0x03) << 11) |
          (audio[at + 4] << 3) |
          (audio[at + 5] >> 5);
      if (rateIndex >= _rates.length || bytes < _headerBytes) break;
      if (at + bytes > audio.length) break;
      rate = _rates[rateIndex];
      frames += 1 + (audio[at + 6] & 0x03);
      at += bytes;
    }
    return (frames: frames, rate: rate, wholeBytes: at);
  }

  /// How long [frames] pieces of sound last.
  static Duration lengthOf(int frames, int rate) => rate <= 0
      ? Duration.zero
      : Duration(
          microseconds:
              frames *
              _samplesPerFrame *
              Duration.microsecondsPerSecond ~/
              rate,
        );
}
