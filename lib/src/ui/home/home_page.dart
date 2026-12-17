// Customer design guidance: Unslop by Damir Sokolovsky (@heydamir), CC BY 4.0.
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:salahly/src/data/models/service_category.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/repositories/catalog_repository.dart';
import 'package:salahly/src/extensions/context_extension.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/shared/enums/button_enums.dart';
import 'package:salahly/src/shared/motion/app_motion.dart';
import 'package:salahly/src/shared/motion/pressable_scale.dart';
import 'package:salahly/src/shared/motion/staggered_entrance.dart';
import 'package:salahly/src/shared/widgets/app_button.dart';
import 'package:salahly/src/shared/widgets/app_empty_state.dart';
import 'package:salahly/src/shared/widgets/app_loading.dart';
import 'package:salahly/src/shared/widgets/app_text_field.dart';
import 'package:salahly/src/shared/widgets/customer_surface.dart';
import 'package:salahly/src/theme/theme_constants.dart';
import 'package:salahly/src/ui/auth/bloc/session_bloc.dart';
import 'package:salahly/src/ui/home/home_cubit.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = context.select((SessionBloc bloc) => bloc.state.user);
    if (user == null) return const SizedBox.shrink();

    return BlocProvider(
      key: ValueKey(user.id),
      create: (context) => HomeCubit(context.read<CatalogRepository>())..load(),
      child: user.role == UserRole.customer
          ? CustomerSurface(child: _HomeView(user: user))
          : _HomeView(user: user),
    );
  }
}

class _HomeView extends StatefulWidget {
  const _HomeView({required this.user});

  final AppUser user;

  @override
  State<_HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<_HomeView> {
  final _servicesKey = GlobalKey();
  final _search = TextEditingController();

  void _browseServices() {
    final target = _servicesKey.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: AppMotion.durationOf(context, AppDurations.quick),
      curve: AppCurves.decelerate,
    );
  }

