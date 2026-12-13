import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kadai/printing/escpos.dart';

void main() {
  group('where a direct-printed bill goes', () {
    test('PC uses the chosen Windows printer', () {
      expect(
        phonePrinterTarget(
          windows: true,
          pcPrinter: 'TVS RP 3200 Plus',
          kind: 'usb',
          usbId: '1:2',
          btAddress: 'AA',
        ),
        'TVS RP 3200 Plus',
      );
    });

    test('phone with USB cable printer', () {
      expect(
        phonePrinterTarget(
          windows: false,
          pcPrinter: '',
          kind: 'usb',
          usbId: '1155:22339',
          btAddress: 'AA:BB',
        ),
        'usb:1155:22339',
      );
    });

    test('phone set up before USB keeps its Bluetooth printer', () {
      expect(
        phonePrinterTarget(
          windows: false,
          pcPrinter: '',
          kind: '',
          usbId: '',
          btAddress: 'AA:BB',
        ),
        'AA:BB',
      );
    });
  });

  test('80 mm bill is 576 dots wide in ESC/POS raster, then cut', () {
    const w = 576, h = 3;
    final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
    // One black dot at the top-left.
    rgba[0] = rgba[1] = rgba[2] = 0;
    final out = escposFromPixels(rgba, w, h);
    expect(out.sublist(0, 2), [0x1B, 0x40]);
    expect(out.sublist(2, 10), [0x1D, 0x76, 0x30, 0x00, 72, 0, 3, 0]);
    expect(out[10], 0x80);
    expect(out.sublist(out.length - 4), [0x1D, 0x56, 0x42, 0x00]);
  });
}
