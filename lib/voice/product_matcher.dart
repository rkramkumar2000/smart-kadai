import 'dart:math' as math;

import '../catalogue/product.dart';
import '../core/units.dart';
import 'catalogue_name.dart';
import 'fuzzy.dart';
import 'phonetic.dart';
import 'utterance_parser.dart';

/// A name a product can be recognised by: English, Tamil, Tanglish, or an
/// alias learned from the owner's corrections.
class _NameEntry {
  _NameEntry(this.product, this.words)
    : outline = [for (final w in words) consonantOutline(w)],
      shape = [for (final w in words) vowelShape(w)];
  final Product product;
  final List<String> words;
  final List<String> outline;
  final List<String> shape;
}

class ProductCandidate {
  ProductCandidate(this.product, this.score);
  final Product product;
  final double score;
}

/// Result of matching one spoken item.
class VoiceMatch {
  VoiceMatch({
    required this.spoken,
    required this.candidates,
    required this.product,
    required this.variant,
    required this.count,
    required this.needsConfirmation,
  });

  final SpokenItem spoken;

  /// Best products first, at most 3 (8 when several tie).
  final List<ProductCandidate> candidates;

  /// Chosen product, or null when nothing came close.
  final Product? product;

  /// Chosen selling unit. Null for a loose sale of [Product.stockUnit].
  final ProductVariant? variant;

  /// How many of [variant] (or how much of the stock unit when loose).
  final double count;

  /// True when the match is unsure and the owner must pick before adding.
  final bool needsConfirmation;

  double get score => candidates.isEmpty ? 0 : candidates.first.score;
}

/// Matches spoken items to the shop's catalogue.
///
/// Everything happens in memory on the PC, so a match takes well under a
/// millisecond for a 300-product shop and voice billing never waits on the
/// internet for this step.
class ProductMatcher {
  ProductMatcher(
    List<Product> products, {
    Map<String, String> learnedAliases = const {},
  }) {
    final byId = {for (final p in products) p.id: p};
    // The same item entered twice in the shop's list (same name, same
    // price) would fill the "which one?" card with copies.
    final seen = <String>{};
    for (final p in products) {
      if (p.status != ProductStatus.active) continue;
      final price = p.defaultVariant?.sellingPrice ?? p.sellingPrice;
      final en = cleanCatalogueName(p.nameEn).words.join(' ');
      if (!seen.add('$en|$price')) continue;
      final names = <String>{};
      for (final name in [p.nameEn, p.nameTa, p.nameTanglish]) {
        final clean = cleanCatalogueName(name);
        _prices.putIfAbsent(p.id, () => {}).addAll(clean.prices);
        if (clean.words.isEmpty || !names.add(clean.words.join(' '))) {
          continue;
        }
        _entries.add(_NameEntry(p, [for (final w in clean.words) singular(w)]));
        if (clean.words.any((w) => w.startsWith('#'))) {
          _numbered.add(p.id);
        }
      }
    }
    learnedAliases.forEach((phrase, productId) {
      final p = byId[productId];
      if (p != null && p.status == ProductStatus.active) {
        _learned[phrase] = p;
      }
    });
  }

  final List<_NameEntry> _entries = [];
  final Map<String, Product> _learned = {};
  final Map<String, Set<double>> _prices = {};

  /// Products with a number in their name: "Three Roses", "7 Up".
  final Set<String> _numbered = {};

  /// Words people add that are often not in the product's name:
  /// "three roses tea" for "THREE ROSES 250GM".
  static final Set<String> _generic = {
    for (final w in [
      'tea', 'டீ', 'டி', 'soap', 'சோப்', 'சோப்பு', 'oil', 'ஆயில்', //
      'எண்ணெய்', 'ennai', 'powder', 'பவுடர்', 'தூள்', 'thool', 'shampoo',
      'ஷாம்பு', 'ஷாம்பூ', 'biscuit', 'பிஸ்கட்', 'paste', 'பேஸ்ட்', 'brand',
      'company', 'கம்பெனி',
    ])
      wordKey(w),
  };

