import 'dart:async';
import 'dart:io';

import 'package:smart_kadai_printer/helper.dart';
import 'package:smart_kadai_printer/windows_printer.dart';

/// Smart Kadai Printer for the shop PC.
///
/// Started with `--background` when Windows starts: it waits quietly for
/// bills from the phones. Started from the desktop icon: it opens its
/// page in the browser (and starts itself first if it was not running).
Future<void> main(List<String> args) async {
  final background = args.contains('--background');
  final dir = _dataDir();
  final log = File('${dir.path}${Platform.pathSeparator}printer.log');
  await runZonedGuarded(
    () async {
      final helper = PrintHelper(
        WindowsPrinters(),
        settingsFile: File('${dir.path}${Platform.pathSeparator}settings.json'),
        pcName: Platform.localHostname,
      );
      try {
        await helper.start();
      } on SocketException {
        // Already running: just show its page.
        if (!background) _openPage();
        exit(0);
      }
      if (!background) _openPage();
    },
    (e, st) {
      try {
        log.writeAsStringSync(
          '${DateTime.now()} $e\n$st\n',
          mode: FileMode.append,
        );
      } on Object {
        // Nowhere to write: keep running.
      }
    },
  );
}

void _openPage() {
  // explorer.exe opens the default browser without a black window.
  Process.start('explorer.exe', ['http://localhost:$helperPort/']);
}

/// C:\ProgramData\SmartKadaiPrinter (shared by every Windows user),
/// else the user's own AppData.
Directory _dataDir() {
  final env = Platform.environment;
  for (final base in [
    env['ProgramData'],
    env['APPDATA'],
    Directory.systemTemp.path,
  ]) {
    if (base == null || base.isEmpty) continue;
    final d = Directory('$base${Platform.pathSeparator}SmartKadaiPrinter');
    try {
      d.createSync(recursive: true);
      final probe = File('${d.path}${Platform.pathSeparator}.w')
        ..writeAsStringSync('');
      probe.deleteSync();
      return d;
    } on Object {
      // Try the next place.
    }
  }
  return Directory.systemTemp;
}
