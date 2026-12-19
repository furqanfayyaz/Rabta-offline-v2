/// Converts Urdu (Arabic script) and Hindi (Devanagari) text to Roman letters.
///
/// Urdu writing leaves out short vowels, so this is a best guess: common
/// words come from a dictionary and the rest from letter rules. Latin text
/// is left unchanged.
String romanize(String text) {
  final out = StringBuffer();
  final token = StringBuffer();
  void flush() {
    if (token.isNotEmpty) {
      out.write(_romanizeWord(token.toString()));
      token.clear();
    }
  }

  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    if (_isLetterLike(rune)) {
      token.write(ch);
    } else {
      flush();
      out.write(_punctuation[ch] ?? ch);
    }
  }
  flush();
  return out.toString().replaceAll(RegExp(r' {2,}'), ' ').trim();
}

bool containsNonLatinScript(String text) =>
    text.runes.any((r) => _isArabic(r) || _isDevanagari(r));

bool _isArabic(int r) =>
    (r >= 0x0600 && r <= 0x06FF && r != 0x060C && r != 0x061B && r != 0x061F && r != 0x06D4) ||
    (r >= 0x0750 && r <= 0x077F) ||
    (r >= 0xFB50 && r <= 0xFDFF) ||
    (r >= 0xFE70 && r <= 0xFEFF);

bool _isDevanagari(int r) => r >= 0x0900 && r <= 0x097F && r != 0x0964;

bool _isLetterLike(int r) {
  if (_isArabic(r) || _isDevanagari(r)) return true;
  if (_punctuation.containsKey(String.fromCharCode(r))) return false;
  // Latin letters, digits and apostrophes stay inside a word.
  return (r >= 0x30 && r <= 0x39) ||
      (r >= 0x41 && r <= 0x5A) ||
      (r >= 0x61 && r <= 0x7A) ||
      r == 0x27 ||
      r > 0x7F && !(r >= 0x2000 && r <= 0x206F);
}

const Map<String, String> _punctuation = {
  '،': ',',
  '؛': ';',
  '؟': '?',
  '۔': '.',
  '।': '.',
};

String _romanizeWord(String word) {
  if (!containsNonLatinScript(word)) return word;
  final hasDevanagari = word.runes.any(_isDevanagari);
  if (hasDevanagari) return _devanagariWord(word);
  final clean = word.replaceAll(RegExp('[\u064B-\u065F\u0670\u0640]'), '');
  return _urduDictionary[clean] ?? _urduWord(word);
}

// ---------------------------------------------------------------- Urdu ---

const Map<String, String> _urduDictionary = {
  'کیا': 'kya', 'ہے': 'hai', 'ہیں': 'hain', 'ہوں': 'hoon', 'ہو': 'ho',
  'ہم': 'hum', 'تم': 'tum', 'آپ': 'aap', 'میں': 'main', 'مجھے': 'mujhe',
  'ہمیں': 'humein', 'تمہیں': 'tumhein', 'اور': 'aur', 'یہ': 'yeh',
  'وہ': 'woh', 'کی': 'ki', 'کا': 'ka', 'کے': 'ke', 'کو': 'ko', 'سے': 'se',
  'پر': 'par', 'نہیں': 'nahi', 'نہ': 'na', 'ہاں': 'haan', 'جی': 'ji',
  'کہاں': 'kahan', 'کون': 'kaun', 'کب': 'kab', 'کیوں': 'kyun',
  'کیسے': 'kaise', 'کیسا': 'kaisa', 'کیسی': 'kaisi', 'کچھ': 'kuch',
  'سب': 'sab', 'ایک': 'ek', 'دو': 'do', 'تین': 'teen', 'چار': 'chaar',
  'پانچ': 'paanch', 'تھا': 'tha', 'تھی': 'thi', 'تھے': 'the', 'رہا': 'raha',
  'رہی': 'rahi', 'رہے': 'rahe', 'کر': 'kar', 'کریں': 'karein',
  'کرو': 'karo', 'گا': 'ga', 'گی': 'gi', 'گے': 'ge', 'ٹھیک': 'theek',
  'اچھا': 'acha', 'اچھی': 'achi', 'شکریہ': 'shukriya', 'مدد': 'madad',
  'بھائی': 'bhai', 'بہن': 'behn', 'دوست': 'dost', 'ابھی': 'abhi',
  'یہاں': 'yahan', 'وہاں': 'wahan', 'آ': 'aa', 'آؤ': 'aao', 'آئیں': 'aayein',
  'جاؤ': 'jao', 'جا': 'ja', 'چلو': 'chalo', 'رکو': 'ruko', 'سنو': 'suno',
  'بتاؤ': 'batao', 'بھی': 'bhi', 'تو': 'to', 'ہی': 'hi', 'لیے': 'liye',
  'لئے': 'liye', 'ساتھ': 'saath', 'بہت': 'bohat', 'تھوڑا': 'thora',
  'پانی': 'paani', 'کھانا': 'khana', 'راستہ': 'rasta', 'پہاڑ': 'pahar',
  'برف': 'barf', 'خطرہ': 'khatra', 'السلام': 'assalam', 'علیکم': 'alaikum',
  'والسلام': 'walaikum', 'اللہ': 'Allah', 'خیر': 'khair', 'ڈاکٹر': 'doctor',
  'زخمی': 'zakhmi', 'بچاؤ': 'bachao', 'پہنچ': 'pahunch', 'گیا': 'gaya',
  'گئی': 'gayi', 'گئے': 'gaye', 'ہوا': 'hua', 'ہوئی': 'hui', 'ہوئے': 'huye',
};

