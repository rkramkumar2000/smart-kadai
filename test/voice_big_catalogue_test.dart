import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/billing/bill.dart';
import 'package:smart_kadai/catalogue/product_import.dart';
import 'package:smart_kadai/data/database.dart';
import 'package:smart_kadai/data/shop_repository.dart';
import 'package:smart_kadai/voice/catalogue_name.dart';
import 'package:smart_kadai/voice/phonetic.dart';
import 'package:smart_kadai/voice/product_matcher.dart';
import 'package:smart_kadai/voice/utterance_parser.dart';

/// Rows copied from a real shop's product list: prices and sizes inside the
/// names, Tamil digits, the same item entered twice, many look-alikes.
const _sheet = '''English name,Tamil name,Tanglish name,Category,Brand,Stock unit,Size,Size unit,Selling price,Purchase price,Barcode,Stock,Minimum stock,Wholesale price
HAMAM -Rs.36,36ரூ.ஹமாம்100G,,,,PIECE,1,PIECE,33,32,8909106080614,,,33
HAMAM -Rs.10,10ரூ.ஹமாம்,,,,PIECE,1,PIECE,9.35,8.9,8909106059214,,,9.2
HAMAM -Rs.62,62ரூ.ஹமாம்150G,,,,PIECE,1,PIECE,59,57,8909106059191,,,58
LUX ROSE -Rs.40,40ரூ.லக்ஸ்,,,,PIECE,1,PIECE,37,36,8901030539749,,,37
LUX ROSE - Rs.40,40ரூ.லக்ஸ்,,,,PIECE,1,PIECE,37,36,8901030539750,,,37
THREE ROSES (NC) - Rs.10,10ரூ.3.ரோஸ்(என்.சி),,,,PIECE,1,PIECE,9,8.7,8901030987328,,,8.9
THREE ROSES 100GM(NC)-RS.100,100G.N.C.திரிரோஸ்,,,,PIECE,1,PIECE,95,93.5,8901030987335,,,94
THREE ROSES 250GM(NC) - RS.245,1/4KG.N.C.திரிரோஸ்,,,,PIECE,1,PIECE,235,229,8901030987342,,,232
BLACK ROSE -Rs.12,12ரூ.ப்ளாக்.ரோஸ்,,,,PIECE,1,PIECE,10,8,815865000115,,,9
VIVAL SOAP - Rs.26 ROSE,26ரூ.விவல்சோப்,,,,PIECE,1,PIECE,24,23,8901725937218,,,23.5
RAJAM SUKKU COFFEE-RS.10,10ரூ.ராஜம்.சுக்கு.காபி,,,,PIECE,1,PIECE,9,7.8,8906031882993,,,8.4
SUKKU MITTAI JAR-RS-1,ரூ.சுக்கு.மிட்டாய்,,,,PIECE,1,PIECE,120,115,8906031882375,,,120
SUKKU ATTAI - Rs.5,5ரூ.சுக்கு.அட்டை,,,,PIECE,1,PIECE,45,41,hc10,,,45
PARLE G BISCUT - Rs.3,3ரூ.பார்லேஜி.BISCUT,,,,PIECE,1,PIECE,2.8,2.6,pg3,,,2.7
7UP 2.25LTR RS.100,2.25லிட்.7UP,,,,PIECE,1,PIECE,95,90,7up225,,,92
COLGATE 100G RS.73,1௦௦கி.கோல்கட்,,,,PIECE,1,PIECE,70,66,cg100,,,68
0 TTER 7BITES,5ரூ.சாக்லேட்.BOX(3௦),,,,PIECE,1,PIECE,140,130,7bites,,,135
VIBUTHI - Rs.3,3ரூ.விபூதி,,,,PIECE,1,PIECE,3,2.5,vib3,,,2.8
D.S.PODI,டி.எஸ்.பொடி,,,,PIECE,1,PIECE,160,150,dsp,,,155
BLACK ROSE BOX - Rs.60,12ரூ.ப்ளாக்.ரோஸ்.BOX,,,,PIECE,1,PIECE,44,40,815865000122,,,44
1 T0 3 NOODLES RS.10,1௦ரூ.1டு3.நூடுல்ஸ்,,,,PIECE,1,PIECE,9,8,n13,,,8.5
''';