  /// Close candidates are shown; ones far behind the best are noise.
  static const showWithin = 0.08;

  /// Score at or above which a clear winner is added without asking.
  static const sureScore = 0.88;

  /// The winner must beat the runner-up by this much to be added directly.
  static const sureGap = 0.05;

  /// Below this, the product is treated as not found.
  static const minScore = 0.6;

  /// A product name this close beats a remembered pick of another product.
  static const overrideLearned = 0.93;

  /// Remembers that [spokenWords] meant [product], so the next time it is a
  /// sure match.
  void learn(List<String> spokenWords, Product product) {
    _learned[spokenWords.join(' ')] = product;
  }

  /// Best products for [spokenWords], at most [limit].
  List<ProductCandidate> rank(List<String> heardWords, {int limit = 3}) {
    final spokenWords = [for (final w in heardWords) singular(w)];
    final best = _scoreAll(spokenWords, heardWords.join(' '));
    void offer(Map<String, ProductCandidate> found, double Function(double) f) {
      found.forEach((id, c) {
        final s = f(c.score);
        final cur = best[id];
        if (cur == null || s > cur.score) {
          best[id] = ProductCandidate(c.product, s);
        }
      });
    }

    // "நாயின் நூடுல்ஸ்": one word misheard or not in the list should not
    // hide the rest. Such a match is never sure enough to add unasked.
    if (spokenWords.length >= 2 && spokenWords.length <= 4) {
      for (var i = 0; i < spokenWords.length; i++) {
        final rest = [...spokenWords]..removeAt(i);
        if (rest.join().length < 3) continue;
        offer(_scoreAll(rest), (s) => math.min(s * 0.95, sureScore - 0.01));
      }
    }
    // "three roses tea": also try without words such as tea and soap that
    // the shop's list often leaves out of the name.
    final core = [
      for (final w in spokenWords)
        if (!_generic.contains(w)) w,
    ];
    if (core.isNotEmpty && core.length < spokenWords.length) {
      offer(_scoreAll(core), (s) => s * 0.98);
    }
    final list = best.values.where((c) => c.score >= minScore).toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    if (list.isEmpty) return list;
    final top = list.first.score;
    final close = list.where((c) => c.score >= top - showWithin).toList();
    // Near-ties go to the name that has more of the spoken words:
    // "three roses tea" puts "3 ROSES TEA" before "THREE ROSES 100GM".
    final hits = {for (final c in close) c.product.id: _hits(spokenWords, c)};
    int level(ProductCandidate c) => (c.score * 100).round();
    close.sort((a, b) {
      final byScore = level(b).compareTo(level(a));
      if (byScore != 0) return byScore;
      final byHits = hits[b.product.id]!.compareTo(hits[a.product.id]!);
      if (byHits != 0) return byHits;
      final byScoreExact = b.score.compareTo(a.score);
      if (byScoreExact != 0) return byScoreExact;
      // Packs of one brand, cheapest first, so the card reads in order.
      return _price(a.product).compareTo(_price(b.product));
    });
    return close.take(limit).toList();
  }

  static double _price(Product p) =>
      p.defaultVariant?.sellingPrice ?? p.sellingPrice;

  /// How many spoken words appear in one of the product's names.
  int _hits(List<String> spoken, ProductCandidate c) {
    var best = 0;
    for (final e in _entries) {
      if (e.product.id != c.product.id) continue;
      var n = 0;
      for (final w in spoken) {
        final o = consonantOutline(w);
        if (e.words.contains(w) || (o.isNotEmpty && e.outline.contains(o))) {
          n++;
        }
      }
      best = math.max(best, n);
    }
    return best;
  }

