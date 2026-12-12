import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rbx_wallet/utils/drawable_image.dart';

Uint8List _png([int side = 64]) => Uint8List.fromList(img.encodePng(img.Image(width: side, height: side)));

Uint8List _jpeg([int side = 64]) => Uint8List.fromList(img.encodeJpg(img.Image(width: side, height: side)));

// The start of a lossless WebP file: RIFF, size, WEBP, VP8L.
final Uint8List _webp = Uint8List.fromList([
  ...ascii.encode('RIFF'), 0x24, 0x00, 0x00, 0x00, ...ascii.encode('WEBPVP8L'), 0x18, 0x00, 0x00, 0x00, //
  0x2F, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
]);

Uint8List _join(List<List<int>> parts) => Uint8List.fromList(parts.expand((p) => p).toList());

void main() {
  group('drawableTokenIcon', () {
    test('passes a PNG or JPEG icon through unchanged', () {
      final png = _png();
      final jpeg = _jpeg();
      expect(drawableTokenIcon(base64Encode(png)), png);
      expect(drawableTokenIcon(base64Encode(jpeg)), jpeg);
    });

    test('reads an icon behind a data: prefix naming PNG or JPEG', () {
      final png = _png();
      expect(drawableTokenIcon(' data:image/png;base64,${base64Encode(png)}'), png);
      expect(drawableTokenIcon('data:image/jpeg;base64,${base64Encode(_jpeg())}'), isNotNull);
      expect(drawableTokenIcon('data:image/webp;base64,${base64Encode(png)}'), isNull);
    });

    test('gives nothing for an empty or missing icon', () {
      expect(drawableTokenIcon(null), isNull);
      expect(drawableTokenIcon(''), isNull);
      expect(drawableTokenIcon('   '), isNull);
    });

    test('refuses other formats and bytes that only start like a PNG or JPEG', () {
      final png = _png();
      expect(drawableTokenIcon(base64Encode(_webp)), isNull);
      expect(drawableTokenIcon(base64Encode(img.encodeGif(img.Image(width: 8, height: 8)))), isNull);
      expect(drawableTokenIcon(base64Encode(_join([png.sublist(0, 8), _webp]))), isNull);
      expect(drawableTokenIcon(base64Encode(png.sublist(0, png.length - 4))), isNull);
      // IHDR's fields after the size sit at bytes 24 to 28: depth, colour type,
      // compression, filter, interlace.
      for (final change in const [
        [26, 1],
        [27, 1],
        [28, 2],
        [24, 3],
        [25, 5]
      ]) {
        final broken = Uint8List.fromList(png);
        broken[change[0]] = change[1];
        expect(drawableTokenIcon(base64Encode(broken)), isNull, reason: '$change');
      }
      expect(drawableTokenIcon(base64Encode(_join([png, _webp]))), isNull);
      expect(drawableTokenIcon(base64Encode(_join([
        [0xFF, 0xD8],
        _webp,
        [0xFF, 0xD9]
      ]))), isNull);
      final jpeg = _jpeg();
      expect(drawableTokenIcon(base64Encode(_join([jpeg, _webp, [0xFF, 0xD9]]))), isNull);
      expect(drawableTokenIcon(base64Encode(_join([jpeg.sublist(0, jpeg.length - 2), [0x12, 0x34, 0xFF, 0xD9]]))), isNotNull);
      var sos = 2;
      while (!(jpeg[sos] == 0xFF && jpeg[sos + 1] == 0xDA)) {
        sos++;
      }
      final sosLength = (jpeg[sos + 2] << 8) | jpeg[sos + 3];
      expect(drawableTokenIcon(base64Encode(_join([jpeg.sublist(0, sos), [0xFF, 0xDA, 0x00, 0x02, 0xFF, 0xD9]]))), isNull);
      expect(drawableTokenIcon(base64Encode(_join([jpeg.sublist(0, sos + 2 + sosLength), [0xFF, 0xD9]]))), isNull);
      expect(drawableTokenIcon(base64Encode(_join([jpeg.sublist(0, sos + 2 + sosLength), [0xFF, 0xFF, 0xFF, 0xD9]]))), isNull);
      expect(drawableTokenIcon('not base64!'), isNull);
    });

    test('refuses an icon over the size or side limit', () {
      expect(drawableTokenIcon(base64Encode(_png(maxTokenIconSide + 1))), isNull);
      final large = _join([_png(), List.filled(maxTokenIconBytes, 0)]);
      expect(drawableTokenIcon(base64Encode(large)), isNull);
    });
  });

  group('isDrawableImage', () {
    test('takes a larger limit for contract images', () {
      final big = _png(2000);
      expect(isDrawableImage(big), isFalse);
      expect(isDrawableImage(big, maxBytes: maxContractImageBytes, maxSide: maxContractImageSide), isTrue);
    });
  });
}
