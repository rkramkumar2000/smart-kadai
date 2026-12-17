import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'escpos.dart' show PrinterException;

/// Printing on the shop PC's printer through "Smart Kadai Printer", the
/// small helper installed on the PC. The phone draws the bill itself
/// (same Tamil bill as direct printing) and sends the printer bytes over
/// the shop Wi-Fi; the PC prints bills from all phones one by one.

/// The port the PC helper listens on.
const pcPrinterPort = 8687;

/// Target prefix for the shop PC printer; the rest is its address.
const pcTarget = 'pc:';

/// A shop PC found on the Wi-Fi.
class ShopPc {
  ShopPc(this.url, this.pc, this.printer);
  final String url;
  final String pc;
  final String printer;
}

/// Asks [url] whether it is the Smart Kadai Printer helper.
Future<ShopPc?> helloPc(
  String url, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final req = await client.getUrl(Uri.parse('$url/hello')).timeout(timeout);
    final res = await req.close().timeout(timeout);
    final m = jsonDecode(
      await utf8.decoder.bind(res).join().timeout(timeout),
    ) as Map<String, Object?>;
    if (m['app'] != 'smart-kadai-printer') return null;
    return ShopPc(url, '${m['pc'] ?? ''}', '${m['printer'] ?? ''}');
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// The address the owner typed ("192.168.1.5" or "192.168.1.5:8687") as
/// a helper URL.
String pcUrl(String typed) {
  var t = typed.trim();
  t = t.replaceFirst(RegExp(r'^https?://'), '');
  t = t.replaceAll(RegExp(r'/.*$'), '');
  if (t.isEmpty) return '';
  if (!t.contains(':')) t = '$t:$pcPrinterPort';
  return 'http://$t';
}

/// The other addresses on this phone's Wi-Fi to look for the PC on:
/// 192.168.1.1 to 192.168.1.254 for a phone at 192.168.1.23.
List<String> neighbours(String ip) {
  final p = ip.split('.');
  if (p.length != 4) return const [];
  final base = '${p[0]}.${p[1]}.${p[2]}';
  return [
    for (var i = 1; i < 255; i++)
      if ('$base.$i' != ip) '$base.$i',
  ];
}

/// Looks for the shop PC on the phone's Wi-Fi. Takes a few seconds.
Future<List<ShopPc>> findShopPcs() async {
  final mine = <String>[];
  try {
    for (final n in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      // Mobile data is not the shop network.
      if (RegExp(
        r'rmnet|ccmni|pdp|radio',
        caseSensitive: false,
      ).hasMatch(n.name)) {
        continue;
      }
      for (final a in n.addresses) {
        if (!a.isLoopback && !a.isLinkLocal) mine.add(a.address);
      }
    }
  } on Object {
    return const [];
  }
  // 192.168.137.1 is the PC itself when the phones join the PC's own
  // Windows Mobile Hotspot (no Wi-Fi router); look there first.
  final hosts = {
    '192.168.137.1',
    for (final ip in mine) ...neighbours(ip),
  }.where((h) => !mine.contains(h)).toList();
  final found = <ShopPc>[];
  // Knock on every address quickly, 64 at a time.
  for (var i = 0; i < hosts.length; i += 64) {
    final batch = hosts.skip(i).take(64);
    final open = await Future.wait([
      for (final h in batch)
        Socket.connect(
              h,
              pcPrinterPort,
              timeout: const Duration(milliseconds: 700),
            )
            .then((s) {
              s.destroy();
              return h;
            })
            .catchError((Object _) => ''),
    ]);
    for (final h in open.where((h) => h.isNotEmpty)) {
      final pc = await helloPc('http://$h:$pcPrinterPort');
      if (pc != null) found.add(pc);
    }
  }
  return found;
}

/// Sends the bill's printer bytes to the shop PC, which prints it after
/// any bills from other phones. Tries once more if the Wi-Fi drops.
Future<void> sendToPc(
  String url,
  Uint8List bytes, {
  String from = '',
  String bill = '',
}) async {
  Object? last;
  for (var attempt = 0; attempt < 2; attempt++) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri.parse('$url/print').replace(
        queryParameters: {
          if (from.isNotEmpty) 'from': from,
          if (bill.isNotEmpty) 'bill': bill,
        },
      );
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.binary;
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(const Duration(seconds: 30));
      final text = await utf8.decoder.bind(res).join();
      if (res.statusCode == 200) return;
      String why;
      try {
        why = '${(jsonDecode(text) as Map)['error']}';
      } on Object {
        why = 'error ${res.statusCode}';
      }
      // The PC answered: the printer has a problem, trying again won't help.
      throw PrinterException('Shop PC printer: $why');
    } on PrinterException {
      rethrow;
    } on Object catch (e) {
      last = e;
      await Future<void>.delayed(const Duration(seconds: 1));
    } finally {
      client.close(force: true);
    }
  }
  throw PrinterException(
    'Could not reach the shop PC ($last). Check that the PC is on, '
    '"Smart Kadai Printer" is running, and this phone is on the shop Wi-Fi.',
  );
}
