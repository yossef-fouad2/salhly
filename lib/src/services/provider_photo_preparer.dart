import 'dart:typed_data';
import 'dart:ui' as ui;

import '../data/models/provider_avatar.dart';
import '../data/models/verification_document.dart';
import '../utils/failure.dart';

class ProviderPhotoPreparer {
  const ProviderPhotoPreparer();

  Future<Uint8List> prepare(VerificationDocument photo) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(photo.bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width <= 0 ||
          height <= 0 ||
          width > 16384 ||
          height > 16384 ||
          width * height > 40 * 1000 * 1000) {
        throw const ServerFailure('provider.errors.avatar_photo');
      }
      codec = await descriptor.instantiateCodec(
        targetWidth: width >= height && width > 512 ? 512 : null,
        targetHeight: height > width && height > 512 ? 512 : null,
      );
      image = (await codec.getNextFrame()).image;
      // A pixel-only copy excludes EXIF/GPS and original file metadata.
      final encoded = await image.toByteData(format: ui.ImageByteFormat.png);
      if (encoded == null ||
          encoded.lengthInBytes == 0 ||
          encoded.lengthInBytes > ProviderAvatar.maxBytes) {
        throw const ServerFailure('provider.errors.avatar_photo');
      }
      return Uint8List.fromList(
        encoded.buffer.asUint8List(
          encoded.offsetInBytes,
          encoded.lengthInBytes,
        ),
      ).asUnmodifiableView();
    } catch (_) {
      throw const ServerFailure('provider.errors.avatar_photo');
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }
}
