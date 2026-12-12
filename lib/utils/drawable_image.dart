import 'dart:convert';
import 'dart:typed_data';

/// Image bytes that come from the node (token icons, vBTC contract images) are
/// handed to the image decoder only when they are a whole PNG or JPEG image
/// within a size limit. Anything else is shown as the placeholder.

/// The largest token icon, decoded. Wallets make 64 by 64 pixel PNG icons.
const int maxTokenIconBytes = 20 * 1024;

/// The widest and tallest token icon, in pixels.
const int maxTokenIconSide = 1024;

/// The largest contract image (a vBTC contract's own image), decoded.
const int maxContractImageBytes = 1024 * 1024;

/// The widest and tallest contract image, in pixels.
const int maxContractImageSide = 4096;

const List<int> _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// The bytes of a base64 token icon (optionally behind a
/// `data:image/png;base64,` or `data:image/jpeg;base64,` prefix) when they are
/// a PNG or JPEG image that may be drawn, else null.
Uint8List? drawableTokenIcon(String? icon) {
  if (icon == null) {
    return null;
  }
  var text = icon.trim();
  if (text.isEmpty) {
    return null;
  }
  if (text.toLowerCase().startsWith('data:')) {
    final comma = text.indexOf(',');
    if (comma < 0) {
      return null;
    }
    final prefix = text.substring(0, comma + 1).toLowerCase();
    if (prefix != 'data:image/png;base64,' && prefix != 'data:image/jpeg;base64,' && prefix != 'data:image/jpg;base64,') {
      return null;
    }
    text = text.substring(comma + 1);
  }
  // Four base64 characters make three bytes: anything longer is over the limit.
  if (text.length > (maxTokenIconBytes + 2) ~/ 3 * 4) {
    return null;
  }
  final Uint8List bytes;
  try {
    bytes = base64Decode(text);
  } on FormatException {
    return null;
  }
  return isDrawableImage(bytes) ? bytes : null;
}

/// Whether [bytes] are a whole PNG or JPEG image of at most [maxBytes] bytes
/// and [maxSide] pixels a side: the format's signature, and its structure
/// walked to the end, so bytes of any other format are never taken for one.
bool isDrawableImage(
  Uint8List bytes, {
  int maxBytes = maxTokenIconBytes,
  int maxSide = maxTokenIconSide,
}) {
  if (bytes.length > maxBytes) {
    return false;
  }
  return _isPng(bytes, maxSide) || _isJpeg(bytes, maxSide);
}

// Multiplied rather than shifted: on the web a shift is 32-bit signed, and a
// length of 2^31 or more would read as negative.
int _readUint32(Uint8List b, int at) => b[at] * 0x1000000 + b[at + 1] * 0x10000 + b[at + 2] * 0x100 + b[at + 3];

bool _isType(Uint8List b, int at, String name) =>
    b[at] == name.codeUnitAt(0) && b[at + 1] == name.codeUnitAt(1) && b[at + 2] == name.codeUnitAt(2) && b[at + 3] == name.codeUnitAt(3);

