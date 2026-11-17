import 'package:flutter_test/flutter_test.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/marketplace.dart';
import 'package:salahly/src/data/models/service_request.dart';

import 'maintenance_fixtures.dart' as fixture;

void main() {
  group('Maintenance types and date-only values', () {
    test(
      'only the two authorized appliance types and their own scopes exist',
      () {
        expect(ApplianceType.values.map((type) => type.wireName), [
          'washing_machine',
          'air_conditioner',
        ]);
        expect(ApplianceType.washingMachine.categorySlug, 'appliance_repair');
        expect(ApplianceType.airConditioner.categorySlug, 'air_conditioning');
        for (final type in ApplianceType.values) {
          expect(ApplianceType.parse(type.wireName), type);
          expect(type.labelKey, 'maintenance.types.${type.wireName}');
          expect(type.scopes, hasLength(2));
          expect(type.scopes.toSet(), hasLength(2));
          for (final scope in type.scopes) {
            expect(scope.applianceType, type);
            expect(RepairScope.parse(scope.wireName), scope);
            expect(scope.labelKey, 'maintenance.scopes.${scope.wireName}');
          }
        }
        for (final unknown in [
          '',
          'refrigerator',
          'WASHING_MACHINE',
          'unknown',
        ]) {
          expect(() => ApplianceType.parse(unknown), throwsStateError);
          expect(() => RepairScope.parse(unknown), throwsStateError);
        }
      },
    );

    test(
      'date-only parsing preserves calendar fields and leap-year boundaries',
      () {
        for (final text in [
          '1900-01-01',
          '2000-02-29',
          '2024-02-29',
          '2026-11-14',
        ]) {
          final parsed = parseMaintenanceDate(text);
          expect(parsed.isUtc, isTrue);
          expect(parsed.hour, 0);
          expect(parsed.minute, 0);
          expect(maintenanceDateText(parsed), text);
        }
        expect(
          maintenanceDateText(DateTime(2026, 11, 14, 23, 59)),
          '2026-11-14',
        );
        expect(maintenanceDateText(DateTime.utc(2026, 1, 2)), '2026-01-02');
      },
    );

    test('invalid dates cannot normalize silently or become timestamps', () {
      for (final text in [
        '',
        'unknown',
        '1899-12-31',
        '1900-02-29',
        '2026-02-29',
        '2026-02-30',
        '2026-04-31',
        '2026-00-01',
        '2026-13-01',
        '2026-01-00',
        '2026-01-32',
        '2026-1-02',
        '26-01-02',
        ' 2026-01-02',
        '2026-01-02 ',
        '2026/01/02',
        '2026-01-02T00:00:00Z',
        '2026-01-02+02:00',
      ]) {
        expect(
          () => parseMaintenanceDate(text),
          throwsFormatException,
          reason: text,
        );
      }
    });

    test('catalog scopes are unique, type-scoped, and defensively copied', () {
      final wire =
          (fixture.catalogJson()['types'] as List<Object?>).first
              as Map<String, dynamic>;
      final category = MaintenanceCategory.fromJson(wire);
      expect(category.categoryId, fixture.washerCategoryId);
      expect(category.scopes, ApplianceType.washingMachine.scopes);
      (wire['scope_codes'] as List<Object?>).clear();
      expect(category.scopes, hasLength(2));
      expect(() => category.scopes.clear(), throwsUnsupportedError);
      for (final scopes in [
        ['washing_machine_drain_service', 'washing_machine_drain_service'],
        ['air_conditioner_cleaning'],
      ]) {
        expect(
          () => MaintenanceCategory.fromJson({...wire, 'scope_codes': scopes}),
          throwsFormatException,
        );
      }
      expect(
        () => MaintenanceCategory.fromJson({...wire, 'category_id': ''}),
        throwsFormatException,
      );
    });
  });

  group('CustomerAppliance and ApplianceDraft', () {
    test(
      'unknown dates and nullable metadata round-trip without invented facts',
      () {
        final wire = fixture.applianceJson();
        final appliance = CustomerAppliance.fromJson(wire);
        expect(appliance.brand, isNull);
        expect(appliance.model, isNull);
        expect(appliance.installedOn, isNull);
        expect(appliance.lastServicedOn, isNull);
        expect(appliance.archivedAt, isNull);
        expect(appliance.toJson(), wire);
        expect(CustomerAppliance.fromJson(appliance.toJson()), appliance);
        final draft = ApplianceDraft.fromAppliance(appliance);
        expect(draft.brand, '');
        expect(draft.model, '');
        expect(draft.installedOn, isNull);
        expect(draft.lastServicedOn, isNull);
        expect(draft.expectedRevision, 1);
        expect(draft.toString(), isNot(contains(appliance.label)));
        expect(appliance.toString(), isNot(contains(appliance.label)));
      },
    );

    test('dated appliances round-trip date-only fields and normalize timestamp offsets', () {
      final wire = fixture.applianceJson(
        brand: 'Brand',
        model: 'Model 2',
        installedOn: '2020-02-29',
        lastServicedOn: '2026-10-01',
      )..['created_at'] = '2026-11-14T14:00:00+02:00';
      final appliance = CustomerAppliance.fromJson(wire);
      expect(appliance.createdAt, fixture.instant);
      expect(appliance.installedOn, DateTime.utc(2020, 2, 29));
      expect(appliance.lastServicedOn, DateTime.utc(2026, 10));
      expect(appliance.toJson()['installed_on'], '2020-02-29');
      expect(appliance.toJson()['last_serviced_on'], '2026-10-01');
      expect(appliance.brand, 'Brand');
      expect(appliance.model, 'Model 2');
    });

    test('malformed appliance identities, bounds, metadata and chronology are rejected', () {
      for (final (key, value) in <(String, Object?)>[
        ('id', 'bad-id'),
        ('customer_id', ''),
        ('label', 'x'),
        ('label', ' Kitchen washer '),
        ('label', 'x' * 81),
        ('brand', ''),
        ('brand', ' Brand'),
        ('brand', 'x' * 81),
        ('model', ''),
        ('model', 'Model '),
        ('model', 'x' * 81),
        ('revision', 0),
        ('revision', maintenanceMaxRevision + 1),
        ('created_at', '2026-11-14T12:00:00'),
        ('updated_at', '2026-11-13T12:00:00Z'),
        ('archived_at', '2026-11-15T12:00:00Z'),
        ('installed_on', '2026-02-30'),
        ('last_serviced_on', '2026-11-14T00:00:00Z'),
      ]) {
        expect(
          () => CustomerAppliance.fromJson({
            ...fixture.applianceJson(),
            key: value,
          }),
          throwsFormatException,
          reason: key,
        );
      }
      expect(
        () => CustomerAppliance.fromJson(
          fixture.applianceJson(
            installedOn: '2024-01-02',
            lastServicedOn: '2024-01-01',
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => CustomerAppliance.fromJson({
          ...fixture.applianceJson(),
          'appliance_type': 'oven',
        }),
        throwsStateError,
      );
    });

    test('archive metadata and terminal revision remain readable', () {
      final archivedAt = fixture.instant.add(const Duration(minutes: 1));
      final item = CustomerAppliance.fromJson(
        fixture.applianceJson(
          revision: maintenanceMaxRevision,
          updatedAt: archivedAt,
          archivedAt: archivedAt,
        ),
      );
      expect(item.archivedAt, item.updatedAt);
      expect(item.createdAt, fixture.instant);
      expect(item.installedOn, isNull);
      expect(item.lastServicedOn, isNull);
      expect(
        ApplianceDraft.fromAppliance(item).validate(),
        'maintenance.errors.invalid',
      );
    });

    test('new appliance IDs are unique valid UUIDs with no automatic maintenance dates', () {
      final drafts = List.generate(64, (_) => ApplianceDraft.create());
      expect(drafts.map((draft) => draft.id).toSet(), hasLength(64));
      for (final draft in drafts) {
        expect(ServiceRequestDraft.validId(draft.id), isTrue);
        expect(draft.expectedRevision, 0);
        expect(draft.installedOn, isNull);
        expect(draft.lastServicedOn, isNull);
        expect(draft.label, isEmpty);
        expect(draft.validate(), 'maintenance.errors.appliance');
      }
    });

    test('draft date validation is calendar-only, rejects future dates and bad ordering', () {
      final base = fixture.applianceDraft();
      expect(base.validate(now: fixture.instant), isNull);
      expect(
        base
            .copyWith(
              installedOn: DateTime.utc(1900),
              lastServicedOn: DateTime.utc(2026, 11, 14, 23),
            )
            .validate(now: fixture.instant),
        isNull,
      );
      for (final draft in [
        base.copyWith(installedOn: DateTime.utc(1899, 12, 31)),
        base.copyWith(installedOn: DateTime.utc(2026, 11, 15)),
        base.copyWith(lastServicedOn: DateTime.utc(2026, 11, 15)),
        base.copyWith(
          installedOn: DateTime.utc(2026, 10, 2),
          lastServicedOn: DateTime.utc(2026, 10),
        ),
      ]) {
        expect(draft.validate(now: fixture.instant), 'maintenance.errors.date');
      }
      expect(
        base
            .copyWith(
              installedOn: DateTime.utc(2026, 10, 1, 23),
              lastServicedOn: DateTime.utc(2026, 10),
            )
            .validate(now: fixture.instant),
        isNull,
      );
    });

    test(
      'normalized draft RPC parameters contain only explicit appliance data',
      () {
        final draft = fixture
            .applianceDraft(revision: 3)
            .copyWith(
              type: ApplianceType.airConditioner,
              label: '  Bedroom AC  ',
              brand: '  Brand  ',
              model: ' \t ',
              installedOn: DateTime(2020, 1, 2, 23),
            );
        expect(draft.validate(now: fixture.instant), isNull);
        expect(draft.toParams(fixture.operationId), {
          'p_id': fixture.applianceId,
          'p_operation_id': fixture.operationId,
          'p_expected_revision': 3,
          'p_appliance_type': 'air_conditioner',
          'p_label': 'Bedroom AC',
          'p_brand': 'Brand',
          'p_model': null,
          'p_installed_on': '2020-01-02',
          'p_last_serviced_on': null,
        });
        expect(draft.label, '  Bedroom AC  ');
        final cleared = draft.copyWith(installedOn: null, lastServicedOn: null);
        expect(cleared.id, draft.id);
        expect(cleared.expectedRevision, 3);
        expect(cleared.installedOn, isNull);
        expect(draft.installedOn, isNotNull);
      },
    );

    test('draft text and revision limits reject overflow before mutation', () {
      for (final revision in [
        -1,
        maintenanceMaxRevision,
        maintenanceMaxRevision + 1,
      ]) {
        expect(
          fixture.applianceDraft(revision: revision).validate(),
          'maintenance.errors.invalid',
        );
      }
      expect(
        fixture.applianceDraft(revision: maintenanceMaxRevision - 1).validate(),
        isNull,
      );
      expect(
        fixture.applianceDraft(id: 'bad').validate(),
        'maintenance.errors.invalid',
      );
      for (final draft in [
        fixture.applianceDraft().copyWith(label: ' x '),
        fixture.applianceDraft().copyWith(label: 'x' * 81),
        fixture.applianceDraft().copyWith(brand: 'x' * 81),
        fixture.applianceDraft().copyWith(model: 'x' * 81),
      ]) {
        expect(draft.validate(), 'maintenance.errors.appliance');
      }
      expect(
        fixture.applianceDraft().copyWith(label: '\u062c' * 80).validate(),
        isNull,
      );
    });
  });

  group('Maintenance money and scope rates', () {
    test(
      'ASCII, Arabic and Persian amounts parse exactly into minor units',
      () {
        for (final (text, minor) in [
          ('0.01', 1),
          ('0.29', 29),
          ('1', 100),
          ('001.2', 120),
          (' 123.45 ', 12345),
          ('\u0661\u0662\u0663\u066b\u0664\u0665', 12345),
          (' \u06f1\u06f2\u06f3.\u06f4\u06f5 ', 12345),
          ('1000000.00', QuoteDraft.maxAmountMinor),
        ]) {
          expect(parseMaintenanceMoney(text), minor, reason: text);
          expect(parseMaintenanceMoney(maintenanceMoneyText(minor)), minor);
        }
        expect(maintenanceMoneyText(1), '0.01');
        expect(maintenanceMoneyText(120), '1.20');
        expect(maintenanceMoneyText(QuoteDraft.maxAmountMinor), '1000000.00');
      },
    );

    test(
      'money rejects ambiguous grouping, exponents, zero, signs and overflow',
      () {
        for (final text in [
          '',
          ' ',
          '0',
          '0.00',
          '-1',
          '+1',
          '.5',
          '1.',
          '1.001',
          '1,000',
          '1,50',
          '1\u066c000',
          '1 000',
          '1e3',
          'NaN',
          'Infinity',
          '1000000.01',
          '999999999',
          '99999999999999999999999999999999999999',
        ]) {
          expect(parseMaintenanceMoney(text), isNull, reason: text);
        }
      },
    );

    test(
      'scope rate bounds and ordering are integer-only and currency-safe',
      () {
        final wire = fixture.rateJson(
          minimum: 1,
          maximum: QuoteDraft.maxAmountMinor,
        );
        final rate = RepairScopeRate.fromJson(wire);
        expect(rate.valid, isTrue);
        expect(rate.toJson(), wire);
        expect(
          RepairScopeRate.fromJson(
            fixture.rateJson(minimum: 25000, maximum: 25000),
          ).valid,
          isTrue,
        );
        for (final (minimum, maximum) in [
          (0, 100),
          (-1, 100),
          (200, 100),
          (1, QuoteDraft.maxAmountMinor + 1),
        ]) {
          expect(
            () => RepairScopeRate.fromJson(
              fixture.rateJson(minimum: minimum, maximum: maximum),
            ),
            throwsFormatException,
          );
        }
        expect(
          () => RepairScopeRate.fromJson({...wire, 'min_amount_minor': 1.5}),
          throwsA(isA<TypeError>()),
        );
        expect(
          () => RepairScopeRate.fromJson({...wire, 'scope_code': 'unknown'}),
          throwsStateError,
        );
      },
    );

    test('empty scope drafts do not invent amounts and half-filled rows are invalid', () {
      const empty = ScopeRateDraft(
        scope: RepairScope.washingMachineDrainService,
      );
      expect(empty.isEmpty, isTrue);
      expect(empty.parsed, isNull);
      for (final draft in [
        empty.copyWith(minimum: '1'),
        empty.copyWith(maximum: '2'),
        empty.copyWith(minimum: '3', maximum: '2'),
        empty.copyWith(minimum: '0', maximum: '2'),
      ]) {
        expect(draft.isEmpty, isFalse);
        expect(draft.parsed, isNull);
      }
      final parsed = empty
          .copyWith(
            minimum: '\u0662\u0665\u0660',
            maximum: '\u06f4\u06f5\u06f0',
          )
          .parsed!;
      expect(parsed.minAmountMinor, 25000);
      expect(parsed.maxAmountMinor, 45000);
      expect(parsed.scope, empty.scope);
      expect(empty.minimum, isEmpty);
    });
  });

  group('Published provider rates', () {
    test(
      'immutable versions round-trip and expire at an exclusive boundary',
      () {
        final wire = fixture.versionJson();
        final version = ProviderRateVersion.fromJson(wire);
        expect(version.toJson(), wire);
        expect(ProviderRateVersion.fromJson(version.toJson()), version);
        expect(
          version.validAt(
            fixture.instant.subtract(const Duration(microseconds: 1)),
          ),
          isFalse,
        );
        expect(version.validAt(fixture.instant), isTrue);
        expect(
          version.validAt(
            version.validUntil.subtract(const Duration(microseconds: 1)),
          ),
          isTrue,
        );
        expect(version.validAt(version.validUntil), isFalse);
        expect(version.isSample, isFalse);
        expect(
          ProviderRateVersion.fromJson(
            fixture.versionJson(sourceKind: 'demo_sample'),
          ).isSample,
          isTrue,
        );
        expect(version.toString(), isNot(contains(fixture.inclusions)));
      },
    );

    test('published versions reject unknown source, invalid price, IDs, revision and lifetime', () {
      for (final (key, value) in <(String, Object?)>[
        ('id', 'invalid'),
        ('card_id', 'invalid'),
        ('provider_id', ''),
        ('city', ' Cairo '),
        ('inspection_fee_minor', 0),
        ('inspection_fee_minor', QuoteDraft.maxAmountMinor + 1),
        ('inclusions', 'short'),
        ('inclusions', 'x' * 1001),
        ('exclusions', 'x' * 1001),
        ('currency', 'USD'),
        ('revision', 0),
        ('revision', maintenanceMaxRevision + 1),
        ('source_kind', 'manufacturer_verified'),
        ('published_at', '2026-11-14T12:00:00'),
        ('valid_until', fixture.instant.toIso8601String()),
        (
          'valid_until',
          fixture.instant.subtract(const Duration(days: 1)).toIso8601String(),
        ),
      ]) {
        expect(
          () => ProviderRateVersion.fromJson({
            ...fixture.versionJson(),
            key: value,
          }),
          throwsFormatException,
          reason: key,
        );
      }
      expect(
        ProviderRateVersion.fromJson(
          fixture.versionJson(revision: maintenanceMaxRevision),
        ).revision,
        maintenanceMaxRevision,
      );
    });

    test('versions and cards reject duplicate, wrong-appliance or excess scope rates', () {
      for (final rates in [
        [fixture.rateJson(), fixture.rateJson()],
        [fixture.rateJson(scope: RepairScope.airConditionerCleaning)],
        [fixture.rateJson(), fixture.rateJson(), fixture.rateJson()],
      ]) {
        expect(
          () => ProviderRateVersion.fromJson(fixture.versionJson(rates: rates)),
          throwsFormatException,
        );
        expect(
          () => ProviderRateCard.fromJson(fixture.cardJson(rates: rates)),
          throwsFormatException,
        );
      }
      expect(
        ProviderRateVersion.fromJson(fixture.versionJson(rates: [])).scopeRates,
        isEmpty,
      );
      expect(
        ProviderRateCard.fromJson(fixture.cardJson(rates: [])).scopeRates,
        isEmpty,
      );
    });

    test('source maps, nested rate lists and serialized copies cannot mutate publication', () {
      final wire = fixture.cardJson(
        revision: 2,
        active: true,
        published: fixture.versionJson(),
      );
      final card = ProviderRateCard.fromJson(wire);
      final version = card.publishedVersion!;
      (wire['scope_rates'] as List<Object?>).clear();
      ((wire['published_version'] as Map<String, dynamic>)['scope_rates']
              as List<Object?>)
          .clear();
      expect(card.scopeRates, hasLength(1));
      expect(version.scopeRates, hasLength(1));
      expect(() => card.scopeRates.clear(), throwsUnsupportedError);
      expect(() => version.scopeRates.clear(), throwsUnsupportedError);
      final encoded = card.toJson();
      (encoded['scope_rates'] as List<Object?>).clear();
      ((encoded['published_version'] as Map<String, dynamic>)['scope_rates']
              as List<Object?>)
          .clear();
      expect(card.toJson()['scope_rates'], hasLength(1));
      expect(version.scopeRates.single.minAmountMinor, 25000);
    });

    test('active publication pointer must match card identity, provider, type, city and chronology', () {
      for (final published in [
        fixture.versionJson(card: fixture.id(91)),
        fixture.versionJson(provider: fixture.otherId),
        fixture.versionJson(type: ApplianceType.airConditioner),
        fixture.versionJson(city: 'Giza'),
        fixture.versionJson(revision: 3),
        fixture.versionJson(
          publishedAt: fixture.instant.subtract(const Duration(seconds: 1)),
        ),
        fixture.versionJson(
          publishedAt: fixture.instant.add(const Duration(seconds: 1)),
        ),
      ]) {
        expect(
          () => ProviderRateCard.fromJson(
            fixture.cardJson(revision: 2, active: true, published: published),
          ),
          throwsFormatException,
        );
      }
      expect(
        () => ProviderRateCard.fromJson(fixture.cardJson(active: true)),
        throwsFormatException,
      );
      expect(
        () => ProviderRateCard.fromJson(
          fixture.cardJson(
            updatedAt: fixture.instant.subtract(const Duration(seconds: 1)),
          ),
        ),
        throwsFormatException,
      );
    });

    test('same-revision publication cannot disagree with its immutable published terms', () {
      for (final published in [
        fixture.versionJson(fee: 20100),
        fixture.versionJson(included: 'A different inspection inclusion.'),
        fixture.versionJson(excluded: ''),
        fixture.versionJson(rates: []),
      ]) {
        expect(
          () => ProviderRateCard.fromJson(
            fixture.cardJson(revision: 2, active: true, published: published),
          ),
          throwsFormatException,
          reason: 'An edit must advance the card revision beyond its published version.',
        );
      }
    });

    test('saving a later draft or withdrawing can retain an older publication unchanged', () {
      final published = fixture.versionJson();
      final active = ProviderRateCard.fromJson(
        fixture.cardJson(revision: 2, active: true, published: published),
      );
      expect(active.hasUnpublishedChanges, isFalse);
      expect(
        ProviderRateCard.fromJson(fixture.cardJson()).hasUnpublishedChanges,
        isTrue,
      );
      for (final changed in [
        fixture.cardJson(
          revision: 3,
          active: true,
          published: published,
          fee: 21000,
        ),
        fixture.cardJson(
          revision: 3,
          active: true,
          published: published,
          included: 'Additional inspection-only terms.',
        ),
        fixture.cardJson(
          revision: 3,
          active: true,
          published: published,
          excluded: '',
        ),
        fixture.cardJson(
          revision: 3,
          active: true,
          published: published,
          rates: [],
        ),
      ]) {
        final draft = ProviderRateCard.fromJson(changed);
        expect(draft.hasUnpublishedChanges, isTrue);
        expect(draft.publishedVersion, active.publishedVersion);
      }
      final withdrawn = ProviderRateCard.fromJson(
        fixture.cardJson(revision: 3, published: published),
      );
      expect(withdrawn.isActive, isFalse);
      expect(withdrawn.publishedVersion, active.publishedVersion);
      expect(active.isActive, isTrue);
    });
  });

  group('ProviderRateDraft and ProviderRateProfile', () {
    test('new rate drafts have no invented inspection or repair amounts', () {
      final draft = ProviderRateDraft.create(
        type: ApplianceType.airConditioner,
        city: 'Cairo',
      );
      expect(ServiceRequestDraft.validId(draft.id), isTrue);
      expect(draft.type, ApplianceType.airConditioner);
      expect(draft.city, 'Cairo');
      expect(draft.expectedRevision, 0);
      expect(draft.inspectionFee, '');
      expect(draft.inspectionFeeMinor, isNull);
      expect(draft.scopeRates, isEmpty);
      expect(draft.parsedRates, isEmpty);
      expect(draft.validate(), 'maintenance.errors.price');
    });

    test('draft parameters trim text, normalize money, sort rates and omit empty rows', () {
      final draft = fixture
          .rateDraft(revision: 4)
          .copyWith(
            city: ' Cairo ',
            inspectionFee: ' \u0662\u0660\u0660\u066b\u0665\u0660 ',
            inclusions: ' ${fixture.inclusions} ',
            exclusions: ' ',
            scopeRates: const [
              ScopeRateDraft(
                scope: RepairScope.washingMachinePumpReplacement,
                minimum: '900',
                maximum: '1000',
              ),
              ScopeRateDraft(
                scope: RepairScope.washingMachineDrainService,
                minimum: '\u06f2\u06f5\u06f0',
                maximum: '\u06f4\u06f5\u06f0',
              ),
            ],
          );
      expect(draft.validate(), isNull);
      expect(draft.toParams(fixture.operationId), {
        'p_id': fixture.cardId,
        'p_operation_id': fixture.operationId,
        'p_expected_revision': 4,
        'p_appliance_type': 'washing_machine',
        'p_city': 'Cairo',
        'p_inspection_fee_minor': 20050,
        'p_inclusions': fixture.inclusions,
        'p_exclusions': '',
        'p_scope_rates': [
          {
            'scope_code': 'washing_machine_drain_service',
            'min_amount_minor': 25000,
            'max_amount_minor': 45000,
          },
          {
            'scope_code': 'washing_machine_pump_replacement',
            'min_amount_minor': 90000,
            'max_amount_minor': 100000,
          },
        ],
      });
      final empty = draft.copyWith(
        scopeRates: const [
          ScopeRateDraft(scope: RepairScope.washingMachinePumpReplacement),
          ScopeRateDraft(
            scope: RepairScope.washingMachineDrainService,
            minimum: ' ',
            maximum: '\t',
          ),
        ],
      );
      expect(empty.validate(), isNull);
      expect(empty.toParams(fixture.operationId)['p_scope_rates'], isEmpty);
      expect(
        draft.scopeRates.first.scope,
        RepairScope.washingMachinePumpReplacement,
      );
    });

    test(
      'drafts reject scope duplication, mismatched types and partial ranges',
      () {
        const drain = ScopeRateDraft(
          scope: RepairScope.washingMachineDrainService,
          minimum: '250',
          maximum: '450',
        );
        for (final scopes in [
          [drain, drain],
          [drain, drain, drain],
          [const ScopeRateDraft(scope: RepairScope.airConditionerCleaning)],
          [drain.copyWith(minimum: '')],
          [drain.copyWith(maximum: '')],
          [drain.copyWith(minimum: '500')],
        ]) {
          expect(
            fixture.rateDraft().copyWith(scopeRates: scopes).validate(),
            'maintenance.errors.scope',
          );
        }
        expect(
          fixture
              .rateDraft()
              .copyWith(type: ApplianceType.airConditioner)
              .validate(),
          'maintenance.errors.scope',
        );
      },
    );

    test(
      'rate draft revision, city, price and disclosure bounds are enforced',
      () {
        for (final revision in [
          -1,
          maintenanceMaxRevision,
          maintenanceMaxRevision + 1,
        ]) {
          expect(
            fixture.rateDraft(revision: revision).validate(),
            'maintenance.errors.invalid',
          );
        }
        expect(
          fixture.rateDraft(revision: maintenanceMaxRevision - 1).validate(),
          isNull,
        );
        expect(
          fixture.rateDraft(id: 'bad').validate(),
          'maintenance.errors.invalid',
        );
        for (final city in ['', 'x', 'x' * 101]) {
          expect(
            fixture.rateDraft().copyWith(city: city).validate(),
            'maintenance.errors.city',
          );
        }
        expect(
          fixture.rateDraft().copyWith(inspectionFee: '1000000.01').validate(),
          'maintenance.errors.price',
        );
        for (final draft in [
          fixture.rateDraft().copyWith(inclusions: 'too short'),
          fixture.rateDraft().copyWith(inclusions: 'x' * 1001),
          fixture.rateDraft().copyWith(exclusions: 'x' * 1001),
        ]) {
          expect(draft.validate(), 'maintenance.errors.inclusions');
        }
      },
    );

    test('fromCard and copies retain optimistic revision without mutable list aliases', () {
      final card = ProviderRateCard.fromJson(fixture.cardJson(revision: 7));
      final draft = ProviderRateDraft.fromCard(card);
      expect(draft.id, card.id);
      expect(draft.expectedRevision, 7);
      expect(draft.inspectionFee, '200.00');
      expect(draft.parsedRates, card.scopeRates);
      final source = draft.scopeRates.toList();
      final copy = draft.copyWith(scopeRates: source, inspectionFee: '300');
      source.clear();
      expect(copy.scopeRates, hasLength(1));
      expect(copy.expectedRevision, 7);
      expect(draft.inspectionFee, '200.00');
      expect(() => copy.scopeRates.clear(), throwsUnsupportedError);
      expect(() => draft.parsedRates.clear(), throwsUnsupportedError);
      expect(draft.toString(), isNot(contains(fixture.inclusions)));
    });

    test('profile collection limits, identity and normalized eligibility are checked', () {
      for (final wire in [
        fixture.profileJson(provider: ''),
        fixture.profileJson(types: ['washing_machine', 'washing_machine']),
        fixture.profileJson(areas: ['Cairo', 'cairo']),
        fixture.profileJson(areas: [' Cairo ']),
        fixture.profileJson(areas: ['x']),
        fixture.profileJson(areas: List.generate(11, (index) => 'City $index')),
        fixture.profileJson(types: []),
        fixture.profileJson(areas: []),
        fixture.profileJson(cards: [fixture.cardJson(), fixture.cardJson()]),
        fixture.profileJson(
          cards: [fixture.cardJson(provider: fixture.otherId)],
        ),
        fixture.profileJson(
          cards: List.generate(
            51,
            (index) => fixture.cardJson(id: fixture.id(index)),
          ),
        ),
      ]) {
        expect(() => ProviderRateProfile.fromJson(wire), throwsFormatException);
      }
      expect(
        ProviderRateProfile.fromJson(
          fixture.profileJson(
            cards: List.generate(
              50,
              (index) => fixture.cardJson(id: fixture.id(index)),
            ),
          ),
        ).cards,
        hasLength(maintenanceCollectionLimit),
      );
      expect(
        () => ProviderRateProfile.fromJson(
          fixture.profileJson(types: ['unknown']),
        ),
        throwsStateError,
      );
    });

    test('editing a published card preserves publication context outside RPC parameters', () {
      final card = ProviderRateCard.fromJson(
        fixture.cardJson(
          revision: 2,
          active: true,
          published: fixture.versionJson(),
        ),
      );
      final draft = ProviderRateDraft.fromCard(card)
          .copyWith(inspectionFee: '300');
      expect(draft.wasActive, isTrue);
      expect(draft.publishedVersion, card.publishedVersion);
      expect(draft.publishedVersion!.inspectionFeeMinor, 20000);
      expect(draft.inspectionFeeMinor, 30000);
      expect(
        draft.toParams(fixture.id(500)),
        isNot(contains('published_version')),
      );
      expect(draft.toParams(fixture.id(500)), isNot(contains('is_active')));
    });

    test('ineligible profile retains owned historical cards without inventing eligibility', () {
      final wire = fixture.profileJson(canPublish: false, types: [], areas: []);
      final profile = ProviderRateProfile.fromJson(wire);
      expect(profile.canPublish, isFalse);
      expect(profile.eligibleTypes, isEmpty);
      expect(profile.serviceAreas, isEmpty);
      expect(profile.cards, hasLength(1));
      (wire['cards'] as List<Object?>).clear();
      expect(profile.cards, hasLength(1));
      expect(() => profile.cards.clear(), throwsUnsupportedError);
      expect(
        () => profile.eligibleTypes.add(ApplianceType.washingMachine),
        throwsUnsupportedError,
      );
      expect(() => profile.serviceAreas.add('Cairo'), throwsUnsupportedError);
      expect(profile.toString(), isNot(contains(fixture.providerId)));
    });
  });
}
