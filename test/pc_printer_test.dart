import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kadai/app_state.dart';
import 'package:smart_kadai/billing/bill.dart';
import 'package:smart_kadai/data/database.dart';
import 'package:smart_kadai/data/shop_repository.dart';
import 'package:smart_kadai/printing/bill_printer.dart';
import 'package:smart_kadai/printing/escpos.dart';
import 'package:smart_kadai/printing/pc_printer.dart';

/// Stands in for "Smart Kadai Printer" on the shop PC.
class _FakePc {
  late HttpServer http;
  final received = <(Map<String, String>, Uint8List)>[];
  String? error;

  String get url => 'http://127.0.0.1:${http.port}';

  Future<void> start() async {
    http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((req) async {
      final res = req.response..headers.contentType = ContentType.json;
      if (req.uri.path == '/hello') {
        res.write(
          jsonEncode({
            'app': 'smart-kadai-printer',
            'pc': 'SHOP-PC',
            'printer': 'TVS RP3200 Plus',
          }),
        );
      } else if (req.uri.path == '/print') {
        final b = BytesBuilder();
        await for (final c in req) {
          b.add(c);
        }
        if (error != null) {
          res.statusCode = 503;
          res.write(jsonEncode({'error': error}));
        } else {
          received.add((req.uri.queryParameters, b.takeBytes()));
          res.write('{"ok":true}');
        }
      }
      await res.close();
    });
  }
}

void main() {
  late _FakePc pc;
  setUp(() async {
    pc = _FakePc();
    await pc.start();
  });
  tearDown(() => pc.http.close(force: true));

  test('USB printer not set up yet: nothing to print on', () {
    expect(
      phonePrinterTarget(
        windows: false,
        pcPrinter: '',
        kind: 'usb',
        usbId: '',
        btAddress: '',
      ),
      '',
    );
  });

  test('typed PC address', () {
    expect(pcUrl('192.168.1.5'), 'http://192.168.1.5:8687');
    expect(pcUrl(' http://192.168.1.5:8687/ '), 'http://192.168.1.5:8687');
    expect(pcUrl(''), '');
    expect(neighbours('192.168.1.23'), hasLength(253));
    expect(neighbours('192.168.1.23'), isNot(contains('192.168.1.23')));
  });

  test('finds the PC helper and nothing else', () async {
    final found = await helloPc(pc.url);
    expect(found?.pc, 'SHOP-PC');
    expect(found?.printer, 'TVS RP3200 Plus');
    expect(await helloPc('http://127.0.0.1:1'), isNull);
  });

  test(
    'the whole Tamil bill goes to the PC as ESC/POS, with phone and bill no',
    () async {
      final repo = ShopRepository(AppDatabase.inMemory())..seedIfEmpty();
      final s = AppState(repo);
      repo
        ..setSetting('print_direct', '1')
        ..setSetting('pc_printer_on', '1')
        ..setSetting('pc_printer_url', pc.url);
      final p = s.activeProducts.first;
      final bill = Bill()
        ..add(
          BillLine(
            product: p,
            variant: p.defaultVariant,
            count: 2,
            enteredBy: EntryMethod.tap,
          ),
        );
      final saved = SavedBill(
        number: 42,
        bill: bill,
        mode: PaymentMode.cash,
        at: DateTime(2026, 12, 17, 10, 30),
        cashier: 'Staff 1',
      );
      await printBillEscpos(s, saved, windows: false);
      final (query, bytes) = pc.received.single;
      expect(query['from'], 'Staff 1');
      expect(query['bill'], '42');
      // Exactly what direct printing sends to a USB or Bluetooth printer.
      final direct = await billEscpos(saved, shopHeader(s), BillPaper.roll80);
      expect(bytes, direct);
      expect(bytes.sublist(0, 2), [0x1B, 0x40]);
      expect(bytes.sublist(bytes.length - 4), [0x1D, 0x56, 0x42, 0x00]);
    },
  );

  test('a printer problem on the PC is shown on the phone', () async {
    pc.error = 'Printer "TVS RP3200 Plus" was not found.';
    await expectLater(
      sendToPc(pc.url, Uint8List.fromList([1])),
      throwsA(
        isA<PrinterException>().having(
          (e) => e.message,
          'message',
          contains('was not found'),
        ),
      ),
    );
  });

  group('PC not reached: the phone prints on its own printer', () {
    final sent = <String>[];
    Future<void> send(String t, Uint8List b) async {
      sent.add(t);
      if (t.startsWith(pcTarget)) {
        throw PrinterException('Could not reach the shop PC');
      }
    }

    setUp(sent.clear);

    test('prints on the phone and says so', () async {
      String? note;
      await printWithFallback(
        'pc:http://192.168.1.5:8687',
        'usb:1155:22339',
        Uint8List.fromList([1]),
        send: send,
        notice: (m) => note = m,
      );
      expect(sent, ['pc:http://192.168.1.5:8687', 'usb:1155:22339']);
      expect(note, contains("this phone's printer"));
    });

    test('PC answers: the phone printer is not used', () async {
      await printWithFallback(
        'pc:ok',
        'usb:1',
        Uint8List.fromList([1]),
        send: (t, b) async => sent.add(t),
      );
      expect(sent, ['pc:ok']);
    });

    test('no phone printer set up: the PC problem is shown', () async {
      await expectLater(
        printWithFallback(
          'pc:http://192.168.1.5:8687',
          '',
          Uint8List.fromList([1]),
          send: send,
        ),
        throwsA(isA<PrinterException>()),
      );
    });
  });

  test('PC switched off: a clear message', () async {
    await expectLater(
      sendToPc('http://127.0.0.1:1', Uint8List.fromList([1])),
      throwsA(
        isA<PrinterException>().having(
          (e) => e.message,
          'message',
          contains('Could not reach the shop PC'),
        ),
      ),
    );
  });
}
