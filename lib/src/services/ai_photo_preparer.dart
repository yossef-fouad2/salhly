import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../data/models/service_request.dart';
import '../utils/failure.dart';

final class PreparedAiPhoto {
  const PreparedAiPhoto({required this.bytes, this.mimeType = 'image/png'});

  final Uint8List bytes;
  final String mimeType;
}

typedef AiPhotoPreparation = Future<PreparedAiPhoto> Function(
  RequestPhotoInput,
);

typedef _FrameBytes = ({int width, int height, Uint8List bytes});

final class AiPhotoPreparer {
  const AiPhotoPreparer();

  static const maxBytes = 5 * 1024 * 1024;
  static const maxEdge = 1280;
  static const _maxJpegEdge = 1024;
  static const maxSourceEdge = 16384;
  static const maxSourcePixels = 40 * 1000 * 1000;

  Future<PreparedAiPhoto> prepare(RequestPhotoInput photo) async {
    try {
      if (photo.bytes.isEmpty || photo.bytes.length > maxBytes) {
        throw const ServerFailure('ai.errors.photo');
      }
      // On web, compute runs on the UI thread. Keep the codec's PNG encoder.
      final jpeg = !kIsWeb && photo.mimeType == 'image/jpeg';
      final frame = await _readFrame(photo.bytes, jpeg: jpeg);
      final bytes = jpeg ? await compute(_encodeJpeg, frame) : frame.bytes;
      if (bytes.isEmpty || bytes.length > maxBytes) {
        throw const ServerFailure('ai.errors.photo');
      }
      return PreparedAiPhoto(
        bytes: bytes.asUnmodifiableView(),
        mimeType: jpeg ? 'image/jpeg' : 'image/png',
      );
    } catch (_) {
      throw const ServerFailure('ai.errors.photo');
    }
  }

  static Future<_FrameBytes> _readFrame(
    Uint8List source, {
    required bool jpeg,
  }) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(source);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      // Inspect the header before allocating a decoded image, even when scaled.
      if (width <= 0 ||
          height <= 0 ||
          width > maxSourceEdge ||
          height > maxSourceEdge ||
          width * height > maxSourcePixels) {
        throw const ServerFailure('ai.errors.photo');
      }
      final edge = jpeg ? _maxJpegEdge : maxEdge;
      final scale = math.min(1, edge / math.max(width, height));
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (width * scale).round()),
        targetHeight: math.max(1, (height * scale).round()),
      );
      // Multi-frame codecs can ignore target dimensions. Never fetch a frame.
      if (codec.frameCount != 1) throw const ServerFailure('ai.errors.photo');
      image = (await codec.getNextFrame()).image;
      if (image.width > edge || image.height > edge) {
        throw const ServerFailure('ai.errors.photo');
      }
      final data = await image.toByteData(
        format: jpeg ? ui.ImageByteFormat.rawRgba : ui.ImageByteFormat.png,
      );
      if (data == null) throw const ServerFailure('ai.errors.photo');
      return (
        width: image.width,
        height: image.height,
        bytes: Uint8List.sublistView(data),
      );
    } finally {
      // Release native allocations before the JPEG worker receives the pixels.
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }
}

Uint8List _encodeJpeg(_FrameBytes frame) {
  final pixels = img.Image.fromBytes(
    width: frame.width,
    height: frame.height,
    bytes: frame.bytes.buffer,
    bytesOffset: frame.bytes.offsetInBytes,
    numChannels: 4,
  );
  return img.encodeJpg(pixels, quality: 80, chroma: img.JpegChroma.yuv420);
}
