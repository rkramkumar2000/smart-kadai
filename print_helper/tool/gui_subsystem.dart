import 'dart:io';
import 'dart:typed_data';

/// Marks a Windows .exe as a window program, so it starts without a black
/// console window: `dart run tool/gui_subsystem.dart SmartKadaiPrinter.exe`.
void main(List<String> args) {
  final file = File(args.single);
  final bytes = file.readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  final pe = data.getUint32(0x3C, Endian.little);
  if (data.getUint32(pe, Endian.little) != 0x00004550) {
    stderr.writeln('Not a Windows program: ${file.path}');
    exit(1);
  }
  // Optional header starts 24 bytes after "PE\0\0"; Subsystem is at 68.
  final at = pe + 24 + 68;
  final was = data.getUint16(at, Endian.little);
  data.setUint16(at, 2, Endian.little); // IMAGE_SUBSYSTEM_WINDOWS_GUI
  file.writeAsBytesSync(bytes);
  stdout.writeln('Subsystem $was -> 2 in ${file.path}');
}
