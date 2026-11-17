import 'package:flutter_test/flutter_test.dart';
import 'package:salahly/src/data/models/inspection_dispatch.dart';
import 'package:salahly/src/data/models/matching.dart';
import 'package:salahly/src/data/models/marketplace.dart';
import 'package:salahly/src/data/repositories/inspection_dispatch_repository.dart';

import 'maintenance_fixtures.dart' as fixture;

const _point = DispatchPoint(latitude: 30.041234, longitude: 31.235678);
final _invalid = throwsA(
  anyOf(isA<FormatException>(), isA<TypeError>(), isA<StateError>()),
);

void main() {
  group('Precise manual dispatch input', () {
    test('preserves precision independently of two-decimal discovery', () {
      expect(DispatchPoint.tryParse('30.041234', '31.235678'), _point);
      expect(_point.toJson(), {'latitude': 30.041234, 'longitude': 31.235678});
      expect(
        const MatchingQuery(
          requestId: fixture.applianceId,
          latitude: '30.041234',
          longitude: '31.235678',
        ).parsedLatitude,
        isNull,
      );
      expect(DispatchPoint.tryParse('-90', '180')!.valid, isTrue);
      expect(
        DispatchPoint.tryParse('\u0663\u0660\u066b\u0660\u0664', '31.24'),
        const DispatchPoint(latitude: 30.04, longitude: 31.24),
      );
    });

    for (final input in [
      'NaN',
      'Infinity',
      '1e1',
      '91',
      '',
      '30,04',
      '30.123456789',
    ]) {
      test('rejects malformed latitude $input', () {
        expect(DispatchPoint.tryParse(input, '31.235678'), isNull);
      });
    }

    test('nonfinite and out-of-range JSON points fail closed', () {
      for (final latitude in [
        double.nan,
        double.infinity,
        -91,
        '30.04',
        null,
      ]) {
        expect(
          () => DispatchPoint.fromJson({
            'latitude': latitude,
            'longitude': 31.24,
          }),
          _invalid,
        );
      }
      expect(
        () => DispatchPoint.fromJson(const {'latitude': 30, 'longitude': 181}),
        _invalid,
      );
    });

    test('sanitized summary is distinct from private evidence and requires both consents', () {
      final draft = _draft(summary: ' Public washer problem ');
      expect(draft.validate(), isNull);
      expect(draft.toInput()['summary'], 'Public washer problem');
      expect(
        draft.toInput()['description'],
        'Private evidence with household details.',
      );
      expect(
        draft.toInput().keys,
        unorderedEquals([
          'appliance_id',
          'summary',
          'description',
          'city',
          'address',
          'latitude',
          'longitude',
          'location_consent',
          'disclosure_consent',
        ]),
      );
      expect(
        _draft(locationConsent: false).validate(),
        'dispatch.errors.consent',
      );
      expect(
        _draft(disclosureConsent: false).validate(),
        'dispatch.errors.consent',
      );
      expect(_draft(summary: 'x' * 241).validate(), 'dispatch.errors.summary');
      expect(
        _draft(description: 'x' * 3001).validate(),
        'dispatch.errors.description',
      );
      expect(_draft(id: 'not-a-uuid').validate(), 'dispatch.errors.invalid');
      expect(draft.toString(), isNot(contains('Private')));
    });

    test(
      'retained intent deeply freezes the original input and stable operation',
      () {
        final input = _draft().toInput();
        final payload = <String, Object?>{
          'p_request_id': fixture.id(900),
          'p_input': input,
        };
        final intent = InspectionDispatchIntent(
          userId: fixture.customerId,
          name: 'submit_inspection_request',
          operationId: fixture.operationId,
          payload: payload,
        );
        input['summary'] = 'Changed after the uncertain write';
        payload.clear();
        expect((intent.payload['p_input'] as Map)['summary'], _draft().summary);
        expect(intent.params['p_operation_id'], fixture.operationId);
        expect(
          () => (intent.payload['p_input'] as Map).clear(),
          throwsUnsupportedError,
        );
        expect(() => intent.params.clear(), throwsUnsupportedError);
        expect(intent.toString(), isNot(contains(_draft().address)));
      },
    );
  });

  group('Immutable dispatch wire contracts', () {
    test(
      'request, offer and visit snapshots round trip without sharing maps',
      () {
        final request = InspectionRequest.fromJson(_request());
        final offer = InspectionOffer.fromJson(_offer());
        final visit = InspectionVisit.fromJson(_visit());
        expect(InspectionRequest.fromJson(request.toJson()), request);
        expect(InspectionOffer.fromJson(offer.toJson()), offer);
        expect(InspectionVisit.fromJson(visit.toJson()), visit);
        expect(request.point, _point);
        expect(offer.fee, visit.fee);
        expect(offer.fee.isSample, isFalse);
        expect(offer.toJson().keys, isNot(contains('address')));
        expect(offer.toString(), isNot(contains('Private')));
      },
    );

    for (final amount in [
      0,
      -1,
      QuoteDraft.maxAmountMinor + 1,
      1.5,
      double.nan,
      '20000',
      null,
    ]) {
      test('rejects invalid integer minor-unit fee $amount', () {
        expect(
          () =>
              InspectionFeeSnapshot.fromJson({..._fee(), 'fee_minor': amount}),
          _invalid,
        );
      });
    }

    test('trusted enable revisions advance without changing the frozen input revision', () {
      for (final revision in [1, 2, 42, 2147483647]) {
        expect(
          InspectionRequest.fromJson({
            ..._request(),
            'config_revision': revision,
          }).configRevision,
          revision,
        );
      }
      for (final revision in [0, -1, 2147483648, 1.5, '2', null]) {
        expect(
          () => InspectionRequest.fromJson({
            ..._request(),
            'config_revision': revision,
          }),
          _invalid,
        );
      }
      expect(
        () => InspectionRequest.fromJson({..._request(), 'input_revision': 2}),
        _invalid,
      );
    });

    test('currency, terms, revision, identifiers and flags are strict', () {
      for (final entry in <String, Object?>{
        'currency': 'USD',
        'revision': 1,
        'rate_version_id': '',
        'inclusions': 'short',
        'exclusions': ' untrimmed ',
        'is_sample': 'false',
      }.entries) {
        expect(
          () => InspectionFeeSnapshot.fromJson({
            ..._fee(),
            entry.key: entry.value,
          }),
          _invalid,
        );
      }
      expect(
        () => InspectionOffer.fromJson({
          ..._offer(),
          'id': 'provider@example.com',
        }),
        _invalid,
      );
      expect(
        () => InspectionRequest.fromJson({..._request(), 'input_revision': 2}),
        _invalid,
      );
      expect(
        () => InspectionRequest.fromJson({
          ..._request(),
          'location_consent': false,
        }),
        _invalid,
      );
      expect(
        () => InspectionRequest.fromJson({
          ..._request(),
          'disclosure_consent': false,
        }),
        _invalid,
      );
    });

    for (final field in [
      'latitude',
      'longitude',
      'address',
      'description',
      'customer_id',
      'appliance_id',
    ]) {
      test('preapproval offers reject private $field even if null', () {
        expect(
          () => InspectionOffer.fromJson({..._offer(), field: null}),
          _invalid,
        );
      });
    }

    test('later travel, payment and completion states are not implemented', () {
      for (final status in [
        'en_route',
        'arrived',
        'inspecting',
        'completed',
        'paid',
        'stopped',
      ]) {
        expect(
          () => InspectionVisit.fromJson({..._visit(), 'status': status}),
          _invalid,
        );
      }
      expect(
        () => InspectionOffer.fromJson({..._offer(), 'status': 'confirmed'}),
        _invalid,
      );
      expect(
        () => InspectionRequest.fromJson({..._request(), 'status': 'assigned'}),
        _invalid,
      );
      expect(InspectionRequestStatus.needsRetry.isSearching, isTrue);
      expect(InspectionRequestStatus.noMatch.isSearching, isFalse);
      expect(InspectionRequestStatus.confirmed.isSearching, isFalse);
    });

    test('lease identity and deadlines cannot be fabricated', () {
      expect(
        () => InspectionOffer.fromJson({..._offer(), 'claim_token': null}),
        _invalid,
      );
      expect(
        () =>
            InspectionOffer.fromJson({..._offer(), 'reservation_until': null}),
        _invalid,
      );
      expect(
        () => InspectionOffer.fromJson({..._offer(), 'status': 'pending'}),
        _invalid,
      );
      expect(
        () => InspectionOffer.fromJson({..._offer(), 'wave': 4}),
        _invalid,
      );
      expect(
        () => InspectionOffer.fromJson({
          ..._offer(),
          'distance_km': double.infinity,
        }),
        _invalid,
      );
      expect(
        () => InspectionOffer.fromJson({..._offer(), 'distance_km': -1}),
        _invalid,
      );
      expect(
        () => InspectionRequest.fromJson({
          ..._request(),
          'created_at': '2026-11-14T12:00:00',
        }),
        _invalid,
      );
      final offer = InspectionOffer.fromJson(_offer());
      expect(
        offer.reservedAt(fixture.instant.add(const Duration(seconds: 89))),
        isTrue,
      );
      expect(
        offer.reservedAt(fixture.instant.add(const Duration(seconds: 90))),
        isFalse,
      );
    });

    test('cancelled providers can receive only redacted visit detail', () {
      final json = {
        ..._visit(),
        'status': 'cancelled',
        'description': null,
        'address': null,
        'cancelled_at': fixture.instant.toIso8601String(),
      };
      expect(InspectionVisit.fromJson(json).address, isNull);
      expect(
        () => InspectionVisit.fromJson({...json, 'status': 'confirmed'}),
        _invalid,
      );
      expect(
        () => InspectionVisit.fromJson({..._visit(), 'latitude': 30.04}),
        _invalid,
      );
    });

    test(
      'dashboard collections are immutable and duplicate resources fail',
      () {
        final json = _dashboard();
        final state = InspectionDispatchState.fromJson(json);
        expect(() => state.requests.clear(), throwsUnsupportedError);
        expect(() => state.offers.clear(), throwsUnsupportedError);
        expect(() => state.visits.clear(), throwsUnsupportedError);
        expect(() => state.events.clear(), throwsUnsupportedError);
        expect(InspectionDispatchState.fromJson(state.toJson()), state);
        expect(
          () => InspectionDispatchState.fromJson({
            ...json,
            'requests': [_request(), _request()],
          }),
          _invalid,
        );
        expect(
          () => InspectionDispatchState.fromJson({
            ...json,
            'offers': [_offer(), _offer()],
          }),
          _invalid,
        );
        expect(
          () => InspectionDispatchState.fromJson({
            ...json,
            'visits': [
              _visit(),
              {..._visit(), 'id': fixture.id(999)},
            ],
          }),
          _invalid,
        );
        expect(
          () => InspectionDispatchState.fromJson({...json, 'events': null}),
          _invalid,
        );
        expect(state.toString(), isNot(contains(_draft().address)));
      },
    );
  });

  test('freshness includes 60 seconds, rejects the future, and offline purges points', () {
    final presence = InspectionPresence(
      providerId: fixture.providerId,
      online: true,
      observedAt: fixture.instant,
      point: _point,
    );
    expect(presence.freshAt(fixture.instant), isTrue);
    expect(
      presence.freshAt(fixture.instant.add(const Duration(seconds: 60))),
      isTrue,
    );
    expect(
      presence.freshAt(
        fixture.instant.add(const Duration(seconds: 60, microseconds: 1)),
      ),
      isFalse,
    );
    expect(
      presence.freshAt(fixture.instant.subtract(const Duration(seconds: 1))),
      isFalse,
    );
    expect(
      () =>
          InspectionPresence.fromJson({...presence.toJson(), 'online': false}),
      _invalid,
    );
    final offline = InspectionPresence.fromJson({
      ...presence.toJson(),
      'online': false,
      'latitude': null,
      'longitude': null,
    });
    expect(offline.point, isNull);
    expect(offline.freshAt(fixture.instant), isFalse);
  });
}

