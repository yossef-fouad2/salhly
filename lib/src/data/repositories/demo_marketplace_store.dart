import '../models/marketplace.dart';
import '../models/maintenance.dart';
import '../models/matching.dart';
import '../models/provider_profile.dart';
import '../models/provider_avatar.dart';
import '../models/service_request.dart';
import '../models/user_model.dart';
import 'catalog_repository.dart';

/// Session-local synthetic data shared by marketplace and maintenance repositories.
/// This is not an authorization boundary or a substitute for production RLS.
class DemoMarketplaceStore {
  DemoMarketplaceStore() {
    final timestamp = DateTime.utc(2026, 11, 11);
    matchingProfiles.addAll({
      sampleProviderId: ProviderMatchingProfile(
        providerId: sampleProviderId,
        providerName: 'Sample Marketplace Provider',
        discoverable: true,
        latitude: 30.04,
        longitude: 31.24,
        experienceYears: const {'demo-plumbing': 4},
        revision: 1,
        consentedAt: timestamp,
        updatedAt: timestamp,
      ),
      'demo-matching-new': ProviderMatchingProfile(
        providerId: 'demo-matching-new',
        providerName: 'Sample New Provider',
        discoverable: true,
        revision: 1,
        consentedAt: timestamp,
        updatedAt: timestamp,
      ),
      'demo-matching-experienced': ProviderMatchingProfile(
        providerId: 'demo-matching-experienced',
        providerName: 'Sample Experienced Provider',
        discoverable: true,
        latitude: 30.12,
        longitude: 31.35,
        experienceYears: const {'demo-plumbing': 10},
        revision: 1,
        consentedAt: timestamp,
        updatedAt: timestamp,
      ),
    });
    for (final id in const ['demo-matching-new', 'demo-matching-experienced']) {
      matchingProviders[id] = DemoMarketplaceProvider(
        skillIds: const ['demo-plumbing'],
        serviceAreas: const ['Cairo'],
      );
    }
    matchingAvailability.addAll({
      sampleProviderId: const [
        ProviderAvailability(weekday: 1, startMinute: 540, endMinute: 1020),
      ],
      'demo-matching-new': const [],
      'demo-matching-experienced': const [
        ProviderAvailability(weekday: 1, startMinute: 600, endMinute: 1080),
      ],
    });
    for (final provider in maintenanceProviders) {
      providers[provider.id] = DemoMarketplaceProvider(
        skillIds: ['demo-${provider.type.categorySlug.replaceAll('_', '-')}'],
        serviceAreas: const ['Cairo', 'القاهرة'],
      );
    }
  }

  /// Populated startup fixtures; the ordinary constructor stays transaction-empty.
  factory DemoMarketplaceStore.prototype({DateTime? now}) {
    final store = DemoMarketplaceStore();
    store._prototypeSeededAt = (now ?? DateTime.now()).toUtc();
    store._seedPrototype();
    return store;
  }

  static const sampleProviderId = 'demo-marketplace-provider';
  static const sampleCustomerId = 'demo-customer';
  // Prices reused from the prototype's seeded service quotes, not market prices.
  static const sampleOfferAmounts = {
    sampleProviderId: 35000,
    'demo-washer-one': 65000,
    'demo-washer-two': 75000,
    'demo-ac-one': 95000,
    'demo-ac-two': 80000,
  };
  static const maintenanceProviders = [
    (
      id: 'demo-washer-one',
      email: 'washer1@salahly.demo',
      name: 'Sample Washer Provider 1',
      type: ApplianceType.washingMachine,
    ),
    (
      id: 'demo-washer-two',
      email: 'washer2@salahly.demo',
      name: 'Sample Washer Provider 2',
      type: ApplianceType.washingMachine,
    ),
    (
      id: 'demo-ac-one',
      email: 'ac1@salahly.demo',
      name: 'Sample AC Provider 1',
      type: ApplianceType.airConditioner,
    ),
    (
      id: 'demo-ac-two',
      email: 'ac2@salahly.demo',
      name: 'Sample AC Provider 2',
      type: ApplianceType.airConditioner,
    ),
  ];