const Map<String, String> _urduLetters = {
  'ب': 'b', 'پ': 'p', 'ت': 't', 'ٹ': 't', 'ث': 's', 'ج': 'j', 'چ': 'ch',
  'ح': 'h', 'خ': 'kh', 'د': 'd', 'ڈ': 'd', 'ذ': 'z', 'ر': 'r', 'ڑ': 'r',
  'ز': 'z', 'ژ': 'zh', 'س': 's', 'ش': 'sh', 'ص': 's', 'ض': 'z', 'ط': 't',
  'ظ': 'z', 'غ': 'gh', 'ف': 'f', 'ق': 'q', 'ک': 'k', 'ك': 'k', 'گ': 'g',
  'ل': 'l', 'م': 'm', 'ن': 'n', 'ں': 'n', 'ھ': 'h', 'ہ': 'h', 'ۂ': 'h',
  'ۃ': 'h', 'ه': 'h', 'ء': '',
};

const Set<String> _urduVowelLetters = {'ا', 'آ', 'و', 'ی', 'ے', 'ي', 'ئ', 'ؤ', 'ع'};

const Map<String, String> _urduMarks = {
  '\u064E': 'a', '\u0650': 'i', '\u064F': 'u', '\u0670': 'a', '\u064B': 'an',
};

String _urduWord(String word) {
  final chars = word.runes.map(String.fromCharCode).toList();
  final out = StringBuffer();
  String? last; // last emitted romanised unit
  for (var i = 0; i < chars.length; i++) {
    final c = chars[i];
    final next = i + 1 < chars.length ? chars[i + 1] : null;
    final isFirst = out.isEmpty;
    final prevIsVowel = i > 0 && _urduVowelLetters.contains(chars[i - 1]);

    if (_urduMarks.containsKey(c)) {
      out.write(_urduMarks[c]);
      last = 'v';
      continue;
    }
    if (c == '\u0651') {
      // Shadda: double the previous consonant.
      if (last != null && last != 'v') out.write(last);
      continue;
    }
    if (c == '\u0652' || c == '\u0640' || (c.codeUnitAt(0) >= 0x064B && c.codeUnitAt(0) <= 0x065F)) {
      continue;
    }

    String? unit;
    var isVowel = false;
    switch (c) {
      case 'آ':
        unit = 'aa';
        isVowel = true;
      case 'ا':
        unit = isFirst ? 'a' : 'a';
        isVowel = true;
      case 'و':
        unit = (isFirst || prevIsVowel) && next != null && _urduVowelLetters.contains(next)
            ? 'w'
            : 'o';
        isVowel = true;
      case 'ؤ':
        unit = 'o';
        isVowel = true;
      case 'ی':
      case 'ي':
        unit = next == null ? 'i' : (_urduVowelLetters.contains(next) && next != 'ے' ? 'y' : 'i');
        isVowel = true;
      case 'ئ':
        unit = 'i';
        isVowel = true;
      case 'ے':
        unit = 'e';
        isVowel = true;
      case 'ع':
        unit = 'a';
        isVowel = true;
      default:
        unit = _urduLetters[c];
    }
    if (unit == null) {
      out.write(c); // Unknown character: keep it.
      last = null;
      continue;
    }
    // A trailing ہ after a vowel-less consonant is usually a final "a"/"h".
    if (c == 'ہ' && next == null && i > 0) {
      out.write(prevIsVowel ? 'h' : 'a');
      last = 'v';
      continue;
    }
    out.write(unit);
    last = isVowel ? 'v' : unit;

    // Urdu leaves short vowels unwritten: put an "a" between two consonants
    // unless a vowel letter already sits in front of the first one.
    final nextChar = next;
    if (!isVowel &&
        nextChar != null &&
        !_urduVowelLetters.contains(nextChar) &&
        !_urduMarks.containsKey(nextChar) &&
        nextChar != '\u0651' &&
        nextChar != '\u0652' &&
        nextChar != 'ھ' &&
        !prevIsVowel &&
        _urduLetters.containsKey(nextChar) &&
        _isConsonantRun(chars, i)) {
      out.write('a');
      last = 'v';
    }
  }
  return out.toString();
}

