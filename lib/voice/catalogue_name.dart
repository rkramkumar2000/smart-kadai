import 'phonetic.dart';
import 'vocabulary.dart';

/// A product name made ready for voice matching.
class CleanName {
  CleanName(this.words, this.prices);

  /// Sound keys of the name words. Numbers that are part of the name
  /// ("3 ROSES", "THREE ROSES", "7UP") become number tokens such as `#3`.
  final List<String> words;

  /// Rupee amounts written in the name: "HAMAM -Rs.36", "36ரூ.ஹமாம்".
  final Set<double> prices;
}

// "10ரூ", "36 RS": the number comes before the rupee mark.
final _priceAfter = RegExp(
  r'(\d+(?:\.\d+)?)\s*(?:rs|ரூ)\.?(?![a-z])',
  caseSensitive: false,
);
// "Rs.36", "RS-1", "ரூ.10", "₹ 20": the number comes after.
final _priceBefore = RegExp(
  r'(?:rs|ரூ|₹)\s*[.:\-/]*\s*(\d+(?:\.\d+)?)',
  caseSensitive: false,
);
// "100G", "250GM", "1/4KG", "500 ML", "1.5L": pack sizes, not name words.
final _size = RegExp(
  r'\d+(?:\.\d+)?(?:/\d+)?\s*'
  r'(?:kgs?|gms?|grams?|gr|g|mls?|ltrs?|litres?|liters?|lt|l|'
  r'கிலோ|கி\.?கி|கிராம்|கி|மி\.?லி|லிட்|லி)(?![a-z])',
  caseSensitive: false,
);
// "(NC)", "(என்.சி)": short notes in brackets.
final _note = RegExp(r'\([^)]{0,12}\)');
final _marks = RegExp(r'[^\p{L}\p{M}\p{N}\s]', unicode: true);
final _latinLetter = RegExp(r'^[a-z]$');

/// How a letter on its own is said: the G of "PARLE G" is "ஜி".
const _letterNames = {
  'a': 'e', 'b': 'bi', 'c': 'si', 'd': 'di', 'e': 'i', 'f': 'ef', //
  'g': 'ji', 'h': 'ech', 'i': 'ai', 'j': 'je', 'k': 'ke', 'l': 'el',
  'm': 'em', 'n': 'en', 'o': 'o', 'p': 'pi', 'q': 'kyu', 'r': 'ar',
  's': 'es', 't': 'ti', 'u': 'yu', 'v': 'vi', 'w': 'dabilyu', 'x': 'eks',
  'y': 'vai', 'z': 'set',
};

/// English words that are numbers but also ordinary words, so they are not
/// read as a number inside a product name.
const _notNumbers = {'a', 'an', 'to', 'too', 'for'};
final Set<String> _notNumberKeys = {for (final w in _notNumbers) wordKey(w)};

/// Pack words written many ways in shop lists, as one token each, so that
/// "AVT packet" can pick "AVT PKT" over "AVT 1KG".
final Map<String, String> packTokens = {
  for (final w in [
    'pkt',
    'pkts',
    'packet',
    'packets',
    'pocket',
    'pack',
    'பாக்கெட்',
  ])
    wordKey(w): '@packet',
  for (final w in ['box', 'bx', 'boxes', 'பாக்ஸ்', 'பெட்டி'])
    wordKey(w): '@box',
  for (final w in ['bag', 'bags']) wordKey(w): '@bag',
  for (final w in ['dzn', 'doz', 'dozen', 'டஜன்']) wordKey(w): '@dozen',
};

/// The pack token for a spoken unit, or null.
String? packTokenFor(String unitCode) => switch (unitCode) {
  'PACKET' => '@packet',
  'BOX' => '@box',
  'BAG' => '@bag',
  'DOZEN' => '@dozen',
  _ => null,
};

/// `#3` for "3", "three", "த்ரீ" or "மூணு"; null for other words.
String? numberToken(String key) {
  if (_notNumberKeys.contains(key)) return null;
  final v = Vocabulary.instance;
  final n = v.number(key);
  if (n == null || n <= 0) return null;
  return '#${n == n.roundToDouble() ? n.toInt() : n}';
}

/// Cleans a name from the shop's product list, such as
/// "THREE ROSES 100GM(NC)-RS.100" or "10ரூ.3.ரோஸ்(என்.சி)", into the words
/// a person would actually say ("three roses", "3 ரோஸ்"), keeping the
/// rupee amounts aside so "36 ரூபாய் ஹமாம்" can pick the Rs.36 soap.
CleanName cleanCatalogueName(String name) {
  final prices = <double>{};
  var s = tamilDigits(name).replaceAll(_note, ' ');
  double? num(String t) => double.tryParse(t);
  s = s.replaceAllMapped(_priceAfter, (m) {
    final p = num(m[1]!);
    if (p != null && p > 0) prices.add(p);
    return ' ';
  });
  s = s.replaceAllMapped(_priceBefore, (m) {
    final p = num(m[1]!);
    if (p != null && p > 0) prices.add(p);
    return ' ';
  });
  s = s.replaceAll(_size, ' ');
  s = s.replaceAll(_marks, ' ');
  final rupeeKeys = {wordKey('rs'), wordKey('ரூ')};
  final raw = splitWords(s).map((w) => w.toLowerCase()).toList();
  bool letter(int i) =>
      i >= 0 && i < raw.length && _latinLetter.hasMatch(raw[i]);
  final words = <String>[];
  for (var i = 0; i < raw.length; i++) {
    final w = raw[i];
    if (letter(i)) {
      // "PARLE G": a lone letter is said by its name. Runs of letters such
      // as the N C of "N.C." are shop notes, not said aloud.
      if (!letter(i - 1) && !letter(i + 1)) {
        words.add(wordKey(_letterNames[w]!));
      }
      continue;
    }
    final key = wordKey(w);
    if (key.isEmpty || rupeeKeys.contains(key)) continue;
    words.add(packTokens[key] ?? numberToken(key) ?? key);
  }
  return CleanName(words, prices);
}