  final requests = <String, ServiceRequest>{};
  final listings = <String, MarketplaceListing>{};
  final quotes = <String, ProviderQuote>{};
  final jobs = <String, ServiceJob>{};
  final reviews = <String, int>{};
  final avatars = <String, ProviderAvatar>{};
  final _capacity = <String, DemoProviderCapacityClaim>{};
  final _jobClaimTokens = <String, String>{};
  final _lastReleasedAt = <String, DateTime>{};
  final matchingProfiles = <String, ProviderMatchingProfile>{};
  // Discovery-only fixtures cannot submit M7 quotes or impersonate accounts.
  final matchingProviders = <String, DemoMarketplaceProvider>{};
  final matchingAvailability = <String, List<ProviderAvailability>>{};
  MatchingRules matchingRules = const MatchingRules();
  DateTime? _prototypeSeededAt;
  DateTime? get prototypeSeededAt => _prototypeSeededAt;

  // A separate, explicitly labelled fixture, never a review of an M5 submission.
  final providers = <String, DemoMarketplaceProvider>{
    sampleProviderId: DemoMarketplaceProvider(
      skillIds: const ['demo-plumbing'],
      serviceAreas: const ['Cairo', 'القاهرة'],
    ),
  };

  Map<String, DemoProviderCapacityClaim> get capacityClaims =>
      Map.unmodifiable(_capacity);

  DateTime? lastCapacityRelease(String providerId) =>
      _lastReleasedAt[providerId];

  static bool occupiesCapacity(JobStatus status) => const {
    JobStatus.selected,
    JobStatus.onTheWay,
    JobStatus.inProgress,
  }.contains(status);

  bool hasPhysicalJob(String providerId) => jobs.values.any(
    (job) => job.providerId == providerId && occupiesCapacity(job.status),
  );

  DemoProviderCapacityClaim? capacityFor(String providerId, DateTime now) {
    final claim = _capacity[providerId];
    return claim != null && claim.activeAt(now) ? claim : null;
  }

  bool canAcquireCapacity(String providerId, DateTime now) =>
      capacityFor(providerId, now) == null && !hasPhysicalJob(providerId);

  bool acquireCapacity(DemoProviderCapacityClaim claim, DateTime now) {
    if (!claim.activeAt(now) || !canAcquireCapacity(claim.providerId, now)) {
      return false;
    }
    _capacity[claim.providerId] = claim;
    return true;
  }

  bool transferCapacity({
    required DemoProviderCapacityClaim previous,
    required DemoProviderCapacityClaim next,
    required DateTime now,
  }) {
    final current = capacityFor(previous.providerId, now);
    if (current == null ||
        !current.sameBinding(previous) ||
        next.providerId != previous.providerId ||
        next.token != previous.token ||
        !next.activeAt(now) ||
        hasPhysicalJob(previous.providerId)) {
      return false;
    }
    _capacity[previous.providerId] = next;
    return true;
  }

  bool releaseCapacity(DemoProviderCapacityClaim claim, DateTime now) {
    final current = _capacity[claim.providerId];
    if (current == null || !current.sameBinding(claim)) return false;
    _capacity.remove(claim.providerId);
    _lastReleasedAt[claim.providerId] = now;
    return true;
  }

  bool acquireJobCapacity(ServiceJob job, String token, DateTime now) {
    if (!acquireCapacity(
      DemoProviderCapacityClaim(
        providerId: job.providerId,
        source: DemoCapacitySource.serviceJob,
        sourceId: job.id,
        token: token,
      ),
      now,
    )) {
      return false;
    }
    _jobClaimTokens[job.id] = token;
    return true;
  }

