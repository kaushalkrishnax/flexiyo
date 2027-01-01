import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;

// Implements BIP39 12 word mnemonic generation, normalization, checksum validation, and autocomplete.
class Bip39Service {
  Bip39Service(this._wordlist) {
    if (_wordlist.length != 2048) {
      throw ArgumentError(
          'BIP39 English wordlist must contain exactly 2048 words');
    }
    for (var i = 0; i < _wordlist.length; i += 1) {
      _indexByWord[_wordlist[i]] = i;
    }
  }

  static const int wordCount = 12;
  static const int entropyBytesLength = 16;
  static const String assetPath = 'assets/bip39_english.txt';

  final List<String> _wordlist;
  final Map<String, int> _indexByWord = {};

  static Future<Bip39Service> loadFromAsset() async {
    final raw = await rootBundle.loadString(assetPath);
    final words = raw
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim().toLowerCase())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    return Bip39Service(words);
  }

  // Normalizes whitespace and casing for deterministic KDF input.
  static String normalizeMnemonic(String input) {
    final collapsed =
        input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    return _nfkdNormalizeAsciiCompat(collapsed);
  }

  static String _nfkdNormalizeAsciiCompat(String value) {
    final out = StringBuffer();
    for (final rune in value.runes) {
      if (rune == 0x3000) {
        out.writeCharCode(0x20);
      } else if (rune >= 0xFF01 && rune <= 0xFF5E) {
        out.writeCharCode(rune - 0xFEE0);
      } else {
        out.writeCharCode(rune);
      }
    }
    return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String generateMnemonic({Uint8List? entropy}) {
    final bytes = entropy ?? _secureRandomBytes(entropyBytesLength);
    if (bytes.length != entropyBytesLength) {
      throw ArgumentError(
          'Entropy must be exactly 16 bytes for a 12 word phrase');
    }
    final digest = sha256.convert(bytes).bytes;
    final bits = List<int>.filled(132, 0);
    for (var i = 0; i < 16; i += 1) {
      for (var b = 0; b < 8; b += 1) {
        bits[i * 8 + b] = (bytes[i] >> (7 - b)) & 1;
      }
    }
    for (var b = 0; b < 4; b += 1) {
      bits[128 + b] = (digest[0] >> (7 - b)) & 1;
    }

    final words = <String>[];
    for (var w = 0; w < wordCount; w += 1) {
      var index = 0;
      for (var b = 0; b < 11; b += 1) {
        index = (index << 1) | bits[w * 11 + b];
      }
      words.add(_wordlist[index]);
    }
    return words.join(' ');
  }

  bool validateMnemonic(String input) {
    final normalized = normalizeMnemonic(input);
    final words = normalized.split(' ');
    if (words.length != wordCount) return false;

    final bits = List<int>.filled(132, 0);
    for (var w = 0; w < wordCount; w += 1) {
      final index = _indexByWord[words[w]];
      if (index == null) return false;
      for (var b = 0; b < 11; b += 1) {
        bits[w * 11 + b] = (index >> (10 - b)) & 1;
      }
    }

    final entropy = Uint8List(16);
    for (var i = 0; i < 16; i += 1) {
      var byte = 0;
      for (var b = 0; b < 8; b += 1) {
        byte = (byte << 1) | bits[i * 8 + b];
      }
      entropy[i] = byte;
    }

    final checksumByte = sha256.convert(entropy).bytes[0];
    for (var b = 0; b < 4; b += 1) {
      final expected = (checksumByte >> (7 - b)) & 1;
      if (bits[128 + b] != expected) return false;
    }
    return true;
  }

  List<String> suggestWords(String prefix, {int limit = 6}) {
    final clean = normalizeMnemonic(prefix);
    if (clean.isEmpty) return const [];
    final results = <String>[];
    for (final word in _wordlist) {
      if (word.startsWith(clean)) {
        results.add(word);
        if (results.length >= limit) break;
      }
    }
    return results;
  }

  static Uint8List _secureRandomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(
        List<int>.generate(length, (_) => rng.nextInt(256)));
  }
}
