/// Collision-free, reversible Base62 <-> 128-bit UUID (22-char alphanumeric) codec.
/// Mirrors `worker/src/core/base62.ts`.
class Base62Uuid {
  Base62Uuid._();

  static const String _alphabet =
      '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  static final BigInt _base = BigInt.from(62);
  static final BigInt _maxUint128 = (BigInt.one << 128) - BigInt.one;
  static const int shortIdLength = 22;

  static final RegExp _uuidHexRegex = RegExp(r'^[0-9a-fA-F]{32}$');
  static final RegExp _shortIdRegex = RegExp(r'^[0-9A-Za-z]{22}$');
  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static String encode(String uuid) {
    final hex = uuid.replaceAll('-', '').toLowerCase();
    if (!_uuidHexRegex.hasMatch(hex)) {
      throw FormatException('Invalid UUID: $uuid');
    }
    var value = BigInt.parse(hex, radix: 16);
    if (value == BigInt.zero) {
      return '0' * shortIdLength;
    }
    final chars = <String>[];
    while (value > BigInt.zero) {
      final remainder = (value % _base).toInt();
      chars.add(_alphabet[remainder]);
      value = value ~/ _base;
    }
    while (chars.length < shortIdLength) {
      chars.add('0');
    }
    return chars.reversed.join();
  }

  static String? decode(String shortId) {
    if (!_shortIdRegex.hasMatch(shortId)) return null;
    var value = BigInt.zero;
    for (var i = 0; i < shortId.length; i++) {
      final idx = _alphabet.indexOf(shortId[i]);
      if (idx < 0) return null;
      value = value * _base + BigInt.from(idx);
    }
    if (value > _maxUint128) return null;
    final hex = value.toRadixString(16).padLeft(32, '0');
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static bool isShortId(String value) => _shortIdRegex.hasMatch(value);

  static String? resolve(String value) {
    final trimmed = value.trim();
    if (_uuidRegex.hasMatch(trimmed)) return trimmed.toLowerCase();
    return decode(trimmed);
  }
}