  void releaseJobCapacity(ServiceJob job, DateTime now) {
    final token = _jobClaimTokens[job.id];
    // Legacy jobs have no invented binding and cannot release a newer claim.
    if (token == null) return;
    releaseCapacity(
      DemoProviderCapacityClaim(
        providerId: job.providerId,
        source: DemoCapacitySource.serviceJob,
        sourceId: job.id,
        token: token,
      ),
      now,
    );
  }

  void _seedPrototype() {
    final now = _prototypeSeededAt!;
    final today = DateTime.utc(now.year, now.month, now.day);
    String id(String prefix, int number) =>
        '$prefix-0000-4000-8000-${number.toString().padLeft(12, '0')}';

    ServiceRequest request(
      int number,
      String categoryId,
      String title,
      String details,
      DateTime createdAt, {
      bool publish = true,
      ServiceRequestStatus status = ServiceRequestStatus.open,
      DateTime? preferredAt,
      DateTime? cancelledAt,
    }) {
      final category = CatalogRepository.demoCategories.singleWhere(
        (item) => item.id == categoryId,
      );
      final value = ServiceRequest(
        id: id('73100000', number),
        customerId: sampleCustomerId,
        categoryId: category.id,
        categoryNameEn: category.nameEn,
        categoryNameAr: category.nameAr,
        categoryIconKey: category.iconKey,
        title: 'Sample: $title',
        description:
            'Synthetic prototype scenario. $details No real customer is represented.',
        city: 'Cairo',
        address: 'Sample unit $number, Prototype Building (not a real address)',
        status: status,
        createdAt: createdAt,
        consentedAt: createdAt,
        preferredAt: preferredAt,
        cancelledAt: cancelledAt,
      );
      requests[value.id] = value;
      if (publish) {
        listings[value.id] = MarketplaceListing(
          requestId: value.id,
          categoryId: category.id,
          categoryNameEn: category.nameEn,
          categoryNameAr: category.nameAr,
          categoryIconKey: category.iconKey,
          summary:
              'Sample: $details This is a synthetic request, not a real booking.',
          city: 'Cairo',
          publishedAt: createdAt.add(const Duration(minutes: 1)),
          requestStatus: status,
        );
      }
      return value;
    }

    ProviderQuote quote(
      int number,
      ServiceRequest request,
      String providerId,
      int amountMinor, {
      QuoteStatus status = QuoteStatus.pending,
      DateTime? updatedAt,
      int minute = 2,
    }) {
      final name = providerId == sampleProviderId
          ? 'Sample Marketplace Provider'
          : maintenanceProviders
                .singleWhere((item) => item.id == providerId)
                .name;
      final createdAt = request.createdAt.add(Duration(minutes: minute));
      final value = ProviderQuote(
        id: id('73200000', number),
        requestId: request.id,
        providerId: providerId,
        providerName: name,
        amountMinor: amountMinor,
        currency: QuoteDraft.currency,
        durationMinutes: 90,
        notes:
            'SAMPLE service quote: labour for the described work. '
            'Replacement parts and extra work require a separate agreed quote. Not a market price.',
        revision: 1,
        status: status,
        createdAt: createdAt,
        updatedAt: updatedAt ?? createdAt,
      );
      quotes[value.id] = value;
      return value;
    }

    void job(
      int number,
      ServiceRequest request,
      ProviderQuote quote,
      JobStatus status,
    ) {
      const path = [
        JobStatus.selected,
        JobStatus.onTheWay,
        JobStatus.inProgress,
        JobStatus.awaitingConfirmation,
        JobStatus.completed,
      ];
      const minutes = [4, 5, 20, 75, 90];
      final history = [
        for (var index = 0; index <= path.indexOf(status); index++)
          JobHistoryEntry(
            id: id('73400000', number * 10 + index),
            status: path[index],
            fromStatus: index == 0 ? null : path[index - 1],
            actorId: index == 0 || path[index] == JobStatus.completed
                ? sampleCustomerId
                : quote.providerId,
            createdAt: request.createdAt.add(Duration(minutes: minutes[index])),
          ),
      ];
      jobs[id('73300000', number)] = ServiceJob(
        id: id('73300000', number),
        requestId: request.id,
        quoteId: quote.id,
        quoteRevision: quote.revision,
        customerId: sampleCustomerId,
        providerId: quote.providerId,
        providerName: quote.providerName,
        amountMinor: quote.amountMinor,
        currency: quote.currency,
        durationMinutes: quote.durationMinutes,
        notes: quote.notes,
        status: status,
        createdAt: history.first.createdAt,
        updatedAt: history.last.createdAt,
        requestTitle: request.title,
        requestDescription: request.description,
        city: request.city,
        address: request.address,
        preferredAt: request.preferredAt,
        history: history,
      );
    }

    final washer = request(
      1,
      'demo-appliance-repair',
      'Washer will not drain',
      'A kitchen washing machine stops before the final drain cycle.',
      now.subtract(const Duration(hours: 4)),
      preferredAt: now.add(const Duration(days: 1)),
    );
    quote(1, washer, 'demo-washer-one', 65000);
    quote(2, washer, 'demo-washer-two', 75000, minute: 3);

    final cooling = request(
      2,
      'demo-air-conditioning',
      'Living-room AC is not cooling',
      'A living-room air conditioner runs but does not cool the room.',
      now.subtract(const Duration(days: 1)),
    );
    quote(3, cooling, 'demo-ac-one', 95000);
    request(
      3,
      'demo-plumbing',
      'Kitchen tap is dripping',
      'The kitchen tap drips after it has been turned off.',
      now.subtract(const Duration(hours: 6)),
    );
    request(
      4,
      'demo-appliance-repair',
      'Washer vibrates during spin',
      'A utility-room washing machine vibrates strongly during its spin cycle.',
      now.subtract(const Duration(hours: 1)),
      publish: false,
    );

    final active = request(
      5,
      'demo-appliance-repair',
      'Washer door seal service',
      'A washing machine door seal needs a service visit.',
      now.subtract(const Duration(minutes: 45)),
      status: ServiceRequestStatus.assigned,
    );
    final activeSelection = active.createdAt.add(const Duration(minutes: 4));
    final activeQuote = quote(
      4,
      active,
      'demo-washer-one',
      45000,
      status: QuoteStatus.accepted,
      updatedAt: activeSelection,
    );
    quote(
      5,
      active,
      'demo-washer-two',
      50000,
      minute: 3,
      status: QuoteStatus.notSelected,
      updatedAt: activeSelection,
    );
    job(1, active, activeQuote, JobStatus.onTheWay);

    final completed = request(
      6,
      'demo-air-conditioning',
      'Bedroom AC cleaning',
      'A bedroom air conditioner needs a routine cleaning service.',
      today.subtract(const Duration(days: 10)).add(const Duration(hours: 9)),
      status: ServiceRequestStatus.assigned,
    );
    final completedSelection = completed.createdAt.add(
      const Duration(minutes: 4),
    );
    final completedQuote = quote(
      6,
      completed,
      'demo-ac-two',
      80000,
      status: QuoteStatus.accepted,
      updatedAt: completedSelection,
    );
    quote(
      7,
      completed,
      'demo-ac-one',
      90000,
      minute: 3,
      status: QuoteStatus.notSelected,
      updatedAt: completedSelection,
    );
    job(2, completed, completedQuote, JobStatus.completed);

    final confirmation = request(
      7,
      'demo-plumbing',
      'Bathroom tap repair',
      'A bathroom tap leaks around its handle and needs repair.',
      now.subtract(const Duration(hours: 3)),
      status: ServiceRequestStatus.assigned,
    );
    final confirmationQuote = quote(
      8,
      confirmation,
      sampleProviderId,
      35000,
      status: QuoteStatus.accepted,
      updatedAt: confirmation.createdAt.add(const Duration(minutes: 4)),
    );
    job(3, confirmation, confirmationQuote, JobStatus.awaitingConfirmation);

    final cancelledAt = now.subtract(const Duration(days: 2));
    final cancelled = request(
      8,
      'demo-appliance-repair',
      'Cancelled washer check',
      'A spare washing machine needs a general service check.',
      cancelledAt.subtract(const Duration(hours: 1)),
      status: ServiceRequestStatus.cancelled,
      cancelledAt: cancelledAt,
    );
    quote(
      9,
      cancelled,
      'demo-washer-two',
      40000,
      status: QuoteStatus.cancelled,
      updatedAt: cancelledAt,
    );

    // Keep every prototype discovery timestamp relative to its injected clock.
    for (final profile in matchingProfiles.values.toList()) {
      matchingProfiles[profile.providerId] = ProviderMatchingProfile(
        providerId: profile.providerId,
        providerName: profile.providerName,
        discoverable: profile.discoverable,
        latitude: profile.latitude,
        longitude: profile.longitude,
        experienceYears: profile.experienceYears,
        revision: profile.revision,
        consentedAt: now.subtract(const Duration(days: 30)),
        updatedAt: now.subtract(const Duration(days: 1)),
      );
    }
    for (final (index, provider) in maintenanceProviders.indexed) {
      final categoryId = providers[provider.id]!.skillIds.single;
      matchingProfiles[provider.id] = ProviderMatchingProfile(
        providerId: provider.id,
        providerName: provider.name,
        discoverable: true,
        latitude: double.parse((30.04 + index * .01).toStringAsFixed(2)),
        longitude: double.parse((31.24 + index * .01).toStringAsFixed(2)),
        experienceYears: {categoryId: 3 + index * 2},
        revision: 1,
        consentedAt: now.subtract(const Duration(days: 30)),
        updatedAt: now.subtract(const Duration(days: 1)),
      );
      matchingAvailability[provider.id] = [
        for (var weekday = 1; weekday <= 7; weekday++)
          ProviderAvailability(
            weekday: weekday,
            startMinute: 540,
            endMinute: 1020,
          ),
      ];
    }
  }