  Map<String, ProductCandidate> _scoreAll(
    List<String> spokenWords, [
    String? asHeard,
  ]) {
    final best = <String, ProductCandidate>{};
    final learned = asHeard == null ? null : _learned[asHeard];
    final spokenOutline = [for (final w in spokenWords) consonantOutline(w)];
    // Outlines of very short words ("egg" = k) match too much to trust.
    final useOutline =
        spokenWords.join().length >= 4 && spokenOutline.join().length >= 3;
    final spokenShape = [for (final w in spokenWords) vowelShape(w)];
    final useShape = spokenShape.join().length >= 4;
    for (final e in _entries) {
      var s = phraseSimilarity(spokenWords, e.words);
      if (useOutline && e.outline.join().length >= 3) {
        s = math.max(s, phraseSimilarity(spokenOutline, e.outline) * 0.96);
      }
      // Same consonants with different vowels: ஆனியன் and onion.
      if (useShape && e.shape.join().length >= 4) {
        s = math.max(s, phraseSimilarity(spokenShape, e.shape) * 0.95);
      }
      final cur = best[e.product.id];
      if (cur == null || s > cur.score) {
        best[e.product.id] = ProductCandidate(e.product, s);
      }
    }
    // A remembered pick is used, unless another product's own name is a
    // near-exact match: a wrong tap once must not hide "ஆனியன்" = Onion.
    if (learned != null) {
      final rival = best.values
          .where((c) => c.product.id != learned.id)
          .fold<double>(0, (m, c) => math.max(m, c.score));
      final own = best[learned.id]?.score ?? 0;
      if (rival < overrideLearned || rival - own < 0.1) {
        best[learned.id] = ProductCandidate(learned, 1.0);
      }
    }
    return best;
  }

  /// Reads "த்ரீ ரோசஸ்" as the brand Three Roses rather than 3 of "roses",
  /// when a product with that number in its name matches clearly better.
  SpokenItem _absorbNumber(SpokenItem item, List<ProductCandidate> base) {
    if (item.leadingNumbers.isEmpty || _numbered.isEmpty) return item;
    final (key, _) = item.leadingNumbers.last;
    final token = numberToken(key);
    if (token == null) return item;
    final words = [token, ...item.nameWords];
    final alt = rank(words, limit: 1);
    if (alt.isEmpty) return item;
    final winner = alt.first;
    final hasNumber = _entries.any(
      (e) => e.product.id == winner.product.id && e.words.contains(token),
    );
    final baseTop = base.isEmpty ? 0.0 : base.first.score;
    if (!hasNumber || winner.score < baseTop + 0.02) return item;
    // "two three roses" = 2; "three roses rendu" = 2; "three roses" = 1.
    double? qty = item.trailingQuantity;
    if (qty == null && item.leadingNumbers.length > 1) {
      qty = item.leadingNumbers
          .take(item.leadingNumbers.length - 1)
          .fold<double>(1, (m, n) => m * n.$2);
    }
    return item.copyWith(nameWords: words, quantity: () => qty);
  }

