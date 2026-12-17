import 'maintenance.dart';

// A hint stands for a concrete appliance, not the generic Appliance repair category.
RepairScope? matchRepairScope(
  String description, {
  ApplianceType? applianceType,
}) {
  final text = _repairText(description);
  if (text == null) return null;
  final words = text.split(' ');
  final type = {
    ?applianceType,
    if (words.contains('washer')) ApplianceType.washingMachine,
    if (words.contains('ac')) ApplianceType.airConditioner,
  }.singleOrNull;
  if (type == null) return null;

  final rule = _scopes.entries
      .where((e) => e.value.hasMatch(text))
      .singleOrNull;
  if (rule == null || rule.key.applianceType != type) return null;
  // A negative symptom is evidence; negation outside it can reverse the request.
  final rest = text.replaceAll(rule.value, ' ').replaceAll(_notCooling, ' ');
  return _unresolved.hasMatch(rest) ? null : rule.key;
}

bool conflictsWithRepairAppliance(String description, ApplianceType candidate) {
  final text = _repairText(description);
  if (text == null) return true;
  final other = candidate == ApplianceType.washingMachine ? 'ac' : 'washer';
  return text.split(' ').contains(other);
}

String? _repairText(String description) {
  var text = description
      .toLowerCase()
      .replaceAll(RegExp(r"['’ـ\u064B-\u065F\u0670]"), '')
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp(r'[^a-z0-9ء-ي]+'), ' ')
      .trim();
  if (_otherAppliance.hasMatch(text)) return null;
  for (final alias in _aliases.entries) {
    text = text.replaceAll(alias.key, ' ${alias.value}');
  }
  return text.replaceAll(_articles, '').trim();
}

// Explicit space boundaries work for both scripts, unlike RegExp's ASCII \b.
RegExp _phrase(String pattern) => RegExp('(?:^| )(?:$pattern)(?= |\$)');

const _ar = r'و?(?:ال|بال|لل|ب|ل)?';
final _otherAppliance = _phrase(
  'fridges?|refrigerators?|freezers?|dish ?washers?|dryers?|oven|stove|'
  'heater|microwave|air fryer|sink|pressure washer|(?:ceiling|table|standing) fan|'
  '$_ar(?:[ثت]لاج(?:ه|تي)|فريزر|فرن|بوتاجاز|سخان|مجفف|ميكروويف|حوض المطبخ|'
  'غسال(?:ه|تي) (?:ال|لل)?(?:اطباق|صحون|مواعين)|مروحه (?:ال)?سقف)',
);
final _articles = _phrase('a|an|the|my|our|its');
final _aliases = {
  _phrase('washers?|washing machines?|$_arغسال(?:ه|تي)(?: الملابس)?'): 'washer',
  _phrase(
    'a ?cs?|air ?con(?:dition(?:ers?|ing))?|$_ar(?:تكي?يف|مكيف)(?: الهواء)?',
  ): 'ac',
  _phrase('pumps?|$_ar(?:مضخه|ط[لر]مبه)'): 'pump',
  _phrase('fans?|$_arمروحه'): 'fan',
  _phrase('filters?|$_ar(?:فلتره?|فلاتر|مرشح)'): 'filter',
};

const _cannot = 'will not|wont|does not|doesnt|cannot|cant|fails to|unable to';
const _pump = '(?:washer )?(?:(?:drain|water) )?pump';
const _fan = 'fan(?: (?:(?:on|of) )?ac)?';
const _filter = 'filter(?: (?:(?:on|of) )?ac)?';
const _dirty =
    '(?:(?:visibly|very) )?(?:dirty|dusty)|متسخه?|وسخه?|مليانه? تراب';
const _clean = 'cleaning|تن[ظض]يف';
// "Replace the pump hose" requests a different part than "replace the pump".
const _objectEnd =
    r'(?=$| (?:on|in|of|for|please|today|requested|ac|washer|في|بتاع|(?:ال)?(?:صرف|تصريف))(?: |$))';
const _request = r'(?:^|please |to |(?:can|could) you )';
final _scopes = {
  RepairScope.washingMachineDrainService: _phrase(
    '(?:$_cannot) drain|(?:not|isnt|stopped) draining|drain(?:s|ing)? slowly|drain service|'
    '(?:blocked|clogged) drain|drain(?: hose)? (?:is )?(?:blocked|clogged)|'
    '(?:(?:standing|leaves) water|water (?:remains|stays|(?:is )?(?:left|stuck|trapped))) '
    '(?:in|inside) (?:drum|washer)|'
    '(?:لا|لم|مش) (?:بتصرف|تصرف|بتطرد)|(?:م|ما ?)?بتصرفش|'
    '(?:الماء|المياه|الميه) (?:واقفه?|بتفضل|باقيه) (?:في|جوه|داخل) (?:الحله|washer)',
  ),
  RepairScope.washingMachinePumpReplacement: _phrase(
    '(?:replace|change|استبدال|تغيير|تبديل|اغير|استبدل) $_pump$_objectEnd|'
    'pump (?:replacement$_objectEnd|needs (?:replacing|replacement|to be replaced))|'
    'needs? replacement $_pump$_objectEnd|'
    '(?:need|want) $_pump replaced',
  ),
  RepairScope.airConditionerCleaning: _phrase(
    '(?:$_dirty) (?:ac|filter)|(?:ac|$_filter) (?:is |are )?(?:$_dirty)|'
    '(?:clogged|blocked) (?:ac )?filter|$_filter (?:is |are )?(?:clogged|blocked|مسدود)|'
    '(?:${_request}clean|$_clean|ن[ظض]ف) (?:ac filter|filter|ac)$_objectEnd|'
    '(?:ac|$_filter) (?:cleaning|needs? (?:cleaning|to be cleaned)|محتاجه? (?:تن[ظض]يف|يتن[ظض]ف))|'
    '(?:need|want) (?:ac )?filter cleaned',
  ),
  RepairScope.airConditionerFanRepair: _phrase(
    '(?:repair|fix|اصلاح|تصليح|اصلح|صلح) (?:ac )?fan$_objectEnd|'
    '$_fan (?:repair$_objectEnd|needs (?:repair|fixing|to be repaired)|'
    '(?:$_cannot) (?:spin|turn|run)|(?:is not|not|isnt|(?:has )?stopped) (?:spinning|turning|running)|'
    '(?:مش|لا|لم) (?:بتلف|تلف|بتدور|تدور|شغاله|تعمل)|(?:م|ما ?)?بت(?:لف|دور)ش|متوقفه|واقفه)',
  ),
};

// Weak cooling alone never selects work, but can accompany an explicit symptom.
final _notCooling = _phrase('(?:$_cannot) cool|(?:not|isnt) cooling|مش بيبرد');
final _unresolved = _phrase(
  'no|not|never|dont|doesnt|didnt|isnt|wont|cant|without|unnecessary|'
  'maybe|might|perhaps|possibly|whether|or|if|instead|should i|do i need|'
  'already|previously|completed|finished|skip|avoid|cancel|replace|replacement|repair|fix|clean|'
  'و?(?:لا|لم|لن|ليس|ليست|مش|ما|مفيش|بدون|غير|بلاش|او|ربما|هل|ممكن يكون|تم|'
  'تغيير|استبدال|اصلاح|تصليح|تن[ظض]يف)',
);
