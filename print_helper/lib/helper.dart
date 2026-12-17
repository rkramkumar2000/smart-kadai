import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The port the phones send bills to. The full Smart Kadai PC app uses
/// 8686, so both can run on the same PC.
const helperPort = 8687;

/// What `/hello` answers, so a phone knows it found this helper.
const helperTag = 'smart-kadai-printer';

/// The printers on this PC and a way to send raw bytes to one. On Windows
/// this is the print spooler; tests use a fake.
abstract class PrinterPort {
  /// Names of the printers installed on this PC.
  List<String> list();

  /// The Windows default printer, or empty.
  String defaultPrinter();

  /// Sends [bytes] to [printer] as they are (ESC/POS from the phone).
  /// Throws with a message for the shop owner when it fails.
  void send(String printer, Uint8List bytes, String jobName);
}

/// One bill (or test) that came in, for the list on the status page.
class PrintJob {
  PrintJob(this.at, this.from, this.bill, this.size);
  final DateTime at;
  final String from;
  final String bill;
  final int size;

  /// Empty while waiting, 'ok' when printed, else the problem.
  String result = '';
}

/// Picks the bill printer: the one the owner chose, else a thermal or
/// receipt printer (TVS, Epson TM, "POS"...), else the Windows default.
String pickPrinter(List<String> printers, String saved, String fallback) {
  if (saved.isNotEmpty && printers.contains(saved)) return saved;
  final thermal = RegExp(
    r'tvs|rp ?3\d\d\d|pos|thermal|receipt|80 ?mm|58 ?mm|tm-?t|retsol|xprinter|epson tm',
    caseSensitive: false,
  );
  final skip = RegExp(r'pdf|xps|onenote|fax', caseSensitive: false);
  for (final p in printers) {
    if (thermal.hasMatch(p) && !skip.hasMatch(p)) return p;
  }
  if (fallback.isNotEmpty) return fallback;
  return printers.where((p) => !skip.hasMatch(p)).firstOrNull ?? '';
}

/// Receives bills from the phones over the shop Wi-Fi and prints them one
/// after another, in the order they arrive, on one printer.
class PrintHelper {
  PrintHelper(this.printers, {required this.settingsFile, this.pcName = ''});

  final PrinterPort printers;
  final File settingsFile;
  final String pcName;

  final List<PrintJob> jobs = [];
  HttpServer? _http;
  Future<void> _queue = Future.value();

  int get port => _http?.port ?? helperPort;

  /// The printer chosen on the status page, if any.
  String get savedPrinter {
    try {
      final m = jsonDecode(settingsFile.readAsStringSync()) as Map;
      return '${m['printer'] ?? ''}';
    } on Object {
      return '';
    }
  }

  set savedPrinter(String name) {
    try {
      settingsFile.parent.createSync(recursive: true);
      settingsFile.writeAsStringSync(jsonEncode({'printer': name}));
    } on Object {
      // Not saved: the helper still uses it until the PC restarts.
    }
    _sessionPrinter = name;
  }

  String? _sessionPrinter;

  List<String> _list() {
    try {
      return printers.list();
    } on Object {
      return const [];
    }
  }

  /// The printer bills go to now.
  String get printer {
    final list = _list();
    String def;
    try {
      def = printers.defaultPrinter();
    } on Object {
      def = '';
    }
    return pickPrinter(list, _sessionPrinter ?? savedPrinter, def);
  }

  /// Starts listening. Throws [SocketException] when another copy of the
  /// helper is already running.
  Future<void> start({int port = helperPort, InternetAddress? address}) async {
    _http = await HttpServer.bind(address ?? InternetAddress.anyIPv4, port);
    _http!.listen(_handle, onError: (_) {});
  }

  Future<void> stop() async {
    await _http?.close(force: true);
    _http = null;
  }

