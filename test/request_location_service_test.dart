import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:salahly/src/services/request_location_service.dart';

class _Device extends RequestLocationDevice {
  _Device({this.permission = LocationPermission.whileInUse});
  LocationPermission permission;
  bool enabled = true;
  bool requested = false;
  List<Placemark> result = const [];
  Completer<Position>? pendingPosition;

  @override
  bool get supported => true;
  @override
  Future<bool> serviceEnabled() async => enabled;
  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<LocationPermission> requestPermission() async {
    requested = true;
    return permission;
  }

  @override
  Future<Position> position() =>
      pendingPosition?.future ?? Future.error('missing');
  @override
  Future<List<Placemark>> placemarks(Position position) async => result;
}

Position _position() => Position(
  longitude: 31.2,
  latitude: 30.04,
  timestamp: DateTime.now(),
  accuracy: 5,
  altitude: 10,
  heading: 0,
  speed: 0,
  speedAccuracy: 0,
  altitudeAccuracy: 1,
  headingAccuracy: 1,
);

void main() {
  test('forever denied never prompts again and empty geocoding never invents address', () async {
    final blocked = _Device(permission: LocationPermission.deniedForever);
    final blockedResult = await RequestLocationService(device: blocked)
        .locate();
    expect(blocked.requested, isFalse);
    expect(
      blockedResult
          .swap()
          .getOrElse((_) => throw StateError('missing'))
          .message,
      'requests.device_location.denied_forever',
    );
    final empty = _Device()
      ..pendingPosition = (Completer()..complete(_position()));
    final result = await RequestLocationService(device: empty).locate();
    expect(
      result.swap().getOrElse((_) => throw StateError('missing')).message,
      'requests.device_location.geocoding',
    );
  });

  test('placemark locality wins over Cairo administration and house number needs road', () {
    final location = RequestLocation.fromPlacemark(
      const Placemark(
        locality: 'Giza',
        administrativeArea: 'Cairo',
        subThoroughfare: '5',
        name: 'Apartment 6',
      ),
    );
    expect(location.city, 'Giza');
    expect(location.address, isEmpty);
  });
  test('normalizes Cairo Arabic without rewriting another locality', () {
    expect(RequestLocation.canonicalCity('القاهرة'), 'Cairo');
    expect(RequestLocation.canonicalCity('Cairo Governorate'), 'Cairo');
    expect(RequestLocation.canonicalCity('Giza'), 'Giza');
  });

  test('requests denied permission only after explicit locate', () async {
    final device = _Device(permission: LocationPermission.denied);
    device.pendingPosition = Completer()..complete(_position());
    final result = await RequestLocationService(device: device).locate();
    expect(device.requested, isTrue);
    expect(result.isLeft(), isTrue);
  });

  test('partial geocoding returns only available fields', () async {
    final device = _Device();
    device.pendingPosition = Completer()..complete(_position());
    device.result = [const Placemark(locality: 'القاهرة')];
    final result = await RequestLocationService(device: device).locate();
    expect(result.getOrElse((_) => throw StateError('failed')).city, 'Cairo');
    expect(
      result.getOrElse((_) => throw StateError('failed')).address,
      isEmpty,
    );
  });

  test('disabled services map to a manual fallback error', () async {
    final device = _Device()..enabled = false;
    final result = await RequestLocationService(device: device).locate();
    expect(
      result.swap().getOrElse((_) => throw StateError('missing')).message,
      'requests.device_location.disabled',
    );
  });
}