  void cancelRequest(ServiceRequest request) {
    requests[request.id] = request;
    final listing = listings[request.id];
    if (listing != null) {
      listings[request.id] = listing.withStatus(ServiceRequestStatus.cancelled);
    }
    for (final quote in quotes.values.toList()) {
      if (quote.requestId == request.id &&
          quote.status == QuoteStatus.pending) {
        quotes[quote.id] = quote.copyWith(
          status: QuoteStatus.cancelled,
          updatedAt: request.cancelledAt,
        );
      }
    }
  }
}

enum DemoCapacitySource { serviceJob, inspectionRequest, inspectionVisit }

class DemoProviderCapacityClaim {
  const DemoProviderCapacityClaim({
    required this.providerId,
    required this.source,
    required this.sourceId,
    required this.token,
    this.expiresAt,
  });

  final String providerId;
  final DemoCapacitySource source;
  final String sourceId;
  final String token;
  final DateTime? expiresAt;

  bool activeAt(DateTime now) => expiresAt == null || now.isBefore(expiresAt!);

  bool sameBinding(DemoProviderCapacityClaim other) =>
      providerId == other.providerId &&
      source == other.source &&
      sourceId == other.sourceId &&
      token == other.token;
}

class DemoMarketplaceProvider {
  DemoMarketplaceProvider({
    required List<String> skillIds,
    required List<String> serviceAreas,
    this.verified = true,
    this.role = UserRole.provider,
  }) : skillIds = List.unmodifiable(skillIds),
       serviceAreas = List.unmodifiable(serviceAreas);

  final List<String> skillIds;
  final List<String> serviceAreas;
  final bool verified;
  final UserRole role;
}
