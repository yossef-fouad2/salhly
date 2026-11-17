import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

import '../utils/failure.dart';
import '../utils/task_runner.dart';
import '../utils/typedefs.dart';

class RequestLocation {
  const RequestLocation({this.city = '', this.address = ''});
  final String city;
  final String address;

  static String canonicalCity(String value) {
    final trimmed = value.trim();
    return const {
          'cairo',
          'cairo governorate',
          'القاهرة',
          'محافظة القاهرة',
        }.contains(trimmed.toLowerCase())
        ? 'Cairo'
        : trimmed;
  }

  factory RequestLocation.fromPlacemark(Placemark place) {
    String first(List<String?> values) => values
        .map((value) => value?.trim() ?? '')
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    final city = canonicalCity(
      first([
        place.locality,
        place.subAdministrativeArea,
        place.administrativeArea,
      ]),
    );
    final road = place.thoroughfare?.trim() ?? '';
    final number = place.subThoroughfare?.trim() ?? '';
    final address = road.isNotEmpty
        ? [number, road].where((part) => part.isNotEmpty).join(' ')
        : first([place.street]);
    return RequestLocation(city: city, address: address);
  }
}

class RequestLocationDevice {
  bool get supported =>
      !kIsWeb &&
      const [
        TargetPlatform.android,
        TargetPlatform.iOS,
      ].contains(defaultTargetPlatform);
  Future<bool> serviceEnabled() => Geolocator.isLocationServiceEnabled();
  Future<LocationPermission> checkPermission() => Geolocator.checkPermission();
  Future<LocationPermission> requestPermission() =>
      Geolocator.requestPermission();
  Future<Position> position() => Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.high,
      timeLimit: Duration(seconds: 15),
    ),
  );
  Future<List<Placemark>> placemarks(Position position) =>
      placemarkFromCoordinates(position.latitude, position.longitude);
}

class RequestLocationService {
  RequestLocationService({RequestLocationDevice? device})
    : _device = device ?? RequestLocationDevice();
  static final instance = RequestLocationService();
  final RequestLocationDevice _device;

  FutureEither<RequestLocation> locate({
    bool Function()? isActive,
  }) => runTask(() async {
    void checkActive() {
      if (isActive?.call() == false) {
        throw const ServerFailure('requests.device_location.cancelled');
      }
    }

    try {
      checkActive();
      if (!_device.supported) {
        throw const ServerFailure('requests.device_location.unsupported');
      }
      if (!await _device.serviceEnabled().timeout(const Duration(seconds: 5))) {
        throw const ServerFailure('requests.device_location.disabled');
      }
      checkActive();
      var permission = await _device.checkPermission().timeout(
        const Duration(seconds: 5),
      );
      checkActive();
      if (permission == LocationPermission.denied) {
        permission = await _device.requestPermission().timeout(
          const Duration(seconds: 60),
        );
      }
      checkActive();
      if (permission == LocationPermission.deniedForever) {
        throw const ServerFailure('requests.device_location.denied_forever');
      }
      if (permission == LocationPermission.denied) {
        throw const ServerFailure('requests.device_location.denied');
      }
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        throw const ServerFailure('requests.device_location.failed');
      }
      final position = await _device.position().timeout(
        const Duration(seconds: 20),
      );
      checkActive();
      List<Placemark> places;
      try {
        places = await _device
            .placemarks(position)
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        throw const ServerFailure('requests.device_location.geocoding');
      }
      checkActive();
      final result = places.isEmpty
          ? const RequestLocation()
          : RequestLocation.fromPlacemark(places.first);
      if (result.city.isEmpty && result.address.isEmpty) {
        throw const ServerFailure('requests.device_location.geocoding');
      }
      return result;
    } on Failure {
      rethrow;
    } on TimeoutException {
      throw const ServerFailure('requests.device_location.timeout');
    } on LocationServiceDisabledException {
      throw const ServerFailure('requests.device_location.disabled');
    } catch (_) {
      // Never pass native exception payloads (possibly coordinates) to logs.
      throw const ServerFailure('requests.device_location.failed');
    }
  });
}