  /// Prints [bytes] after the bills already waiting. Completes with 'ok' or
  /// the problem.
  Future<String> enqueue(Uint8List bytes, String from, String bill) {
    final job = PrintJob(DateTime.now(), from, bill, bytes.length);
    jobs.insert(0, job);
    if (jobs.length > 50) jobs.removeLast();
    final done = Completer<String>();
    _queue = _queue.then((_) async {
      final name = printer;
      try {
        if (name.isEmpty) {
          throw StateError(
            'No printer on this PC. Connect the printer and install its driver.',
          );
        }
        printers.send(
          name,
          bytes,
          bill.isEmpty ? 'Smart Kadai bill' : 'Smart Kadai bill $bill',
        );
        job.result = 'ok';
      } on Object catch (e) {
        job.result = _clean(e);
      }
      done.complete(job.result);
    });
    return done.future;
  }

  static String _clean(Object e) {
    final s = '$e';
    for (final p in ['Bad state: ', 'Exception: ']) {
      if (s.startsWith(p)) return s.substring(p.length);
    }
    return s;
  }

  bool _local(HttpRequest req) =>
      req.connectionInfo?.remoteAddress.isLoopback ?? false;

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      final q = req.uri.queryParameters;
      if (path == '/hello') {
        _json(res, {
          'app': helperTag,
          'pc': pcName,
          'printer': printer,
          'version': 1,
        });
      } else if (path == '/print' && req.method == 'POST') {
        final body = await _readAll(req);
        if (body.isEmpty) {
          res.statusCode = 400;
          _json(res, {'error': 'Empty bill'});
        } else {
          final r = await enqueue(body, q['from'] ?? 'Phone', q['bill'] ?? '');
          if (r != 'ok') res.statusCode = 503;
          _json(res, r == 'ok' ? {'ok': true} : {'error': r});
        }
      } else if (path == '/choose' && req.method == 'POST' && _local(req)) {
        final form = Uri.splitQueryString(await utf8.decoder.bind(req).join());
        savedPrinter = form['printer'] ?? '';
        _redirect(res);
      } else if (path == '/test' && req.method == 'POST' && _local(req)) {
        await enqueue(testTicket(pcName), 'This PC', 'test');
        _redirect(res);
      } else if (path == '/' || path == '/index.html') {
        res.headers.contentType = ContentType.html;
        res.write(await statusPage());
      } else {
        res.statusCode = 404;
        _json(res, {'error': 'Not found'});
      }
    } on Object catch (e) {
      res.statusCode = 500;
      _json(res, {'error': '$e'});
    }
    await res.close();
  }

  static Future<Uint8List> _readAll(HttpRequest req) async {
    final b = BytesBuilder(copy: false);
    await for (final chunk in req) {
      b.add(chunk);
      if (b.length > 8 * 1024 * 1024) throw StateError('Bill too large');
    }
    return b.takeBytes();
  }

  static void _json(HttpResponse res, Object body) {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
  }

  static void _redirect(HttpResponse res) {
    res.statusCode = HttpStatus.seeOther;
    res.headers.set(HttpHeaders.locationHeader, '/');
  }

  /// This PC's addresses on the shop network, for typing into a phone if
  /// it does not find the PC by itself.
  static Future<List<String>> addresses() async {
    try {
      final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
      return [
        for (final n in list)
          if (!RegExp(
            r'vethernet|virtual|vmware|docker|vbox|loopback',
            caseSensitive: false,
          ).hasMatch(n.name))
            for (final a in n.addresses)
              if (!a.isLoopback && !a.isLinkLocal) a.address,
      ];
    } on Object {
      return const [];
    }
  }

  /// The page the desktop icon opens: is it working, which printer,
  /// the last bills, a test print.
  Future<String> statusPage() async {
    String esc(String s) => const HtmlEscape().convert(s);
    final list = _list();
    final now = printer;
    final ips = await addresses();
    String time(DateTime d) =>
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final rows = StringBuffer();
    for (final j in jobs.take(20)) {
      final ok = j.result == 'ok';
      final state = j.result.isEmpty
          ? 'Printing…'
          : ok
          ? 'Printed ✓'
          : 'Not printed: ${esc(j.result)}';
      rows.writeln(
        '<tr><td>${time(j.at)}</td><td>${esc(j.from)}</td>'
        '<td>${j.bill == 'test' ? 'Test' : esc(j.bill)}</td>'
        '<td class="${ok ? 'ok' : 'bad'}">$state</td></tr>',
      );
    }
    final options = StringBuffer();
    for (final p in list) {
      options.writeln(
        '<option value="${esc(p)}"${p == now ? ' selected' : ''}>${esc(p)}</option>',
      );
    }
    return '''<!DOCTYPE html>
<html lang="ta"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="refresh" content="10">
<title>Smart Kadai Printer</title>
<style>
body{font-family:"Segoe UI","Nirmala UI",sans-serif;margin:0;background:#f4f6f4;color:#1b1f1b}
main{max-width:720px;margin:0 auto;padding:24px}
h1{font-size:26px;margin:0 0 4px}
.card{background:#fff;border-radius:12px;padding:18px 20px;margin:14px 0;box-shadow:0 1px 3px #0002}
.big{font-size:22px;font-weight:600}
.ok{color:#1b7f3a}.bad{color:#b3261e}
.ta{color:#555;font-size:15px}
select,button{font-size:17px;padding:8px 12px;border-radius:8px}
button{background:#1b7f3a;color:#fff;border:0;cursor:pointer}
table{width:100%;border-collapse:collapse;font-size:15px}
td,th{text-align:left;padding:6px 4px;border-bottom:1px solid #eee}
code{font-size:18px;background:#eef;padding:2px 6px;border-radius:6px}
</style></head><body><main>
<h1>Smart Kadai Printer</h1>
<div class="ta">கடை கணினி அச்சுப்பொறி</div>
<div class="card">
${now.isEmpty ? '<div class="big bad">No printer found · அச்சுப்பொறி இல்லை</div><p>Switch on the printer, check its USB cable, and install its driver.</p>' : '<div class="big ok">Ready · தயார் ✓</div><p>Bills from all phones print on <b>${esc(now)}</b>, one after another.<br><span class="ta">எல்லா போன்களின் பில்களும் இங்கே வரிசையாக அச்சாகும்.</span></p>'}
<p>You can close this window. The printer keeps working, and starts by itself when the PC is switched on.<br>
<span class="ta">இந்த சாளரத்தை மூடலாம். கணினி ஆன் ஆனதும் தானாக இயங்கும்.</span></p>
</div>
<div class="card">
<b>Printer · அச்சுப்பொறி</b>
<form method="post" action="/choose" style="margin-top:8px">
<select name="printer" onchange="this.form.submit()">$options</select>
</form>
<form method="post" action="/test" style="margin-top:12px">
<button>Print a test · சோதனை அச்சு</button>
</form>
</div>
<div class="card">
<b>Connect a phone · போனை இணைக்க</b>
<p>On the phone: <b>Settings → Direct printing → Shop PC → Find PC</b>.
The phone must be on the same Wi-Fi as this PC.<br>
<span class="ta">போனில்: அமைப்பு → Shop PC → Find PC. போனும் கணினியும் ஒரே Wi-Fi-ல் இருக்க வேண்டும்.</span></p>
${ips.isEmpty ? '<p class="bad">This PC is not on a network.</p>' : '<p>If the phone does not find it, type this address on the phone: ${ips.map((i) => '<code>${esc(i)}</code>').join(' or ')}</p>'}
</div>
<div class="card"><b>Last bills · கடைசி பில்கள்</b>
${jobs.isEmpty ? '<p class="ta">No bills yet today.</p>' : '<table><tr><th>Time</th><th>From</th><th>Bill</th><th></th></tr>$rows</table>'}
</div>
</main></body></html>''';
  }
}

/// A short ESC/POS test slip in plain printer text, then a cut.
Uint8List testTicket(String pcName) {
  final out = BytesBuilder()
    ..add([0x1B, 0x40]) // reset
    ..add([0x1B, 0x61, 0x01]) // centre
    ..add([0x1D, 0x21, 0x11]) // double size
    ..add(ascii.encode('Smart Kadai\n'))
    ..add([0x1D, 0x21, 0x00])
    ..add(ascii.encode('Printer is ready\n'))
    ..add(
      ascii.encode(
        '${pcName.replaceAll(RegExp(r'[^\x20-\x7E]'), '')}\n'
        'Bills from the phones will print here.\n',
      ),
    )
    ..add([0x1B, 0x64, 0x04]) // feed
    ..add([0x1D, 0x56, 0x42, 0x00]); // cut
  return out.toBytes();
}