  void _clearSearch() {
    _search.clear();
    context.read<HomeCubit>().search('');
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final isProvider = user.role == UserRole.provider;
    final isolateName =
        !isProvider &&
        (Directionality.of(context) == TextDirection.rtl ||
            Bidi.detectRtlDirectionality(user.name));
    return RefreshIndicator(
      onRefresh: context.read<HomeCubit>().load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Padding(
              padding: EdgeInsets.all(AppSpacing.pagePadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpacing.sm,
                    runSpacing: isProvider ? 0 : AppSpacing.sm,
                    children: [
                      Text(
                        'home.greeting'.tr(
                          namedArgs: {
                            'name': isolateName
                                ? '\u2068${user.name}\u2069'
                                : user.name,
                          },
                        ),
                        style: context.textTheme.bodyMedium?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => context.goNamed(AppRouteNames.profile),
                        icon: const Icon(Icons.location_on_outlined, size: 16),
                        label: Text(
                          user.city?.trim().isNotEmpty == true
                              ? user.city!
                              : 'home.add_city'.tr(),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: AppSpacing.sm),
                  if (isProvider) ...[
                    Text(
                      'home.provider_title'.tr(),
                      style: context.textTheme.displaySmall,
                    ),
                    SizedBox(height: AppSpacing.sm),
                    Text(
                      'home.provider_subtitle'.tr(),
                      style: context.textTheme.bodyLarge?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                    SizedBox(height: AppSpacing.lg),
                  ],
                  if (isProvider)
                    _DiscoveryCard(
                      isProvider: true,
                      onPressed: () =>
                          context.pushNamed(AppRouteNames.providerOnboarding),
                    )
                  else
                    _CustomerRequestPanel(
                      onPressed: () =>
                          context.pushNamed(AppRouteNames.createServiceRequest),
                      onBrowse: _browseServices,
                    ),
                  if (!isProvider) ...[
                    SizedBox(height: AppSpacing.xl),
                    Semantics(
                      header: true,
                      child: Text(
                        'home.management_title'.tr(),
                        style: context.textTheme.titleLarge,
                      ),
                    ),
                    SizedBox(height: AppSpacing.md),
                    const _HomeManagementLinks(),
                  ],
                  if (isProvider) ...[
                    SizedBox(height: AppSpacing.md),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        AppButton(
                          label: 'marketplace.browse_requests'.tr(),
                          variant: ButtonVariant.outline,
                          prefixIcon: const Icon(Icons.search_rounded),
                          onPressed: () => context.pushNamed(
                            AppRouteNames.providerRequestFeed,
                          ),
                        ),
                        AppButton(
                          label: 'marketplace.my_quotes'.tr(),
                          variant: ButtonVariant.outline,
                          prefixIcon: const Icon(Icons.request_quote_outlined),
                          onPressed: () =>
                              context.pushNamed(AppRouteNames.providerQuotes),
                        ),
                        AppButton(
                          key: const ValueKey('open-inspection-dispatch'),
                          label: 'dispatch.provider_open'.tr(),
                          variant: ButtonVariant.outline,
                          prefixIcon: const Icon(Icons.person_search_outlined),
                          onPressed: () => context.pushNamed(
                            AppRouteNames.inspectionDispatch,
                          ),
                        ),
                        AppButton(
                          label: 'marketplace.jobs'.tr(),
                          variant: ButtonVariant.outline,
                          prefixIcon: const Icon(
                            Icons.home_repair_service_outlined,
                          ),
                          onPressed: () =>
                              context.pushNamed(AppRouteNames.jobs),
                        ),
                        AppButton(
                          label: 'maintenance.pricing.open'.tr(),
                          variant: ButtonVariant.outline,
                          prefixIcon: const Icon(Icons.price_change_outlined),
                          onPressed: () =>
                              context.pushNamed(AppRouteNames.providerPricing),
                        ),
                      ],
                    ),
                  ],
                  SizedBox(height: AppSpacing.xl),
                  Row(
                    key: _servicesKey,
                    children: [
                      Expanded(
                        child: Text(
                          'home.services_title'.tr(),
                          style: context.textTheme.titleLarge,
                        ),
                      ),
                      BlocSelector<HomeCubit, HomeState, bool>(
                        selector: (state) => state.query.isNotEmpty,
                        builder: (context, hasQuery) => hasQuery
                            ? TextButton(
                                onPressed: _clearSearch,
                                child: Text('home.clear_search'.tr()),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                  SizedBox(height: AppSpacing.md),
                  AppTextField(
                    controller: _search,
                    hint: 'home.search_hint'.tr(),
                    prefixIcon: const Icon(Icons.search_rounded),
                    textInputAction: TextInputAction.search,
                    onChanged: context.read<HomeCubit>().search,
                    onFieldSubmitted: (_) => context.hideKeyboard(),
                  ),
                  SizedBox(height: AppSpacing.md),
                  BlocConsumer<HomeCubit, HomeState>(
                    listenWhen: (previous, current) =>
                        current.categories.isNotEmpty &&
                        current.errorMessage != null &&
                        previous.errorMessage != current.errorMessage,
                    listener: (context, state) =>
                        context.showErrorSnackBar(state.errorMessage!.tr()),
                    builder: (context, state) {
                      if (state.isLoading && state.categories.isEmpty) {
                        return Padding(
                          padding: EdgeInsets.all(AppSpacing.lg),
                          child: AppLoading(
                            message: 'common.loading'.tr(context: context),
                          ),
                        );
                      }
                      if (state.errorMessage != null &&
                          state.categories.isEmpty) {
                        return AppEmptyState(
                          icon: Icons.error_outline,
                          title: 'common.error'.tr(context: context),
                          subtitle: state.errorMessage!.tr(context: context),
                          actionLabel: 'common.retry'.tr(context: context),
                          onAction: context.read<HomeCubit>().load,
                        );
                      }
                      if (state.categories.isEmpty) {
                        return AppEmptyState(
                          icon: Icons.home_repair_service_outlined,
                          title:
                              (isProvider
                                      ? 'home.no_categories'
                                      : 'home.customer_no_categories')
                                  .tr(context: context),
                          actionLabel: 'common.retry'.tr(context: context),
                          onAction: context.read<HomeCubit>().load,
                        );
                      }
                      final categories = state.visibleCategories;
                      return StaggeredEntrance(
                        itemCount: state.categories.length,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            if (categories.isEmpty) {
                              return AppEmptyState(
                                icon: Icons.search_off,
                                title:
                                    (isProvider
                                            ? 'home.no_results'
                                            : 'home.customer_no_results')
                                        .tr(context: context),
                              );
                            }
                            final textScale =
                                MediaQuery.textScalerOf(context).scale(16) / 16;
                            final providerColumns =
                                textScale > 1.4 || constraints.maxWidth < 260
                                ? 1
                                : constraints.maxWidth >= 680
                                ? 3
                                : 2;
                            final columns = isProvider
                                ? providerColumns
                                : textScale > 1.4 || constraints.maxWidth < 600
                                ? 1
                                : 2;
                            final width =
                                (constraints.maxWidth -
                                    AppSpacing.ms * (columns - 1)) /
                                columns;
                            return Wrap(
                              spacing: AppSpacing.ms,
                              runSpacing: AppSpacing.ms,
                              children: [
                                for (final (index, category)
                                    in categories.indexed)
                                  SizedBox(
                                    key: ValueKey(category.id),
                                    width: width,
                                    child: EntranceItem(
                                      index: index,
                                      child: _CategoryCard(
                                        category: category,
                                        customerStyle: !isProvider,
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      );
                    },
                  ),
                  if (isProvider) ...[
                    SizedBox(height: AppSpacing.xl),
                    Card(
                      color: context.colors.surfaceContainerLow,
                      child: Padding(
                        padding: EdgeInsets.all(AppSpacing.lg),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'home.coming_next'.tr(),
                              style: context.textTheme.labelSmall?.copyWith(
                                color: context.colors.secondary,
                                letterSpacing: 1.4,
                              ),
                            ),
                            SizedBox(height: AppSpacing.sm),
                            Text(
                              'home.how_title'.tr(),
                              style: context.textTheme.titleLarge,
                            ),
                            SizedBox(height: AppSpacing.ms),
                            for (final (index, step) in const [
                              'home.step_request',
                              'home.step_quotes',
                              'home.step_choose',
                            ].indexed)
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  vertical: AppSpacing.sm,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 32,
                                      height: 32,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: context
                                            .colors
                                            .surfaceContainerLowest,
                                        borderRadius: AppBorders.sm,
                                      ),
                                      child: Text(
                                        '${index + 1}'.padLeft(2, '0'),
                                        style: context.textTheme.labelMedium,
                                      ),
                                    ),
                                    SizedBox(width: AppSpacing.ms),
                                    Expanded(child: Text(step.tr())),
                                  ],
                                ),
                              ),
                            SizedBox(height: AppSpacing.ms),
                            Text(
                              'home.provider_next'.tr(),
                              style: context.textTheme.bodySmall?.copyWith(
                                color: context.colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  SizedBox(height: AppSpacing.md),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeManagementLinks extends StatelessWidget {
  const _HomeManagementLinks();

  static const _destinations = [
    (
      key: 'home-bookings',
      title: 'bookings.title',
      description: 'home.bookings_description',
      icon: Icons.event_available_outlined,
      route: AppRouteNames.jobs,
    ),
    (
      key: 'home-requests',
      title: 'requests.history_title',
      description: 'home.requests_description',
      icon: Icons.receipt_long_outlined,
      route: AppRouteNames.serviceRequests,
    ),
    (
      key: 'home-appliances',
      title: 'maintenance.appliances.title',
      description: 'home.appliances_description',
      icon: Icons.kitchen_outlined,
      route: AppRouteNames.customerAppliances,
    ),
    (
      key: 'open-inspection-dispatch',
      title: 'dispatch.title',
      description: 'home.inspections_description',
      icon: Icons.manage_search_outlined,
      route: AppRouteNames.inspectionDispatch,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (index, destination) in _destinations.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 52,
                endIndent: 16,
                color: context.colors.outlineVariant,
              ),
            InkWell(
              key: ValueKey(destination.key),
              onTap: () => context.pushNamed(destination.route),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        destination.icon,
                        size: 20,
                        color: context.colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              destination.title.tr(),
                              style: context.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              destination.description.tr(),
                              style: context.textTheme.bodySmall?.copyWith(
                                color: context.colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      ExcludeSemantics(
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          size: 18,
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CustomerRequestPanel extends StatelessWidget {
  const _CustomerRequestPanel({
    required this.onPressed,
    required this.onBrowse,
  });

  final VoidCallback onPressed;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.home_repair_service_outlined,
                size: 20,
                color: context.colors.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'home.discovery_label'.tr(),
                  style: context.textTheme.labelMedium?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            header: true,
            child: Text(
              'home.discovery_title'.tr(),
              style: context.textTheme.headlineSmall?.copyWith(
                fontSize: 24,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'home.customer_subtitle'.tr(),
            style: context.textTheme.bodyMedium?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppButton(
                key: const ValueKey('home-request-service'),
                label: 'requests.new_request'.tr(),
                color: AppPalettes.amber,
                textColor: AppPalettes.ink,
                height: ButtonSize.small,
                labelStyle: CustomerSurface.actionStyle(context),
                borderRadius: const BorderRadius.all(Radius.circular(8)),
                suffixIcon: const Icon(
                  Icons.arrow_forward_rounded,
                  size: 18,
                  color: AppPalettes.ink,
                ),
                onPressed: onPressed,
              ),
              TextButton(
                key: const ValueKey('home-explore-services'),
                onPressed: onBrowse,
                child: Text(
                  'home.browse_services'.tr(),
                  style: CustomerSurface.actionStyle(context),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _DiscoveryCard extends StatelessWidget {
  const _DiscoveryCard({required this.isProvider, required this.onPressed});

  final bool isProvider;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppBorders.card,
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [
            AppPalettes.ink,
            Color.alphaBlend(
              AppPalettes.onInk.withValues(alpha: 0.1),
              AppPalettes.ink,
            ),
          ],
        ),
      ),
      child: ClipRRect(
        borderRadius: AppBorders.card,
        child: Stack(
          children: [
            PositionedDirectional(
              end: -24,
              top: -20,
              child: ExcludeSemantics(
                child: Icon(
                  isProvider
                      ? Icons.handyman_rounded
                      : Icons.home_repair_service_rounded,
                  size: 190,
                  color: AppPalettes.onInk.withValues(alpha: 0.05),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        isProvider ? Icons.badge_outlined : Icons.home_outlined,
                        color: AppPalettes.amber,
                        size: 18,
                      ),
                      SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          (isProvider
                                  ? 'home.provider_label'
                                  : 'home.discovery_label')
                              .tr(),
                          style: context.textTheme.labelSmall?.copyWith(
                            color: AppPalettes.amber,
                            letterSpacing: isProvider ? 1.3 : 0,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: AppSpacing.md),
                  Semantics(
                    header: true,
                    child: Text(
                      (isProvider
                              ? 'home.provider_card_title'
                              : 'home.discovery_title')
                          .tr(),
                      style:
                          (isProvider
                                  ? context.textTheme.headlineSmall
                                  : context.textTheme.headlineMedium)
                              ?.copyWith(color: AppPalettes.onInk),
                    ),
                  ),
                  SizedBox(height: AppSpacing.sm),
                  Text(
                    (isProvider
                            ? 'home.provider_card_body'
                            : 'home.customer_subtitle')
                        .tr(),
                    style: context.textTheme.bodyMedium?.copyWith(
                      color: AppPalettes.onInk.withValues(alpha: 0.85),
                    ),
                  ),
                  SizedBox(height: AppSpacing.lg),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      AppButton(
                        key: ValueKey(
                          isProvider
                              ? 'home-provider-setup'
                              : 'home-request-service',
                        ),
                        label:
                            (isProvider
                                    ? 'provider.open'
                                    : 'requests.new_request')
                                .tr(),
                        color: AppPalettes.amber,
                        textColor: AppPalettes.ink,
                        height: ButtonSize.large,
                        suffixIcon: const Icon(
                          Icons.arrow_forward_rounded,
                          color: AppPalettes.ink,
                          size: 20,
                        ),
                        onPressed: onPressed,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.category, this.customerStyle = false});

  final ServiceCategory category;
  final bool customerStyle;

  @override
  Widget build(BuildContext context) {
    final language = context.locale.languageCode;
    if (customerStyle) {
      return PressableScale(
        builder: (statesController) => Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            statesController: statesController,
            onTap: () => _showDetails(context),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _categoryIcon(category.iconKey, outlined: true),
                    size: 20,
                    color: context.colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          category.name(language),
                          style: context.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          category.description(language),
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  ExcludeSemantics(
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final (iconBackground, iconColor) = customerStyle
        ? (context.colors.surfaceContainerLow, context.colors.onSurfaceVariant)
        : switch (category.iconKey) {
            'electrical' || 'carpentry' => (
              context.appColors.warningContainer!,
              context.appColors.onWarningContainer!,
            ),
            'painting' => (
              context.appColors.successContainer!,
              context.appColors.onSuccessContainer!,
            ),
            _ => (
              context.colors.primaryContainer,
              context.colors.onPrimaryContainer,
            ),
          };
    return PressableScale(
      builder: (statesController) => Card(
        child: InkWell(
          statesController: statesController,
          onTap: () => _showDetails(context),
          borderRadius: AppBorders.card,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 152),
            child: Padding(
              padding: EdgeInsets.all(AppSpacing.md),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: iconBackground,
                      borderRadius: AppBorders.lg,
                    ),
                    child: Icon(
                      _categoryIcon(category.iconKey, outlined: customerStyle),
                      color: iconColor,
                      size: customerStyle ? 24 : 27,
                    ),
                  ),
                  SizedBox(height: AppSpacing.ms),
                  Text(
                    category.name(language),
                    textAlign: TextAlign.center,
                    style: context.textTheme.titleMedium,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showDetails(BuildContext context) {
    context.showAppBottomSheet<void>(
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (customerStyle)
                  Row(
                    children: [
                      Icon(
                        _categoryIcon(category.iconKey, outlined: true),
                        size: 20,
                        color: context.colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          category.name(context.locale.languageCode),
                          style: context.textTheme.headlineSmall?.copyWith(
                            fontSize: 24,
                          ),
                        ),
                      ),
                    ],
                  )
                else ...[
                  Icon(
                    _categoryIcon(category.iconKey),
                    color: context.colors.primary,
                  ),
                  SizedBox(height: AppSpacing.md),
                  Text(
                    category.name(context.locale.languageCode),
                    style: context.textTheme.headlineSmall,
                  ),
                ],
                SizedBox(height: AppSpacing.ms),
                Text(category.description(context.locale.languageCode)),
                SizedBox(height: AppSpacing.lg),
                if (customerStyle)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.colors.surfaceContainerLow,
                      borderRadius: const BorderRadius.all(Radius.circular(8)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'home.request_note_title'.tr(),
                            style: context.textTheme.labelLarge,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'home.category_soon'.tr(),
                            style: context.textTheme.bodySmall?.copyWith(
                              color: context.colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Text(
                    'home.category_soon'.tr(),
                    style: context.textTheme.bodyMedium?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: 'common.close'.tr(),
                  variant: ButtonVariant.ghost,
                  labelStyle: customerStyle
                      ? CustomerSurface.actionStyle(context)
                      : null,
                  borderRadius: customerStyle
                      ? const BorderRadius.all(Radius.circular(8))
                      : null,
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
                if (context.read<SessionBloc>().state.user?.role ==
                    UserRole.customer) ...[
                  SizedBox(height: AppSpacing.sm),
                  AppButton(
                    label: 'requests.request_service'.tr(),
                    isFullWidth: true,
                    labelStyle: customerStyle
                        ? CustomerSurface.actionStyle(context)
                        : null,
                    borderRadius: customerStyle
                        ? const BorderRadius.all(Radius.circular(8))
                        : null,
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      context.pushNamed(
                        AppRouteNames.createServiceRequest,
                        queryParameters: {'categoryId': category.id},
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

IconData _categoryIcon(String key, {bool outlined = false}) => switch (key) {
  'plumbing' => outlined ? Icons.plumbing_outlined : Icons.plumbing,
  'electrical' =>
    outlined ? Icons.electrical_services_outlined : Icons.electrical_services,
  'carpentry' => Icons.handyman_outlined,
  'air_conditioning' => outlined ? Icons.ac_unit_outlined : Icons.ac_unit,
  'appliance_repair' => Icons.kitchen_outlined,
  'painting' => Icons.format_paint_outlined,
  _ => Icons.home_repair_service_outlined,
};
