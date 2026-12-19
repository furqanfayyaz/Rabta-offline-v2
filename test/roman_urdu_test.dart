import 'package:flutter_test/flutter_test.dart';
import 'package:rabta_offline/services/roman_urdu.dart';

void main() {
  test('common Urdu phrases become Roman Urdu', () {
    expect(romanize('کیا حال ہے'), 'kya hal hai');
    expect(romanize('آپ کہاں ہیں؟'), 'aap kahan hain?');
    expect(romanize('ہم پہاڑ پر ہیں'), 'hum pahar par hain');
    expect(romanize('سب ٹھیک ہے، دوست کہاں ہے'),
        'sab theek hai, dost kahan hai');
  });

  test('Hindi script is converted too', () {
    expect(romanize('क्या हाल है'), 'kyaa haal hai');
  });

  test('English is left alone', () {
    expect(romanize('I am at base camp'), 'I am at base camp');
    expect(containsNonLatinScript('I am at base camp'), isFalse);
    expect(containsNonLatinScript('کیا'), isTrue);
  });
}
