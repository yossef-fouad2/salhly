import 'package:equatable/equatable.dart';

/// Customer-visible professional fields only. No credentials or contact data.
class OfferProvider extends Equatable {
  const OfferProvider({
    required this.id,
    required this.bio,
    required this.serviceAreas,
    required this.verified,
    this.sample = false,
  });

  factory OfferProvider.fromJson(Map<String, dynamic> json) => OfferProvider(
    id: json['provider_id'] as String,
    bio: json['bio'] as String,
    serviceAreas: List<String>.unmodifiable(json['service_areas'] as List),
    verified: json['verified'] as bool,
  );

  final String id;
  final String bio;
  final List<String> serviceAreas;
  final bool verified;
  final bool sample;

  @override
  List<Object> get props => [id, bio, serviceAreas, verified, sample];
}
