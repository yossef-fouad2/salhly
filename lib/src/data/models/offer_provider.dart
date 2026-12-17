import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// Customer-visible professional fields only. No credentials or contact data.
class OfferProvider extends Equatable {
  const OfferProvider({
    required this.id,
    required this.bio,
    required this.serviceAreas,
    required this.verified,
    this.sample = false,
    this.avatarUrl,
    this.avatarBytes,
    this.averageRating,
    this.reviewCount,
  });

  factory OfferProvider.fromJson(
    Map<String, dynamic> json, {
    String? avatarUrl,
  }) => OfferProvider(
    id: json['provider_id'] as String,
    bio: json['bio'] as String,
    serviceAreas: List<String>.unmodifiable(json['service_areas'] as List),
    verified: json['verified'] as bool,
    avatarUrl: avatarUrl,
    averageRating: (json['average_rating'] as num?)?.toDouble(),
    reviewCount: json['review_count'] as int?,
  );

  final String id;
  final String bio;
  final List<String> serviceAreas;
  final bool verified;
  final bool sample;
  final String? avatarUrl;
  final Uint8List? avatarBytes;
  final double? averageRating;
  final int? reviewCount;

  bool get hasRating =>
      averageRating != null &&
      averageRating!.isFinite &&
      averageRating! >= 1 &&
      averageRating! <= 5 &&
      (reviewCount ?? 0) > 0;

  @override
  List<Object?> get props => [
    id,
    bio,
    serviceAreas,
    verified,
    sample,
    avatarUrl,
    avatarBytes,
    averageRating,
    reviewCount,
  ];
}
