import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:salahly/src/data/models/provider_avatar.dart';
import 'package:salahly/src/data/models/verification_document.dart';
import 'package:salahly/src/services/provider_photo_preparer.dart';
import 'package:salahly/src/utils/failure.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const preparer = ProviderPhotoPreparer();
  final photoFailure = throwsA(
    isA<Failure>()
        .having(
          (failure) => failure.message,
          'message',
          'provider.errors.avatar_photo',
        )
        .having((failure) => failure.error, 'raw error', isNull),
  );

  for (final dimensions in [(1024, 768), (768, 1024), (512, 512), (32, 24)]) {
    test('decodes $dimensions into PNG within 512px and 1MB', () async {
      final (width, height) = dimensions;
      final source = await _png(width, height);
      final photo = VerificationDocument.fromBytes(source);

      final prepared = await preparer.prepare(photo);
      final decoded = await _decode(prepared);

      expect(VerificationDocument.fromBytes(prepared).mimeType, 'image/png');
      expect(max(decoded.width, decoded.height), min(max(width, height), 512));
      expect(decoded.width, lessThanOrEqualTo(width));
      expect(decoded.height, lessThanOrEqualTo(height));
      expect(decoded.width / decoded.height, closeTo(width / height, 0.005));
      expect(prepared, isNotEmpty);
      expect(prepared.length, lessThanOrEqualTo(ProviderAvatar.maxBytes));
      expect(photo.bytes, orderedEquals(source));
      expect(() => prepared[0] = 0, throwsUnsupportedError);
    });
  }

  test('copies pixels without original EXIF, GPS or text metadata', () async {
    const privateMetadata = 'GPS Latitude 30.04 Longitude 31.24 private photo';
    final png = await _png(4, 3);
    final source = Uint8List.fromList([
      ...png.sublist(0, 33),
      ..._chunk('eXIf', ascii.encode(privateMetadata)),
      ..._chunk('tEXt', ascii.encode('Comment\x00$privateMetadata')),
      ...png.sublist(33),
    ]);
    final photo = VerificationDocument.fromBytes(source);

    final prepared = await preparer.prepare(photo);
    final decoded = await _decode(prepared);

    expect((decoded.width, decoded.height), (4, 3));
    expect(decoded.pixels, orderedEquals((await _decode(png)).pixels));
    expect(latin1.decode(prepared), isNot(contains(privateMetadata)));
    expect(latin1.decode(prepared), isNot(contains('eXIf')));
    expect(latin1.decode(prepared), isNot(contains('tEXt')));
    expect(photo.bytes, orderedEquals(source));
    expect(latin1.decode(photo.bytes), contains(privateMetadata));
  });

  test(
    'a high-entropy 512px photo remains a decodable PNG below 1MB',
    () async {
      final random = Random(42);
      final pixels = Uint8List(512 * 512 * 4);
      for (var offset = 0; offset < pixels.length; offset += 4) {
        pixels[offset] = random.nextInt(256);
        pixels[offset + 1] = random.nextInt(256);
        pixels[offset + 2] = random.nextInt(256);
        pixels[offset + 3] = 255;
      }
      final decoded = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        pixels,
        512,
        512,
        ui.PixelFormat.rgba8888,
        decoded.complete,
      );
      final image = await decoded.future;
      late Uint8List png;
      try {
        final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        png = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
      expect(png.length, greaterThan(512 * 1024));

      final prepared = await preparer.prepare(
        VerificationDocument.fromBytes(png),
      );

      expect(prepared.length, lessThanOrEqualTo(ProviderAvatar.maxBytes));
      final result = await _decode(prepared);
      expect((result.width, result.height), (512, 512));
      expect(result.pixels, orderedEquals(pixels));
    },
  );

  test('rejects a PNG signature without image data', () async {
    final photo = VerificationDocument.fromBytes(
      Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    );
    await expectLater(preparer.prepare(photo), photoFailure);
  });

  test('rejects a truncated valid PNG before returning any pixels', () async {
    final png = await _png(8, 6);
    final photo = VerificationDocument.fromBytes(
      Uint8List.fromList(png.sublist(0, 41)),
    );
    await expectLater(preparer.prepare(photo), photoFailure);
  });

  test('rejects an invalid JPEG payload despite its valid signature', () async {
    final photo = VerificationDocument.fromBytes(
      Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 0, 2, 0xff, 0xd9]),
    );
    await expectLater(preparer.prepare(photo), photoFailure);
  });

  for (final dimensions in [(0, 1), (16385, 1), (1, 16385), (8000, 8000)]) {
    test('rejects unsafe encoded dimensions $dimensions', () async {
      final png = await _png(1, 1);
      final header = Uint8List.fromList(png.sublist(16, 29));
      ByteData.sublistView(header)
        ..setUint32(0, dimensions.$1)
        ..setUint32(4, dimensions.$2);
      final photo = VerificationDocument.fromBytes(
        Uint8List.fromList([
          ...png.sublist(0, 8),
          ..._chunk('IHDR', header),
          ...png.sublist(33),
        ]),
      );
      await expectLater(preparer.prepare(photo), photoFailure);
    });
  }
}

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xff456789), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Future<({int width, int height, Uint8List pixels})> _decode(
  Uint8List png,
) async {
  final codec = await ui.instantiateImageCodec(png);
  ui.Image? image;
  try {
    image = (await codec.getNextFrame()).image;
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    return (
      width: image.width,
      height: image.height,
      pixels: Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      ),
    );
  } finally {
    image?.dispose();
    codec.dispose();
  }
}

Uint8List _chunk(String type, List<int> data) {
  final typeAndData = [...ascii.encode(type), ...data];
  var crc = 0xffffffff;
  for (final byte in typeAndData) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  final result = Uint8List(data.length + 12);
  final view = ByteData.sublistView(result);
  view.setUint32(0, data.length);
  result.setRange(4, result.length - 4, typeAndData);
  view.setUint32(result.length - 4, crc ^ 0xffffffff);
  return result;
}
