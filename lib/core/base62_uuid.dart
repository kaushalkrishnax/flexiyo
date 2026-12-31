class Base62Uuid {
  Base62Uuid._();

  static const _alphabet =
      '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  static final _base = BigInt.from(62);
  static final _maxUint128 = (BigInt.one << 128) - BigInt.one;
  static final _shortIdRegex = RegExp(r'^[0-9A-Za-z]{22}$');
  static final _uuidHexRegex = RegExp(r'^[0-9a-fA-F]{32}$');
  static final _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static String encode(String uuid) {
    final hex = uuid.replaceAll('-', '').toLowerCase();
    if (!_uuidHexRegex.hasMatch(hex)) {
      throw FormatException('Invalid UUID: $uuid');
    }

    var value = BigInt.parse(hex, radix: 16);
    if (value == BigInt.zero) return List.filled(22, '0').join();

    final chars = <String>[];
    while (value > BigInt.zero) {
      chars.add(_alphabet[(value % _base).toInt()]);
      value ~/= _base;
    }
    while (chars.length < 22) {
      chars.add('0');
    }
    return chars.reversed.join();
  }

  static String? decode(String shortId) {
    if (!_shortIdRegex.hasMatch(shortId)) return null;

    var value = BigInt.zero;
    for (final char in shortId.split('')) {
      final index = _alphabet.indexOf(char);
      if (index < 0) return null;
      value = value * _base + BigInt.from(index);
    }
    if (value > _maxUint128) return null;

    final hex = value.toRadixString(16).padLeft(32, '0');
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static String? resolve(String value) {
    final trimmed = value.trim();
    if (_uuidRegex.hasMatch(trimmed)) return trimmed.toLowerCase();
    return decode(trimmed);
  }
}
