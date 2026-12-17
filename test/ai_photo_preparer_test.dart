import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/services/ai_photo_preparer.dart';
import 'package:salahly/src/utils/failure.dart';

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

Future<(int, int)> _size(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return (descriptor.width, descriptor.height);
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const preparer = AiPhotoPreparer();
  final photoFailure = throwsA(
    isA<Failure>()
        .having((failure) => failure.message, 'message', 'ai.errors.photo')
        .having((failure) => failure.error, 'raw error', isNull),
  );

  for (final dimensions in [(1600, 400), (320, 1600), (32, 24)]) {
    test(
      'fits PNG $dimensions inside 1280 without upscaling or changing input',
      () async {
        final (width, height) = dimensions;
        final original = await _png(width, height);
        final photo = RequestPhotoInput.fromBytes(original);
        final prepared = await preparer.prepare(photo);
        final output = prepared.bytes;
        final (newWidth, newHeight) = await _size(output);
        expect(prepared.mimeType, 'image/png');
        expect(newWidth, lessThanOrEqualTo(1280));
        expect(newHeight, lessThanOrEqualTo(1280));
        expect(newWidth, lessThanOrEqualTo(width));
        expect(newHeight, lessThanOrEqualTo(height));
        expect(newWidth / newHeight, closeTo(width / height, 0.005));
        expect(output.length, lessThanOrEqualTo(AiPhotoPreparer.maxBytes));
        expect(photo.bytes, original);
        expect(photo.sizeBytes, original.length);
        expect(photo.mimeType, 'image/png');
        if (max(width, height) > 1280) {
          expect(max(newWidth, newHeight), 1280);
        } else {
          expect((newWidth, newHeight), dimensions);
        }
      },
    );
  }

  test('reencodes PNG pixels without EXIF/GPS or text metadata', () async {
    const metadata = 'private EXIF GPS Latitude 30.04 Longitude 31.24 filename';
    final source = await _png(4, 3);
    final original = Uint8List.fromList([
      ...source.sublist(0, 33),
      ..._chunk('eXIf', ascii.encode(metadata)),
      ..._chunk('tEXt', ascii.encode('Comment\x00$metadata')),
      ...source.sublist(33),
    ]);
    final photo = RequestPhotoInput.fromBytes(original);
    final prepared = await preparer.prepare(photo);
    final output = prepared.bytes;
    expect(await _size(output), (4, 3));
    expect(latin1.decode(output), isNot(contains(metadata)));
    expect(latin1.decode(output), isNot(contains('eXIf')));
    expect(latin1.decode(output), isNot(contains('tEXt')));
    expect(photo.bytes, original);
    expect(latin1.decode(photo.bytes), contains(metadata));
  });

  for (final dimensions in [(1536, 192), (192, 1536), (32, 24)]) {
    test(
      'returns decodable, aspect-preserving pixels for JPEG $dimensions',
      () async {
        final (width, height) = dimensions;
        final pixels = img.Image(width: width, height: height)
          ..clear(img.ColorRgb8(192, 72, 30));
        final original = img.encodeJpg(pixels, quality: 92);
        final photo = RequestPhotoInput.fromBytes(original);
        final prepared = await preparer.prepare(photo);

        expect(photo.bytes, original);
        expect(photo.mimeType, 'image/jpeg');
        expect(prepared.mimeType, kIsWeb ? 'image/png' : 'image/jpeg');
        if (!kIsWeb) expect(prepared.bytes.take(3), [0xff, 0xd8, 0xff]);
        final decoded = (kIsWeb
            ? img.decodePng(prepared.bytes)
            : img.decodeJpg(prepared.bytes))!;
        expect(
          max(decoded.width, decoded.height),
          min(kIsWeb ? 1280 : 1024, max(width, height)),
        );
        expect(decoded.width / decoded.height, closeTo(width / height, 0.001));
        final pixel = decoded.getPixel(decoded.width ~/ 2, decoded.height ~/ 2);
        expect(pixel.r, closeTo(192, 5));
        expect(pixel.g, closeTo(72, 5));
        expect(pixel.b, closeTo(30, 5));
        expect(
          prepared.bytes.length,
          lessThanOrEqualTo(AiPhotoPreparer.maxBytes),
        );
      },
    );
  }

  test(
    'strips JPEG EXIF, retaining the complete original attachment',
    () async {
      const marker = 'synthetic-camera-location';
      final pixels = img.Image(width: 32, height: 24);
      pixels.exif.imageIfd.imageDescription = marker;
      final original = img.encodeJpg(pixels);
      final photo = RequestPhotoInput.fromBytes(original);
      final prepared = await preparer.prepare(photo);

      expect(latin1.decode(original), contains('Exif\x00\x00'));
      expect(latin1.decode(original), contains(marker));
      expect(latin1.decode(prepared.bytes), isNot(contains('Exif\x00\x00')));
      expect(latin1.decode(prepared.bytes), isNot(contains(marker)));
      expect(await _size(prepared.bytes), (32, 24));
      expect(photo.bytes, original);
    },
  );

  test(
    'textured native JPEG is under 48 KiB and a third of its pixel PNG',
    () async {
      final random = Random(4);
      final pixels = img.Image(width: 256, height: 192);
      for (final pixel in pixels) {
        pixel.setRgb(
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        );
      }
      final source = img.encodeJpg(pixels, quality: 90);
      // Compare the same decoded source pixels at the same output dimensions.
      final pixelPng = img.encodePng(img.decodeJpg(source)!);
      final jpeg = await preparer.prepare(RequestPhotoInput.fromBytes(source));
      final png = await preparer.prepare(RequestPhotoInput.fromBytes(pixelPng));
      expect(jpeg.mimeType, 'image/jpeg');
      expect(png.mimeType, 'image/png');
      expect(await _size(jpeg.bytes), (256, 192));
      expect(await _size(png.bytes), (256, 192));
      expect(png.bytes.length, greaterThan(64 * 1024));
      expect(png.bytes.length, lessThanOrEqualTo(AiPhotoPreparer.maxBytes));
      expect(jpeg.bytes.length, lessThan(48 * 1024));
      expect(jpeg.bytes.length, lessThan(png.bytes.length ~/ 3));
    },
    skip: kIsWeb,
  );

  test('rejects a two-frame PNG before fetching any frame', () async {
    final pixels = img.Image(width: 8, height: 8);
    pixels.addFrame().clear(img.ColorRgb8(20, 40, 60));
    final photo = RequestPhotoInput.fromBytes(img.encodePng(pixels));
    final probe = await ui.instantiateImageCodec(photo.bytes);
    final frameCount = probe.frameCount;
    probe.dispose();
    if (kIsWeb && frameCount == 1) {
      markTestSkipped('This web codec exposes only a static PNG.');
      return;
    }
    expect(frameCount, 2);
    final onCreate = ui.Image.onCreate;
    var frames = 0;
    ui.Image.onCreate = (image) {
      frames++;
      onCreate?.call(image);
    };
    addTearDown(() => ui.Image.onCreate = onCreate);
    await expectLater(preparer.prepare(photo), photoFailure);
    expect(frames, 0);
  });

  test(
    'rejects a signature-only corrupt source with a sanitized failure',
    () async {
      final photo = RequestPhotoInput.fromBytes(
        Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
      );
      await expectLater(preparer.prepare(photo), photoFailure);
    },
  );

  for (final dimensions in [(20000, 1), (8000, 8000)]) {
    test('rejects dimension bomb $dimensions before pixel decoding', () async {
      final png = await _png(1, 1);
      final header = Uint8List.fromList(png.sublist(16, 29));
      ByteData.sublistView(header)
        ..setUint32(0, dimensions.$1)
        ..setUint32(4, dimensions.$2);
      final bomb = Uint8List.fromList([
        ...png.sublist(0, 8),
        ..._chunk('IHDR', header),
        ...png.sublist(33),
      ]);
      final photo = RequestPhotoInput.fromBytes(bomb);
      await expectLater(preparer.prepare(photo), photoFailure);
    });
  }
}
