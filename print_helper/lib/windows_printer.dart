import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'helper.dart';

/// The Windows print spooler: lists printers and sends raw ESC/POS bytes,
/// skipping the driver's page drawing (works with the printer's own
/// driver or "Generic / Text Only").
class WindowsPrinters implements PrinterPort {
  WindowsPrinters() : _lib = DynamicLibrary.open('winspool.drv');
  final DynamicLibrary _lib;

  @override
  List<String> list() {
    final enumPrinters = _lib.lookupFunction<_EnumC, _EnumD>('EnumPrintersW');
    const flags = 0x2 | 0x4; // PRINTER_ENUM_LOCAL | PRINTER_ENUM_CONNECTIONS
    return using((arena) {
      final needed = arena<Uint32>();
      final count = arena<Uint32>();
      enumPrinters(flags, nullptr, 4, nullptr, 0, needed, count);
      if (needed.value == 0) return <String>[];
      final buf = arena<Uint8>(needed.value);
      if (enumPrinters(flags, nullptr, 4, buf, needed.value, needed, count) ==
          0) {
        return <String>[];
      }
      final info = buf.cast<_PrinterInfo4>();
      return [
        for (var i = 0; i < count.value; i++)
          (info + i).ref.name.toDartString(),
      ];
    });
  }

  @override
  String defaultPrinter() {
    final get = _lib.lookupFunction<_DefC, _DefD>('GetDefaultPrinterW');
    return using((arena) {
      final size = arena<Uint32>()..value = 512;
      final buf = arena<Uint16>(512).cast<Utf16>();
      if (get(buf, size) == 0) return '';
      return buf.toDartString();
    });
  }

  @override
  void send(String printer, Uint8List bytes, String jobName) {
    final open = _lib.lookupFunction<_OpenC, _OpenD>('OpenPrinterW');
    final startDoc = _lib.lookupFunction<_StartDocC, _StartDocD>(
      'StartDocPrinterW',
    );
    final startPage = _lib.lookupFunction<_HandleC, _HandleD>(
      'StartPagePrinter',
    );
    final write = _lib.lookupFunction<_WriteC, _WriteD>('WritePrinter');
    final endPage = _lib.lookupFunction<_HandleC, _HandleD>('EndPagePrinter');
    final endDoc = _lib.lookupFunction<_HandleC, _HandleD>('EndDocPrinter');
    final close = _lib.lookupFunction<_HandleC, _HandleD>('ClosePrinter');

    using((arena) {
      final handle = arena<IntPtr>();
      if (open(printer.toNativeUtf16(allocator: arena), handle, nullptr) == 0) {
        throw StateError('Printer "$printer" was not found.');
      }
      final h = handle.value;
      try {
        final doc = arena<_DocInfo1>();
        doc.ref
          ..docName = jobName.toNativeUtf16(allocator: arena)
          ..outputFile = nullptr
          ..datatype = 'RAW'.toNativeUtf16(allocator: arena);
        if (startDoc(h, 1, doc) == 0) {
          throw StateError('The printer did not accept the bill.');
        }
        startPage(h);
        final buf = arena<Uint8>(bytes.length);
        buf.asTypedList(bytes.length).setAll(0, bytes);
        final written = arena<Uint32>();
        final ok = write(h, buf, bytes.length, written);
        endPage(h);
        endDoc(h);
        if (ok == 0 || written.value != bytes.length) {
          throw StateError('The bill did not reach the printer.');
        }
      } finally {
        close(h);
      }
    });
  }
}

final class _PrinterInfo4 extends Struct {
  external Pointer<Utf16> name;
  external Pointer<Utf16> server;
  @Uint32()
  external int attributes;
}

final class _DocInfo1 extends Struct {
  external Pointer<Utf16> docName;
  external Pointer<Utf16> outputFile;
  external Pointer<Utf16> datatype;
}

typedef _EnumC =
    Int32 Function(
      Uint32,
      Pointer<Utf16>,
      Uint32,
      Pointer<Uint8>,
      Uint32,
      Pointer<Uint32>,
      Pointer<Uint32>,
    );
typedef _EnumD =
    int Function(
      int,
      Pointer<Utf16>,
      int,
      Pointer<Uint8>,
      int,
      Pointer<Uint32>,
      Pointer<Uint32>,
    );
typedef _DefC = Int32 Function(Pointer<Utf16>, Pointer<Uint32>);
typedef _DefD = int Function(Pointer<Utf16>, Pointer<Uint32>);
typedef _OpenC = Int32 Function(Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>);
typedef _OpenD = int Function(Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>);
typedef _StartDocC = Uint32 Function(IntPtr, Uint32, Pointer<_DocInfo1>);
typedef _StartDocD = int Function(int, int, Pointer<_DocInfo1>);
typedef _HandleC = Int32 Function(IntPtr);
typedef _HandleD = int Function(int);
typedef _WriteC =
    Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>);
typedef _WriteD = int Function(int, Pointer<Uint8>, int, Pointer<Uint32>);
