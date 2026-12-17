import 'dart:typed_data';

import 'package:equatable/equatable.dart';

class ProviderAvatar extends Equatable {
  const ProviderAvatar({this.url, this.bytes});

  static const bucket = 'provider-avatars';
  static const maxBytes = 1024 * 1024;

  final String? url;
  final Uint8List? bytes;

  @override
  bool get stringify => false;

  @override
  List<Object?> get props => [url, bytes];
}