DispatchDraft _draft({
  String? id,
  String summary = 'Public washer problem',
  String description = 'Private evidence with household details.',
  bool locationConsent = true,
  bool disclosureConsent = true,
}) => DispatchDraft(
  id: id ?? fixture.id(900),
  applianceId: fixture.applianceId,
  summary: summary,
  description: description,
  city: 'Cairo',
  address: 'Private apartment 42',
  point: _point,
  locationConsent: locationConsent,
  disclosureConsent: disclosureConsent,
);

Map<String, dynamic> _fee() => {
  'rate_version_id': fixture.versionId,
  'revision': 2,
  'fee_minor': 20000,
  'currency': 'EGP',
  'inclusions': fixture.inclusions,
  'exclusions': fixture.exclusions,
  'is_sample': false,
};

Map<String, dynamic> _request() => {
  'id': fixture.id(900),
  'customer_id': fixture.customerId,
  ..._draft().toInput(),
  'appliance_type': 'washing_machine',
  'category_id': fixture.washerCategoryId,
  'input_revision': 1,
  'config_revision': 1,
  'wave': 1,
  'status': 'confirmed',
  'candidate_offer_id': fixture.id(901),
  'created_at': fixture.instant.toIso8601String(),
  'updated_at': fixture.instant.toIso8601String(),
  'cancelled_at': null,
};

