import 'package:flutter_test/flutter_test.dart';
import 'package:salahly/src/data/models/grounded_estimate.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/repair_scope_matcher.dart';

import 'maintenance_fixtures.dart' as f;

void main() {
  group('matchRepairScope', () {
    for (final entry in const {
      RepairScope.washingMachineDrainService: [
        "My washing machine won't drain the water.",
        'Standing water in the drum of my washer after the cycle.',
        'The washer drains slowly.',
        'الغسالة لا تصرف الماء بعد الغسيل.',
        'الغَسّالة مش بتصرف الميّه.',
        'غسالتي مابتصرفش المياه.',
      ],
      RepairScope.washingMachinePumpReplacement: [
        'Please replace the drain pump on my washer.',
        'The washing machine pump needs to be replaced.',
        'I need my washer drain pump replaced.',
        'استبدال مضخة غسالة الملابس',
        'عايز أغيّر طلمبة الصرف في الغسالة.',
      ],
      RepairScope.airConditionerCleaning: [
        'Please clean the AC filter.',
        'The air conditioner is not cooling and its filters are dirty.',
        'Air conditioner service. The indoor AC filter is visibly dirty and needs cleaning.',
        'My A/C needs cleaning.',
        'فلتر التكييف مُتّسخ.',
        'محتاج تنضيف فلاتر التكييف.',
      ],
      RepairScope.airConditionerFanRepair: [
        'The A/C fan isn’t spinning.',
        'The fan on my air conditioner stopped turning.',
        'The AC fan has stopped spinning.',
        'Please repair the AC fan.',
        'مروحة مكيف الهواء لا تدور.',
        'مروحة التكييف مش بتلف.',
        'عايز تصليح مروحة التكييف.',
      ],
    }.entries) {
      test('recognizes ${entry.key.wireName} without a category hint', () {
        for (final description in entry.value) {
          expect(matchRepairScope(description), entry.key, reason: description);
        }
      });
    }

    test('only a concrete matching appliance can supply missing context', () {
      for (final (description, scope) in const [
        ('It won’t drain.', RepairScope.washingMachineDrainService),
        ('تغيير طلمبة الصرف', RepairScope.washingMachinePumpReplacement),
        ('The filter is dirty.', RepairScope.airConditionerCleaning),
        ('المروحة مش بتلف', RepairScope.airConditionerFanRepair),
      ]) {
        expect(matchRepairScope(description), isNull, reason: description);
        for (final type in ApplianceType.values) {
          expect(
            matchRepairScope(description, applianceType: type),
            type == scope.applianceType ? scope : isNull,
            reason: '$type: $description',
          );
        }
      }
      expect(
        matchRepairScope(
          'Washer will not drain',
          applianceType: ApplianceType.airConditioner,
        ),
        isNull,
      );
      expect(
        matchRepairScope(
          'فلتر المكيف متسخ',
          applianceType: ApplianceType.washingMachine,
        ),
        isNull,
      );
    });

    test(
      'does not quote mixed scopes, mixed appliances or other appliances',
      () {
        for (final description in [
          'Washer will not drain; please replace its pump.',
          'My AC filter is dirty and the fan is not spinning.',
          'تنظيف الفلتر أو إصلاح مروحة المكيف',
          'My washer and AC both need filter cleaning.',
          'The sink next to my washer will not drain.',
          'The refrigerator fan is not spinning.',
          'Replace the fridge drain pump.',
          'مروحة الثلاجة لا تدور.',
          'غسالة الأطباق مش بتصرف الميه.',
        ]) {
          for (final hint in [null, ...ApplianceType.values]) {
            expect(
              matchRepairScope(description, applianceType: hint),
              isNull,
              reason: '$hint: $description',
            );
          }
        }
      },
    );

    test('does not infer work from vague symptoms or an unrequested part', () {
      for (final description in [
        '',
        'The photo shows a washing machine.',
        'My AC turns on but does not cool.',
        'التكييف مش بيبرد.',
        'My washer will not spin.',
        'The washer pump is noisy.',
        'طلمبة الغسالة بتعمل صوت.',
        'Water is leaking under the washing machine.',
        'My AC has a clean filter.',
        'Replace the dirty AC filter.',
        'Please replace the washer pump hose.',
        'Repair the AC fan switch.',
      ]) {
        expect(matchRepairScope(description), isNull, reason: description);
      }
    });

    test('does not turn denials, uncertainty or past work into requests', () {
      for (final description in [
        'I don’t want a washer pump replacement.',
        'No need to clean the AC filter.',
        'Washer pump replacement is not needed.',
        'Please skip the washer pump replacement.',
        'Should I replace the washing machine pump?',
        'My AC filter is not dirty.',
        'The indoor AC filter is not visibly dirty.',
        'I already replaced the washer pump.',
        'The washer pump replacement was completed yesterday.',
        'لا أريد تغيير طلمبة الغسالة.',
        'مش عايز إصلاح مروحة التكييف.',
        'فلتر التكييف مش متسخ.',
      ]) {
        expect(matchRepairScope(description), isNull, reason: description);
      }
    });
  });

  group('GroundedEstimate.averageAmountMinor', () {
    final input = EstimateInput(
      categoryId: f.washerCategoryId,
      type: ApplianceType.washingMachine,
      city: 'Cairo',
      scope: RepairScope.washingMachineDrainService,
    );
    GroundedEstimate estimate(List<(int, int)> ranges, {int? min, int? max}) =>
        GroundedEstimate.fromJson({
          'category_id': input.categoryId,
          'city': input.city,
          'appliance_type': input.type.wireName,
          'scope_code': input.scope.wireName,
          'currency': 'EGP',
          'calculated_at': f.instant.toIso8601String(),
          'min_amount_minor': min,
          'max_amount_minor': max,
          'sources': [
            for (final (i, (low, high)) in ranges.indexed)
              {
                'provider_name': 'Provider $i',
                'version': f.versionJson(
                  provider: f.id(i + 1),
                  id: f.id(i + 10),
                  card: f.id(i + 20),
                  fee: 20000 + i * 1000,
                  rates: [f.rateJson(minimum: low, maximum: high)],
                ),
              },
          ],
        }, input);

    test('weights providers equally, not the envelope or inspection fees', () {
      final result = estimate(
        [(100, 300), (400, 400), (500, 1100)],
        min: 100,
        max: 1100,
      );
      expect(result.minAmountMinor, 100);
      expect(result.maxAmountMinor, 1100);
      // Mean of 200, 400 and 800, not the envelope midpoint of 600.
      expect(result.averageAmountMinor, 467);
      expect(input.toParams(), {
        'p_category_id': f.washerCategoryId,
        'p_appliance_type': 'washing_machine',
        'p_city': 'Cairo',
        'p_scope_code': 'washing_machine_drain_service',
      });
    });

    test(
      'one provider supplies its own midpoint; no providers means no price',
      () {
        expect(
          estimate([(25000, 45000)], min: 25000, max: 45000).averageAmountMinor,
          35000,
        );
        expect(estimate([]).averageAmountMinor, isNull);
      },
    );

    test('rounds half up once, never at the individual midpoints', () {
      expect(
        estimate([(100, 101)], min: 100, max: 101).averageAmountMinor,
        101,
      );
      expect(
        estimate(
          [(100, 101), (100, 100)],
          min: 100,
          max: 101,
        ).averageAmountMinor,
        100,
      );
      expect(
        estimate(
          [(100, 100), (101, 101)],
          min: 100,
          max: 101,
        ).averageAmountMinor,
        101,
      );
    });
  });
}
