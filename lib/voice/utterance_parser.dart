import '../core/units.dart';
import 'phonetic.dart';
import 'vocabulary.dart';

/// One item heard in a spoken order, before it is matched to a product.
class SpokenItem {
  SpokenItem({
    required this.text,
    required this.nameWords,
    this.quantity,
    this.unit,
    this.rupees,
    this.leadingNumbers = const [],
    this.trailingQuantity,
  });

  /// The words that made up this item, as heard.
  final String text;

  /// Sound keys of the product-name words, numbers and units removed.
  final List<String> nameWords;

  /// Spoken amount, for example 2 or 0.5. Null when no number was said.
  final double? quantity;

  /// Spoken unit, for example KG. Null when none was said.
  final Unit? unit;

  /// "20 ரூபாய் கடலை": the customer wants this many rupees' worth.
  final double? rupees;

  /// Number words said just before the name, as (sound key, value), when
  /// they gave the quantity with no unit: "த்ரீ ரோசஸ்" gives [("tri", 3)].
  /// The matcher may decide such a number is part of a brand name
  /// ("Three Roses", "7 Up") rather than a count.
  final List<(String, double)> leadingNumbers;

  /// A count said after the name with nothing after it: the 2 of
  /// "த்ரீ ரோசஸ் ரெண்டு". Used when the leading number turns out to be part
  /// of the name.
  final double? trailingQuantity;

  /// A copy with a different name and amounts.
  SpokenItem copyWith({
    List<String>? nameWords,
    double? Function()? quantity,
    double? Function()? rupees,
  }) => SpokenItem(
    text: text,
    nameWords: nameWords ?? this.nameWords,
    quantity: quantity == null ? this.quantity : quantity(),
    unit: unit,
    rupees: rupees == null ? this.rupees : rupees(),
  );

  @override
  String toString() =>
      'SpokenItem(${nameWords.join(' ')}, qty: $quantity, unit: ${unit?.code}'
      '${rupees == null ? '' : ', rs: $rupees'})';
}

/// Splits one spoken order such as
/// "rendu kadalai mittai, oru kilo kadalai apram anju chocolate"
/// into separate items. Works on the text from any speech-to-text service.
///
/// Both orders are understood: "rendu kadalai mittai" and
/// "kadalai mittai rendu". A new number after a finished item starts the
/// next item, so the owner can keep talking without pauses.
class UtteranceParser {
  UtteranceParser([Vocabulary? vocab]) : _v = vocab ?? Vocabulary.instance;

  final Vocabulary _v;

  List<SpokenItem> parse(String utterance) {
    final items = <SpokenItem>[];
    var b = _Builder();

    void close() {
      final item = b.build();
      if (item != null) {
        items.add(item);
      } else if (b.quantity != null &&
          b.unit == null &&
          b.rupees == null &&
          items.isNotEmpty &&
          items.last.leadingNumbers.isNotEmpty &&
          items.last.trailingQuantity == null) {
        // "த்ரீ ரோசஸ் ரெண்டு": a lone count after an item whose own number
        // may be part of its name.
        final last = items.removeLast();
        items.add(
          SpokenItem(
            text: '${last.text} ${b.raw.join(' ')}',
            nameWords: last.nameWords,
            quantity: last.quantity,
            unit: last.unit,
            rupees: last.rupees,
            leadingNumbers: last.leadingNumbers,
            trailingQuantity: roundQty(b.quantity!),
          ),
        );
      }
      b = _Builder();
    }

    final raw = splitWords(utterance);
    for (var i = 0; i < raw.length; i++) {
      final word = raw[i];
      final key = word == ',' ? ',' : wordKey(word);
      if (word != ',' && _v.isRupee(word, key)) {
        // "20 rupees": the number just said is money, not a quantity.
        // "₹20": the next number is money.
        if (b.quantity != null && b.unit == null && b.rupees == null) {
          b.rupees = b.quantity;
          b.quantity = null;
        } else {
          b.rupeesNext = true;
        }
        b.raw.add(word);
        continue;
      }
      if (key.isEmpty) continue;

      if (_v.joins.contains(key)) {
        close();
        continue;
      }
      if (_v.fillers.contains(key)) {
        b.raw.add(word);
        continue;
      }

      final fraction = _v.fractions[key];
      final number = fraction ?? _v.number(key);
      final unit = _v.unit(word, key);

      if (number != null) {
        if (b.rupeesNext && b.rupees == null) {
          b.rupees = number;
          b.rupeesNext = false;
          b.qtyAfterWords = b.words.isNotEmpty;
          b.raw.add(word);
          continue;
        }
        // "oru kilo" / "250 gram": number followed by a unit stays together.
        // A number after a finished item starts a new one.
        if (b.quantity != null &&
            b.words.isEmpty &&
            b.unit == null &&
            b.rupees == null) {
          // "ரெண்டு த்ரீ ரோசஸ்": two numbers in a row. The later one is the
          // count unless the matcher finds it is part of a brand name.
          b.quantity = number;
          if (fraction == null) b.numbers.add((key, number));
          b.raw.add(word);
          continue;
        }
        if (b.quantity != null ||
            (b.rupees != null && b.words.isNotEmpty) ||
            (b.words.isNotEmpty && b.qtyAfterWords)) {
          close();
        }
        if (b.quantity == null) {
          b.quantity = number;
          b.qtyAfterWords = b.words.isNotEmpty;
        } else {
          b.quantity = b.quantity! * number;
        }
        if (fraction == null) b.numbers.add((key, number));
        b.raw.add(word);
        continue;
      }
      if (unit != null) {
        if (b.unit != null && b.words.isNotEmpty) close();
        b.unit = unit;
        b.quantity ??= 1;
        b.raw.add(word);
        continue;
      }

      // A product word. If the current item already has its name and its
      // quantity came after the name ("kadalai rendu"), this word starts the
      // next item.
      if (b.words.isNotEmpty &&
          (b.quantity != null || b.rupees != null) &&
          b.qtyAfterWords) {
        close();
      }
      b.words.add(key);
      b.raw.add(word);
    }
    close();
    return items;
  }
}

class _Builder {
  final List<String> words = [];
  final List<String> raw = [];
  double? quantity;
  Unit? unit;
  double? rupees;
  bool rupeesNext = false;
  bool qtyAfterWords = false;
  final List<(String, double)> numbers = [];

  SpokenItem? build() {
    if (words.isEmpty) return null;
    final leading = !qtyAfterWords && unit == null && rupees == null;
    return SpokenItem(
      leadingNumbers: leading ? List.of(numbers) : const [],
      text: raw.join(' '),
      nameWords: List.of(words),
      quantity: quantity == null ? null : roundQty(quantity!),
      unit: unit,
      rupees: rupees == null || rupees! <= 0 ? null : rupees,
    );
  }
}
