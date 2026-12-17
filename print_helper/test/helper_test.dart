import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:smart_kadai_printer/helper.dart';
import 'package:test/test.dart';

class FakePrinters implements PrinterPort {
  FakePrinters(this.names, {this.def = ''});
  final List<String> names;
  final String def;
  final printed = <(String, List<int>)>[];
  Duration delay = Duration.zero;
  String? fail;

  @override
  List<String> list() => names;
  @override
  String defaultPrinter() => def;
  @override
  void send(String printer, Uint8List bytes, String jobName) {
    if (fail != null) throw StateError(fail!);
    if (delay > Duration.zero) sleep(delay);
    printed.add((printer, bytes));
  }
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('skp'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('which printer the bills go to', () {
    test('the TVS thermal printer, not the PDF printer or the default', () {
      expect(
        pickPrinter(
          ['Microsoft Print to PDF', 'HP LaserJet', 'TVS RP3200 Plus'],
          '',
          'HP LaserJet',
        ),
        'TVS RP3200 Plus',
      );
    });
    test('the owner\'s choice wins while it is installed', () {
      expect(
        pickPrinter(['HP LaserJet', 'TVS RP3200 Plus'], 'HP LaserJet', ''),
        'HP LaserJet',
      );
      expect(
        pickPrinter(['TVS RP3200 Plus'], 'Removed printer', ''),
        'TVS RP3200 Plus',
      );
    });
    test('no thermal printer: the Windows default', () {
      expect(pickPrinter(['A', 'B'], '', 'B'), 'B');
    });
  });

  group('over the network', () {
    late FakePrinters printers;
    late PrintHelper helper;
    late HttpClient client;
    late String base;

    setUp(() async {
      printers = FakePrinters(['Microsoft Print to PDF', 'TVS RP3200 Plus']);
      helper = PrintHelper(
        printers,
        settingsFile: File('${tmp.path}/settings.json'),
        pcName: 'SHOP-PC',
      );
      await helper.start(port: 0, address: InternetAddress.loopbackIPv4);
      base = 'http://127.0.0.1:${helper.port}';
      client = HttpClient();
    });
    tearDown(() async {
      client.close(force: true);
      await helper.stop();
    });

    Future<(int, String)> send(String path, List<int> body) async {
      final req = await client.postUrl(Uri.parse('$base$path'));
      req.add(body);
      final res = await req.close();
      return (res.statusCode, await utf8.decoder.bind(res).join());
    }

    test('a phone finds it with /hello', () async {
      final req = await client.getUrl(Uri.parse('$base/hello'));
      final res = await req.close();
      final m = jsonDecode(await utf8.decoder.bind(res).join()) as Map;
      expect(m['app'], helperTag);
      expect(m['pc'], 'SHOP-PC');
      expect(m['printer'], 'TVS RP3200 Plus');
    });

    test('a bill prints exactly as the phone sent it', () async {
      final bill = [0x1B, 0x40, 1, 2, 3, 0x1D, 0x56, 0x42, 0x00];
      final (status, body) = await send('/print?from=Owner&bill=12', bill);
      expect(status, 200, reason: body);
      expect(printers.printed.single.$1, 'TVS RP3200 Plus');
      expect(printers.printed.single.$2, bill);
      expect(helper.jobs.single.from, 'Owner');
      expect(helper.jobs.single.result, 'ok');
    });

    test(
      'bills from three phones at once print one by one, in order',
      () async {
        printers.delay = const Duration(milliseconds: 30);
        final all = await Future.wait([
          for (var i = 0; i < 9; i++)
            send('/print?from=Phone${i % 3}&bill=$i', [i]),
        ]);
        expect(all.every((r) => r.$1 == 200), isTrue);
        expect(printers.printed.map((p) => p.$2.single).toList()..sort(), [
          for (var i = 0; i < 9; i++) i,
        ]);
        // Printed in the order they reached the PC.
        final arrived = helper.jobs.reversed.map((j) => int.parse(j.bill));
        expect(printers.printed.map((p) => p.$2.single), arrived);
      },
    );

    test('a printer problem goes back to the phone', () async {
      printers.fail = 'The bill did not reach the printer.';
      final (status, body) = await send('/print', [1]);
      expect(status, 503);
      expect(jsonDecode(body)['error'], 'The bill did not reach the printer.');
    });

    test('the status page shows the printer and the last bill', () async {
      await send('/print?from=Staff 1&bill=7', [1]);
      final page = await helper.statusPage();
      expect(page, contains('TVS RP3200 Plus'));
      expect(page, contains('Staff 1'));
      expect(page, contains('Printed ✓'));
    });

    test('choosing another printer on the PC is remembered', () async {
      final req = await client.postUrl(Uri.parse('$base/choose'));
      req.followRedirects = false;
      req.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      );
      req.write(
        'printer=${Uri.encodeQueryComponent('Microsoft Print to PDF')}',
      );
      final res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, HttpStatus.seeOther);
      expect(helper.printer, 'Microsoft Print to PDF');
      final again = PrintHelper(
        printers,
        settingsFile: File('${tmp.path}/settings.json'),
      );
      expect(again.printer, 'Microsoft Print to PDF');
    });
  });

  test('test slip is ESC/POS ending in a cut', () {
    final t = testTicket('SHOP-PC');
    expect(t.sublist(0, 2), [0x1B, 0x40]);
    expect(t.sublist(t.length - 4), [0x1D, 0x56, 0x42, 0x00]);
  });
}