void main() {
  late AppState s;
  late ProductMatcher m;
  final parser = UtteranceParser();

  setUp(() {
    s = AppState(ShopRepository(AppDatabase.inMemory())..seedIfEmpty());
    s.importProducts(s.readProductSheet(parseCsv(_sheet)));
    m = ProductMatcher(s.products);
  });

  VoiceMatch hear(String text) => m.match(parser.parse(text).single);
  List<String> names(VoiceMatch v) => [
    for (final c in v.candidates) c.product.nameEn,
  ];

  test('shop names are cleaned of prices, sizes and notes', () {
    final a = cleanCatalogueName('THREE ROSES 100GM(NC)-RS.100');
    expect(a.words, ['#3', wordKey('roses')]);
    expect(a.prices, {100});
    final b = cleanCatalogueName('10ரூ.3.ரோஸ்(என்.சி)');
    expect(b.words, ['#3', wordKey('ரோஸ்')]);
    expect(b.prices, {10});
    expect(cleanCatalogueName('1௦௦கி.கோல்கட்').words, [wordKey('கோல்கட்')]);
    expect(cleanCatalogueName('100G.N.C.திரிரோஸ்').words, [
      wordKey('திரிரோஸ்'),
    ]);
    expect(cleanCatalogueName('SUKKU MITTAI JAR-RS-1').prices, {1});
    // The G of PARLE G is said "ஜி".
    expect(cleanCatalogueName('PARLE G BISCUT - Rs.3').words, [
      wordKey('parle'),
      wordKey('ஜி'),
      wordKey('biscut'),
    ]);
  });

  test('"த்ரீ ரோசஸ் டீ" is the brand Three Roses, not 3 of something', () {
    final v = hear('த்ரீ ரோசஸ் டீ');
    expect(v.spoken.quantity, isNull);
    expect(v.count, 1);
    expect(v.candidates, isNotEmpty);
    for (final n in names(v)) {
      expect(n, contains('THREE ROSES'));
    }
    expect(names(v), isNot(contains('SUKKU MITTAI JAR-RS-1')));
  });

  test('a count around a numbered brand still counts', () {
    expect(hear('த்ரீ ரோசஸ் ரெண்டு').count, 2);
    expect(hear('ரெண்டு த்ரீ ரோசஸ்').count, 2);
    expect(hear('three roses').count, 1);
  });

  test('a number before an ordinary product is still the count', () {
    final v = hear('மூணு ஹமாம்');
    expect(v.count, 3);
    expect(names(v), everyElement(startsWith('HAMAM')));
    expect(names(v), hasLength(3));
  });

  test('"36 ரூபாய் ஹமாம்" picks the Rs.36 soap, one piece', () {
    final v = hear('36 ரூபாய் ஹமாம்');
    expect(v.needsConfirmation, isFalse);
    expect(v.product!.nameEn, 'HAMAM -Rs.36');
    expect(v.spoken.rupees, isNull);
    expect(v.count, 1);
  });

  test('the same item entered twice is offered once', () {
    final v = hear('லக்ஸ்');
    expect(names(v).where((n) => n.startsWith('LUX ROSE')), hasLength(1));
  });

  test('English brands said in Tamil letters', () {
    expect(hear('செவன் அப்').product!.nameEn, '7UP 2.25LTR RS.100');
    expect(hear('பார்லே ஜி பிஸ்கட்').product!.nameEn, 'PARLE G BISCUT - Rs.3');
    final sukku = hear('சுக்கு காபி');
    expect(sukku.product!.nameEn, 'RAJAM SUKKU COFFEE-RS.10');
    expect(sukku.needsConfirmation, isFalse);
  });

  test('billing by voice adds the one-piece Three Roses after a pick', () {
    s.handleSpoken('த்ரீ ரோசஸ் டீ', EntryMethod.voice);
    expect(s.pending, hasLength(1));
    final p = s.pending.single;
    s.confirm(p, p.candidates.first.product);
    expect(s.bill.lines.single.count, 1);
    // Next time the same words go straight on the bill.
    s.handleSpoken('த்ரீ ரோசஸ் டீ', EntryMethod.voice);
    expect(s.pending, isEmpty);
    expect(s.bill.lines.single.count, 2);
  });

  test('"7 பைட்" is the 7 Bites chocolate, not 7 of something', () {
    final v = hear('7 பைட்');
    expect(v.count, 1);
    expect(v.candidates.first.product.nameEn, '0 TTER 7BITES');
  });

  test('one misheard word does not hide the rest', () {
    final v = hear('மேஜிக் நூடுல்ஸ்');
    expect(v.candidates.first.product.nameEn, '1 T0 3 NOODLES RS.10');
    expect(v.needsConfirmation, isTrue);
  });

  test('a spoken box picks the box', () {
    final v = hear('பிளாக் ரோஸ் பாக்ஸ்');
    expect(v.candidates.first.product.nameEn, 'BLACK ROSE BOX - Rs.60');
  });
}