  VoiceMatch match(SpokenItem spoken) {
    var item = spoken;
    var ranked = rank(item.nameWords, limit: 10);
    final absorbed = _absorbNumber(item, ranked);
    if (!identical(absorbed, item)) {
      item = absorbed;
      ranked = rank(item.nameWords, limit: 10);
    }
    // "AVT packet" / "black rose box": the list has separate items for the
    // packet and the box, so the spoken pack word picks among them.
    final pack = item.unit == null ? null : packTokenFor(item.unit!.code);
    if (pack != null && ranked.isNotEmpty) {
      final withPack = rank([...item.nameWords, pack], limit: 10);
      final packed = withPack.where(
        (c) => _entries.any(
          (e) => e.product.id == c.product.id && e.words.contains(pack),
        ),
      );
      if (packed.isNotEmpty &&
          packed.first.score >= withPack.first.score - 0.03 &&
          packed.first.score >= ranked.first.score - 0.1) {
        ranked = [
          ...packed,
          ...ranked.where(
            (c) => !packed.any((p) => p.product.id == c.product.id),
          ),
        ];
      }
    }
    // "36 ரூபாய் ஹமாம்": the shop's list has HAMAM Rs.10, Rs.36 and Rs.62,
    // so 36 rupees picks the soap, it is not 36 rupees' worth of it.
    var priceSure = false;
    final rs = item.rupees;
    if (rs != null && ranked.isNotEmpty) {
      final named = ranked
          .where((c) => _prices[c.product.id]?.contains(rs) ?? false)
          .toList();
      if (named.isNotEmpty) {
        ranked = [...named, ...ranked.where((c) => !named.contains(c))];
        priceSure = named.length == 1;
        item = item.copyWith(rupees: () => null);
      }
    }
    // Up to 8 when they tie (HAMAM Rs.10, Rs.36, Rs.62...), else 3.
    if (ranked.isNotEmpty) {
      final top = ranked.first.score;
      final ties = ranked.where((c) => c.score >= top - 0.02).length;
      final many = ties > 3 && top >= sureScore;
      ranked = ranked.take(many ? math.min(ties, 8) : 3).toList();
    }
    if (ranked.isEmpty) {
      return VoiceMatch(
        spoken: item,
        candidates: const [],
        product: null,
        variant: null,
        count: item.quantity ?? 1,
        needsConfirmation: true,
      );
    }
    final top = ranked.first;
    final second = ranked.length > 1 ? ranked[1].score : 0.0;
    final sure =
        top.score >= sureScore && (priceSure || top.score - second >= sureGap);
    final pick = pickVariant(top.product, item.quantity, item.unit);
    return VoiceMatch(
      spoken: item,
      candidates: ranked,
      product: top.product,
      variant: pick.variant,
      count: pick.count,
      needsConfirmation: !sure,
    );
  }

  /// Picks the selling unit and count for a spoken amount.
  ///
  /// * "anju chocolate" (no unit): 5 of the default variant.
  /// * "two packet chocolate": 2 of the PACKET variant.
  /// * "arai kilo kadalai": the 500 GRAM variant, count 1.
  /// * "rendu kilo kadalai" with a 1 KG variant: 1 KG, count 2.
  /// * "750 gram kadalai" with no fitting variant: loose 0.75 KG at the
  ///   product's per-KG price.
  static ({ProductVariant? variant, double count}) pickVariant(
    Product p,
    double? quantity,
    Unit? unit,
  ) {
    final qty = quantity ?? 1;
    final variants = p.variants;
    if (unit == null) {
      return (variant: p.defaultVariant, count: qty);
    }
    if (unit.family == UnitFamily.pack || unit == Unit.piece) {
      final same = variants.where((v) => v.unit == unit).toList()
        ..sort((a, b) => a.quantity.compareTo(b.quantity));
      if (same.isNotEmpty) return (variant: same.first, count: qty);
      if (unit == Unit.piece) return (variant: p.defaultVariant, count: qty);
    }
    // Measured amount: work in the smallest unit of its family.
    final base = switch (unit.family) {
      UnitFamily.mass => Unit.gram,
      UnitFamily.volume => Unit.ml,
      UnitFamily.count => Unit.piece,
      UnitFamily.pack => unit,
    };
    final amount = unit.convert(qty, base);
    if (amount == null) return (variant: p.defaultVariant, count: qty);

    final sized = <(ProductVariant, double)>[];
    for (final v in variants) {
      final s = v.sizeIn(base);
      if (s != null && s > 0) sized.add((v, s));
    }
    // Exact size: "arai kilo" -> the 500 GRAM variant.
    for (final (v, s) in sized) {
      if ((s - amount).abs() < 0.0001) return (variant: v, count: 1);
    }
    // Whole multiple of a size, largest size first: 2 KG -> 1 KG x 2.
    sized.sort((a, b) => b.$2.compareTo(a.$2));
    for (final (v, s) in sized) {
      final n = amount / s;
      if (n >= 1 && (n - n.roundToDouble()).abs() < 0.0001) {
        return (variant: v, count: n.roundToDouble());
      }
    }
    // Loose quantity in the stock unit.
    final loose = unit.convert(qty, p.stockUnit);
    if (loose != null) return (variant: null, count: loose);
    return (variant: p.defaultVariant, count: qty);
  }
}
