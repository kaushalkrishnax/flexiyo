import 'package:flexiyo/features/key_vault/bip39_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('loads bundled BIP39 wordlist and validates generated phrases',
      () async {
    final svc = await Bip39Service.loadFromAsset();
    final phrase = svc.generateMnemonic();
    final words = phrase.split(' ');
    expect(words.length, 12);
    expect(svc.validateMnemonic(phrase), isTrue);
    expect(svc.validateMnemonic('  ${phrase.toUpperCase()}  '), isTrue);
    expect(
        svc.validateMnemonic(
            'not a valid twelve word phrase at all here today now please'),
        isFalse);
    expect(svc.suggestWords('aban'), contains('abandon'));
  });
}