Map<String, dynamic> _offer() => {
  'id': fixture.id(901),
  'request_id': fixture.id(900),
  'provider_id': fixture.providerId,
  'provider_name': 'Provider',
  'appliance_type': 'washing_machine',
  'summary': _draft().summary,
  'city': 'Cairo',
  'status': 'reserved',
  'wave': 1,
  ..._fee(),
  'distance_km': .5,
  'expires_at': fixture.instant
      .add(const Duration(seconds: 30))
      .toIso8601String(),
  'reservation_until': fixture.instant
      .add(const Duration(seconds: 90))
      .toIso8601String(),
  'claim_token': fixture.id(902),
  'created_at': fixture.instant.toIso8601String(),
  'updated_at': fixture.instant.toIso8601String(),
};

Map<String, dynamic> _visit() => {
  'id': fixture.id(903),
  'request_id': fixture.id(900),
  'offer_id': fixture.id(901),
  'customer_id': fixture.customerId,
  'provider_id': fixture.providerId,
  'provider_name': 'Provider',
  'status': 'confirmed',
  ..._fee(),
  'claim_token': fixture.id(902),
  'city': 'Cairo',
  'description': _draft().description,
  'address': _draft().address,
  'created_at': fixture.instant.toIso8601String(),
  'updated_at': fixture.instant.toIso8601String(),
  'cancelled_at': null,
};

Map<String, dynamic> _dashboard() => {
  'server_time': fixture.instant.toIso8601String(),
  'requests': [_request()],
  'offers': [_offer()],
  'visits': [_visit()],
  'events': <Object?>[],
  'presence': null,
};