bool _isLetter(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

// A PNG: the signature, an IHDR chunk first, at least one IDAT chunk, and an
// empty IEND chunk that ends the bytes.
bool _isPng(Uint8List b, int maxSide) {
  if (b.length < _pngSignature.length) {
    return false;
  }
  for (var i = 0; i < _pngSignature.length; i++) {
    if (b[i] != _pngSignature[i]) {
      return false;
    }
  }
  var pos = _pngSignature.length;
  var first = true;
  var sawData = false;
  while (b.length - pos >= 12) {
    final length = _readUint32(b, pos);
    if (length > b.length - pos - 12) {
      return false;
    }
    for (var i = pos + 4; i < pos + 8; i++) {
      if (!_isLetter(b[i])) {
        return false;
      }
    }
    if (first) {
      if (!_isType(b, pos + 4, 'IHDR') || length != 13) {
        return false;
      }
      final width = _readUint32(b, pos + 8);
      final height = _readUint32(b, pos + 12);
      if (width == 0 || height == 0 || width > maxSide || height > maxSide) {
        return false;
      }
      if (!_isPngHeader(b[pos + 16], b[pos + 17], b[pos + 18], b[pos + 19], b[pos + 20])) {
        return false;
      }
      first = false;
    } else if (_isType(b, pos + 4, 'IHDR')) {
      return false;
    }
    if (_isType(b, pos + 4, 'IDAT') && length > 0) {
      sawData = true;
    }
    if (_isType(b, pos + 4, 'IEND')) {
      return length == 0 && sawData && pos + 12 == b.length;
    }
    pos += 12 + length;
  }
  return false;
}

// The IHDR fields after the size: a bit depth its colour type allows,
// compression and filter method 0, and interlace method 0 or 1 (the only
// values the PNG specification defines).
bool _isPngHeader(int bitDepth, int colourType, int compression, int filter, int interlace) {
  final bool depthAllowed;
  switch (colourType) {
    case 0:
      depthAllowed = const [1, 2, 4, 8, 16].contains(bitDepth);
      break;
    case 3:
      depthAllowed = const [1, 2, 4, 8].contains(bitDepth);
      break;
    case 2:
    case 4:
    case 6:
      depthAllowed = bitDepth == 8 || bitDepth == 16;
      break;
    default:
      depthAllowed = false;
  }
  return depthAllowed && compression == 0 && filter == 0 && interlace <= 1;
}

// A JPEG: SOI, marker segments each within the bytes, a frame header with a
// size and 1 to 4 components before the first scan, each scan's header naming
// 1 to 4 components and followed by data read through to the next marker, and
// EOI as the last two bytes.
bool _isJpeg(Uint8List b, int maxSide) {
  final n = b.length;
  if (n < 4 || b[0] != 0xFF || b[1] != 0xD8 || b[n - 2] != 0xFF || b[n - 1] != 0xD9) {
    return false;
  }
  var pos = 2;
  var sawFrame = false;
  while (true) {
    if (pos >= n || b[pos] != 0xFF) {
      return false;
    }
    while (pos < n && b[pos] == 0xFF) {
      pos++;
    }
    if (n - pos < 3) {
      return false;
    }
    final marker = b[pos];
    pos++;
    if (marker == 0x00 || marker == 0x01 || marker == 0xD8 || marker == 0xD9 || (marker >= 0xD0 && marker <= 0xD7)) {
      return false;
    }
    final length = (b[pos] << 8) | b[pos + 1];
    if (length < 2 || length > n - pos) {
      return false;
    }
    final isFrame = marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC;
    if (isFrame) {
      if (length < 8) {
        return false;
      }
      final frameComponents = b[pos + 7];
      if (frameComponents < 1 || frameComponents > 4 || length != 8 + 3 * frameComponents) {
        return false;
      }
      final height = (b[pos + 3] << 8) | b[pos + 4];
      final width = (b[pos + 5] << 8) | b[pos + 6];
      if (width == 0 || height == 0 || width > maxSide || height > maxSide) {
        return false;
      }
      sawFrame = true;
    }
    if (marker == 0xDA) {
      if (!sawFrame || length < 3) {
        return false;
      }
      final scanComponents = b[pos + 2];
      if (scanComponents < 1 || scanComponents > 4 || length != 6 + 2 * scanComponents) {
        return false;
      }
    }
    pos += length;
    if (marker == 0xDA) {
      // A byte of the scan's data, a stuffed 0xFF included (fill bytes are not data).
      var scanData = false;
      // The scan's data: 0xFF is followed by 0x00 (a stuffed byte), a restart
      // marker or more 0xFF; any other marker ends the data.
      while (true) {
        if (pos >= n - 1) {
          return false;
        }
        if (b[pos] != 0xFF) {
          scanData = true;
          pos++;
          continue;
        }
        final next = b[pos + 1];
        if (next == 0x00) {
          scanData = true;
          pos += 2;
          continue;
        }
        if (next >= 0xD0 && next <= 0xD7) {
          pos += 2;
          continue;
        }
        if (next == 0xFF) {
          pos++;
          continue;
        }
        if (!scanData) {
          return false; // a scan with no data
        }
        if (next == 0xD9) {
          return pos + 2 == n;
        }
        break; // another segment (a progressive JPEG's next table or scan)
      }
    }
  }
}
