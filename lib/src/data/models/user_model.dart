import 'package:equatable/equatable.dart';

enum UserRole { customer, provider }

class AppUser extends Equatable {
  final String id;
  final String email;
  final String name;
  final UserRole role;
  final String? phone;
  final String? city;
  final bool isSecurityAdmin;

  const AppUser({
    required this.id,
    required this.email,
    required this.name,
    this.role = UserRole.customer,
    this.phone,
    this.city,
    this.isSecurityAdmin = false,
  });

  factory AppUser.fromProfile(
    Map<String, dynamic> json, {
    required String email,
    bool isSecurityAdmin = false,
  }) {
    return AppUser(
      id: json['id'] as String,
      email: email,
      name: json['full_name'] as String,
      role: UserRole.values.byName(json['role'] as String),
      phone: json['phone'] as String?,
      city: json['city'] as String?,
      isSecurityAdmin: isSecurityAdmin,
    );
  }

  AppUser withProfile({required String name, String? phone, String? city}) {
    return AppUser(
      id: id,
      email: email,
      name: name,
      role: role,
      phone: phone,
      city: city,
      isSecurityAdmin: isSecurityAdmin,
    );
  }

  @override
  List<Object?> get props => [
    id,
    email,
    name,
    role,
    phone,
    city,
    isSecurityAdmin,
  ];
}
