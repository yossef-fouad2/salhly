import 'package:equatable/equatable.dart';

import 'maintenance.dart';

enum AiConfidence { low, medium, high }

final class AiDiagnosis extends Equatable {
  AiDiagnosis({
    required this.categorySlug,
    required this.title,
    required this.description,
    required this.confidence,
    required List<String> followUpQuestions,
    required List<String> infoNeeded,
    required this.uncertaintyNotes,
    required this.safetyNotice,
    this.repairScope,
    bool hasRepairScopeAssessment = false,
  }) : hasRepairScopeAssessment =
           hasRepairScopeAssessment || repairScope != null,
       followUpQuestions = List.unmodifiable(followUpQuestions),
       infoNeeded = List.unmodifiable(infoNeeded) {
    final scope = repairScope;
    if (scope != null &&
        (confidence == AiConfidence.low ||
            scope.applianceType.categorySlug != categorySlug)) {
      throw const FormatException();
    }
  }

  factory AiDiagnosis.fromJson(Object? value) {
    const requiredKeys = {
      'likely_category',
      'suggested_title',
      'suggested_description',
      'confidence',
      'follow_up_questions',
      'info_needed',
      'uncertainty_notes',
      'safety_notice',
    };
    if (value is! Map<String, Object?> ||
        !requiredKeys.every(value.containsKey) ||
        value.keys.any(
          (key) => !requiredKeys.contains(key) && key != 'repair_scope',
        )) {
      throw const FormatException();
    }
    String text(String key, int minimum, int maximum) {
      final field = value[key];
      if (field is! String ||
          field.runes.length > maximum ||
          field.trim().runes.length < minimum) {
        throw const FormatException();
      }
      return field;
    }

    List<String> texts(String key) {
      final field = value[key];
      if (field is! List || field.length > 5) {
        throw const FormatException();
      }
      return [
        for (final item in field)
          if (item is String &&
              item.trim().isNotEmpty &&
              item.runes.length <= 240)
            item
          else
            throw const FormatException(),
      ];
    }

    final category = text('likely_category', 1, 80);
    if (!RegExp(r'^[a-z0-9]+(?:[_-][a-z0-9]+)*$').hasMatch(category)) {
      throw const FormatException();
    }
    final confidence = switch (value['confidence']) {
      'low' => AiConfidence.low,
      'medium' => AiConfidence.medium,
      'high' => AiConfidence.high,
      _ => throw const FormatException(),
    };
    final repairScope = switch (value['repair_scope']) {
      null => null,
      final String code => RepairScope.values.firstWhere(
        (scope) => scope.wireName == code,
        orElse: () => throw const FormatException(),
      ),
      _ => throw const FormatException(),
    };
    return AiDiagnosis(
      categorySlug: category,
      title: text('suggested_title', 5, 120),
      description: text('suggested_description', 10, 1000),
      confidence: confidence,
      followUpQuestions: texts('follow_up_questions'),
      infoNeeded: texts('info_needed'),
      uncertaintyNotes: text('uncertainty_notes', 1, 500),
      safetyNotice: value['safety_notice'] == null
          ? null
          : text('safety_notice', 1, 300),
      repairScope: repairScope,
      hasRepairScopeAssessment: value.containsKey('repair_scope'),
    );
  }

  final String categorySlug;
  final String title;
  final String description;
  final AiConfidence confidence;
  final List<String> followUpQuestions;
  final List<String> infoNeeded;
  final String uncertaintyNotes;
  final String? safetyNotice;
  final RepairScope? repairScope;
  // An explicit v2 null is an abstention; legacy replies were not assessed.
  final bool hasRepairScopeAssessment;

  @override
  bool get stringify => false;

  @override
  List<Object?> get props => [
    categorySlug,
    title,
    description,
    confidence,
    followUpQuestions,
    infoNeeded,
    uncertaintyNotes,
    safetyNotice,
    repairScope,
    hasRepairScopeAssessment,
  ];
}