/// True when the consonant at [i] begins a plain consonant-consonant pair.
bool _isConsonantRun(List<String> chars, int i) {
  final next = chars[i + 1];
  return _urduLetters.containsKey(next);
}

// ---------------------------------------------------------- Devanagari ---

const Map<String, String> _devConsonants = {
  'क': 'k', 'ख': 'kh', 'ग': 'g', 'घ': 'gh', 'च': 'ch', 'छ': 'chh', 'ज': 'j',
  'झ': 'jh', 'ट': 't', 'ठ': 'th', 'ड': 'd', 'ढ': 'dh', 'ण': 'n', 'त': 't',
  'थ': 'th', 'द': 'd', 'ध': 'dh', 'न': 'n', 'प': 'p', 'फ': 'ph', 'ब': 'b',
  'भ': 'bh', 'म': 'm', 'य': 'y', 'र': 'r', 'ल': 'l', 'व': 'v', 'श': 'sh',
  'ष': 'sh', 'स': 's', 'ह': 'h', 'ळ': 'l',
};

const Map<String, String> _devNukta = {
  'क': 'q', 'ख': 'kh', 'ग': 'gh', 'ज': 'z', 'ड': 'r', 'ढ': 'rh', 'फ': 'f',
};

const Map<String, String> _devMatras = {
  'ा': 'aa', 'ि': 'i', 'ी': 'i', 'ु': 'u', 'ू': 'oo', 'े': 'e', 'ै': 'ai',
  'ो': 'o', 'ौ': 'au', 'ृ': 'ri',
};

const Map<String, String> _devVowels = {
  'अ': 'a', 'आ': 'aa', 'इ': 'i', 'ई': 'i', 'उ': 'u', 'ऊ': 'oo', 'ए': 'e',
  'ऐ': 'ai', 'ओ': 'o', 'औ': 'au', 'ऋ': 'ri',
};

const Map<String, String> _devDigits = {
  '०': '0', '१': '1', '२': '2', '३': '3', '४': '4', '५': '5', '६': '6',
  '७': '7', '८': '8', '९': '9',
};

String _devanagariWord(String word) {
  final chars = word.runes.map(String.fromCharCode).toList();
  final out = StringBuffer();
  for (var i = 0; i < chars.length; i++) {
    final c = chars[i];
    final next = i + 1 < chars.length ? chars[i + 1] : null;
    if (_devConsonants.containsKey(c)) {
      var unit = _devConsonants[c]!;
      var skip = 0;
      if (next == '\u093C') {
        unit = _devNukta[c] ?? unit;
        skip = 1;
      }
      out.write(unit);
      final after = i + 1 + skip < chars.length ? chars[i + 1 + skip] : null;
      final hasMatra = after != null &&
          (_devMatras.containsKey(after) || after == '\u094D');
      // Inherent "a", dropped at the end of a word.
      if (!hasMatra && after != null) out.write('a');
      i += skip;
    } else if (_devMatras.containsKey(c)) {
      out.write(_devMatras[c]);
    } else if (_devVowels.containsKey(c)) {
      out.write(_devVowels[c]);
    } else if (c == 'ं' || c == 'ँ') {
      out.write('n');
    } else if (c == '\u094D' || c == '\u093C' || c == 'ः') {
      continue;
    } else {
      out.write(_devDigits[c] ?? c);
    }
  }
  return out.toString();
}
