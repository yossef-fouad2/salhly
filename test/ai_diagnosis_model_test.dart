import 'package:equatable/equatable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salahly/src/data/models/ai_diagnosis.dart';
import 'package:salahly/src/data/models/maintenance.dart';

Map<String, Object?> diagnosisJson() => {
  'likely_category': 'washing-machine',
  'suggested_title': 'Washer fails to drain',
  'suggested_description': 'The washer stops with water still in the drum.',
  'confidence': 'low',
  'follow_up_questions': ['Is there an error code?'],
  'info_needed': ['Model number'],
  'uncertainty_notes': 'A photo cannot confirm the internal cause.',
  'safety_notice': 'Disconnect the power before approaching standing water.',
};

void main() {
  group('strict diagnosis schema', () {
    test(
      'parses all fields and confidence values including unknown category',
      () {
        for (final confidence in AiConfidence.values) {
          final result = AiDiagnosis.fromJson({
            ...diagnosisJson(),
            'confidence': confidence.name,
            'likely_category': 'unknown',
            'safety_notice': null,
          });
          expect(result.categorySlug, 'unknown');
          expect(result.confidence, confidence);
          expect(result.title, 'Washer fails to drain');
          expect(result.description, diagnosisJson()['suggested_description']);
          expect(result.followUpQuestions, ['Is there an error code?']);
          expect(result.infoNeeded, ['Model number']);
          expect(result.uncertaintyNotes, diagnosisJson()['uncertainty_notes']);
          expect(result.safetyNotice, isNull);
          expect(result.repairScope, isNull);
          expect(result.hasRepairScopeAssessment, isFalse);
        }
      },
    );

    for (final key in diagnosisJson().keys) {
      test('rejects missing $key', () {
        final json = diagnosisJson()..remove(key);
        expect(() => AiDiagnosis.fromJson(json), throwsFormatException);
        expect(
          () => AiDiagnosis.fromJson({...json, 'repair_scope': null}),
          throwsFormatException,
        );
      });
      test('rejects wrong type for $key', () {
        expect(
          () => AiDiagnosis.fromJson({...diagnosisJson(), key: 42}),
          throwsFormatException,
        );
      });
    }

    for (final value in [null, <Object?>[], '{}', true, 42]) {
      test('rejects non-object ${value.runtimeType}', () {
        expect(() => AiDiagnosis.fromJson(value), throwsFormatException);
      });
    }

    for (final key in ['follow_up_questions', 'info_needed']) {
      for (final value in [
        null,
        'a question',
        [null],
        [42],
        [' '],
        ['x' * 241],
        List.filled(6, 'A question'),
      ]) {
        test('rejects malformed $key (${value.runtimeType}: $value)', () {
          expect(
            () => AiDiagnosis.fromJson({...diagnosisJson(), key: value}),
            throwsFormatException,
          );
        });
      }
    }

    for (final entry in {
      'suggested_title': (5, 120),
      'suggested_description': (10, 1000),
      'uncertainty_notes': (1, 500),
      'safety_notice': (1, 300),
    }.entries) {
      test('${entry.key} enforces codepoint bounds without coercion', () {
        final (minimum, maximum) = entry.value;
        final rune = String.fromCharCode(0x1f527);
        for (final length in [minimum, maximum]) {
          expect(
            () => AiDiagnosis.fromJson({
              ...diagnosisJson(),
              entry.key: rune * length,
            }),
            returnsNormally,
          );
        }
        for (final text in ['x' * (minimum - 1), 'x' * (maximum + 1), ' ']) {
          expect(
            () => AiDiagnosis.fromJson({...diagnosisJson(), entry.key: text}),
            throwsFormatException,
          );
        }
      });
    }

    for (final category in ['', 'Uppercase', '../private', 'a b', 'x' * 81]) {
      test('rejects invalid category slug $category', () {
        expect(
          () => AiDiagnosis.fromJson({
            ...diagnosisJson(),
            'likely_category': category,
          }),
          throwsFormatException,
        );
      });
    }

    test('rejects unknown confidence and unrecognized response fields', () {
      expect(
        () => AiDiagnosis.fromJson({...diagnosisJson(), 'confidence': 'LOW'}),
        throwsFormatException,
      );
      expect(
        () => AiDiagnosis.fromJson({
          ...diagnosisJson(),
          'raw_upstream': 'secret',
        }),
        throwsFormatException,
      );
    });

    test(
      'v2 permits abstention or exactly one compatible controlled scope',
      () {
        for (final category in [
          'appliance_repair',
          'air_conditioning',
          'plumbing',
          'unknown',
        ]) {
          for (final confidence in AiConfidence.values) {
            final base = {
              ...diagnosisJson(),
              'likely_category': category,
              'confidence': confidence.name,
            };
            final abstention = AiDiagnosis.fromJson({
              ...base,
              'repair_scope': null,
            });
            expect(abstention.repairScope, isNull);
            expect(abstention.hasRepairScopeAssessment, isTrue);
            for (final scope in RepairScope.values) {
              final scoped = {...base, 'repair_scope': scope.wireName};
              if (category == scope.applianceType.categorySlug &&
                  confidence != AiConfidence.low) {
                final diagnosis = AiDiagnosis.fromJson(scoped);
                expect(diagnosis.repairScope, scope);
                expect(diagnosis.hasRepairScopeAssessment, isTrue);
              } else {
                expect(
                  () => AiDiagnosis.fromJson(scoped),
                  throwsFormatException,
                );
              }
            }
          }
        }
      },
    );

    test('v2 rejects unknown scope codes, wrong types and price fields', () {
      final base = {
        ...diagnosisJson(),
        'likely_category': 'appliance_repair',
        'confidence': 'medium',
      };
      for (final scope in <Object>[
        '',
        'unknown',
        'washing_machine',
        50,
        false,
        ['washing_machine_drain_service'],
        {'price': 50},
      ]) {
        expect(
          () => AiDiagnosis.fromJson({...base, 'repair_scope': scope}),
          throwsFormatException,
        );
      }
      expect(
        () => AiDiagnosis.fromJson({...base, 'price': 50}),
        throwsFormatException,
      );
      expect(
        () =>
            AiDiagnosis.fromJson({...base, 'repair_scope': null, 'price': 50}),
        throwsFormatException,
      );
    });

    test('value equality distinguishes legacy, explicit abstention and different scopes', () {
      final base = {
        ...diagnosisJson(),
        'likely_category': 'appliance_repair',
        'confidence': 'medium',
      };
      final legacy = AiDiagnosis.fromJson(base);
      final abstention = AiDiagnosis.fromJson({...base, 'repair_scope': null});
      final drain = AiDiagnosis.fromJson({
        ...base,
        'repair_scope': 'washing_machine_drain_service',
      });
      final pump = AiDiagnosis.fromJson({
        ...base,
        'repair_scope': 'washing_machine_pump_replacement',
      });
      expect({legacy, abstention, drain, pump}, hasLength(4));
    });

    test('copies immutable lists, compares values, and never logs content', () {
      final json = diagnosisJson();
      final result = AiDiagnosis.fromJson(json);
      final copy = AiDiagnosis.fromJson(diagnosisJson());
      (json['follow_up_questions'] as List).clear();
      (json['info_needed'] as List).clear();
      expect(result, copy);
      expect(result.hashCode, copy.hashCode);
      expect(result.followUpQuestions, hasLength(1));
      expect(result.infoNeeded, hasLength(1));
      expect(() => result.followUpQuestions.clear(), throwsUnsupportedError);
      expect(() => result.infoNeeded.add('change'), throwsUnsupportedError);
      final previous = EquatableConfig.stringify;
      EquatableConfig.stringify = true;
      try {
        expect(result.toString(), 'AiDiagnosis');
      } finally {
        EquatableConfig.stringify = previous;
      }
    });
  });
}
