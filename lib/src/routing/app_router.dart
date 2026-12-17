import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../data/repositories/auth_repository.dart';
import '../data/models/user_model.dart';
import '../shared/motion/app_motion.dart';
import '../shared/widgets/app_empty_state.dart';
import '../theme/app_curves.dart';
import '../theme/app_durations.dart';
import '../theme/auth_theme.dart';
import '../ui/auth/bloc/auth_bloc.dart';
import '../ui/appliances/customer_appliances_page.dart';
import '../ui/auth/bloc/session_bloc.dart';
import '../ui/auth/forgot_password_screen.dart';
import '../ui/auth/login_screen.dart';
import '../ui/auth/reset_password_screen.dart';
import '../ui/auth/session_gate_page.dart';
import '../ui/auth/signup_screen.dart';
import '../ui/auth/verify_email_screen.dart';
import '../ui/home/home_page.dart';
import '../ui/dispatch/inspection_dispatch_page.dart';
import '../ui/marketplace/customer_quotes_page.dart';
import '../ui/marketplace/job_detail_page.dart';
import '../ui/marketplace/jobs_page.dart';
import '../ui/marketplace/provider_browse_page.dart';
import '../ui/marketplace/provider_quote_page.dart';
import '../ui/matching/provider_matching_settings_page.dart';
import '../ui/matching/request_matches_page.dart';
import '../ui/notifications/notifications_page.dart';
import '../ui/onboarding/onboarding_page.dart';
import '../ui/profile/profile_page.dart';
import '../ui/provider/provider_onboarding_page.dart';
import '../ui/provider/pricing/provider_pricing_page.dart';
import '../ui/requests/service_request_form_page.dart';
import '../ui/requests/service_request_history_page.dart';
import '../ui/requests/service_request_detail_page.dart';
import '../ui/shell/app_shell.dart';
import '../ui/security/security_alert_detail_page.dart';
import '../ui/security/security_guard_page.dart';
import '../ui/shell/animated_branch_container.dart';
import 'app_routes.dart';
import 'global_navigator.dart';

/// The single authorization gate for normal navigation and deep links.
String? redirectForSession(SessionState session, String location) {
  final isAuthPage = const {
    AppRoutes.login,
    AppRoutes.signup,
    AppRoutes.forgotPassword,
    AppRoutes.verifyEmail,
    AppRoutes.resetPassword,
    AppRoutes.onboarding,
  }.contains(location);

  switch (session.status) {
    case SessionStatus.unknown:
    case SessionStatus.failure:
      return location == AppRoutes.splash ? null : AppRoutes.splash;
    case SessionStatus.passwordRecovery:
      return location == AppRoutes.resetPassword
          ? null
          : AppRoutes.resetPassword;
    case SessionStatus.authenticated:
      if ((location == AppRoutes.secureGuard ||
              location.startsWith('${AppRoutes.secureGuard}/')) &&
          session.user?.isSecurityAdmin != true) {
        return AppRoutes.home;
      }
      if ((location == AppRoutes.providerOnboarding ||
              location.startsWith('/provider/')) &&
          session.user?.role != UserRole.provider) {
        return AppRoutes.home;
      }
      if ((location == AppRoutes.customerAppliances ||
              location.startsWith('${AppRoutes.customerAppliances}/') ||
              location == AppRoutes.serviceRequests ||
              location.startsWith('${AppRoutes.serviceRequests}/')) &&
          session.user?.role != UserRole.customer) {
        return AppRoutes.home;
      }
      return isAuthPage || location == AppRoutes.splash ? AppRoutes.home : null;
    case SessionStatus.unauthenticated:
      return isAuthPage ? null : AppRoutes.login;
  }
}

class AppRouter {
  AppRouter(SessionBloc session, {String initialLocation = AppRoutes.home})
    : _refresh = _SessionRefresh(session.stream) {
    router = GoRouter(
      navigatorKey: rootNavigatorKey,
      initialLocation: initialLocation,
      refreshListenable: _refresh,
      redirect: (_, state) =>
          redirectForSession(session.state, state.matchedLocation),
      routes: [
        GoRoute(
          path: AppRoutes.splash,
          name: AppRouteNames.splash,
          builder: (_, _) => const AuthTheme(child: SessionGatePage()),
        ),
        GoRoute(
          path: AppRoutes.onboarding,
          name: AppRouteNames.onboarding,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            const AuthTheme(child: OnboardingPage()),
          ),
        ),
        GoRoute(
          path: AppRoutes.login,
          name: AppRouteNames.login,
          pageBuilder: (context, state) =>
              _authPage(context, state, const LoginScreen()),
        ),
        GoRoute(
          path: AppRoutes.signup,
          name: AppRouteNames.signup,
          pageBuilder: (context, state) => _authPage(
            context,
            state,
            SignupScreen(
              initialRole:
                  state.uri.queryParameters['role'] == UserRole.provider.name
                  ? UserRole.provider
                  : UserRole.customer,
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.forgotPassword,
          name: AppRouteNames.forgotPassword,
          pageBuilder: (context, state) =>
              _authPage(context, state, const ForgotPasswordScreen()),
        ),
        GoRoute(
          path: AppRoutes.verifyEmail,
          name: AppRouteNames.verifyEmail,
          pageBuilder: (context, state) => _authPage(
            context,
            state,
            VerifyEmailScreen(email: state.uri.queryParameters['email'] ?? ''),
          ),
        ),
        GoRoute(
          path: AppRoutes.resetPassword,
          name: AppRouteNames.resetPassword,
          pageBuilder: (context, state) => _authPage(
            context,
            state,
            ResetPasswordScreen(
              email: state.uri.queryParameters['email'] ?? '',
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.providerOnboarding,
          name: AppRouteNames.providerOnboarding,
          // Account changes must also remove this page's private preview dialogs.
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            const ProviderOnboardingPage(),
            pageKey: ValueKey('provider-${session.state.user?.id}'),
          ),
        ),
        GoRoute(
          path: AppRoutes.serviceRequests,
          name: AppRouteNames.serviceRequests,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            ServiceRequestHistoryPage(
              userId: session.state.user?.id ?? '',
              applianceId: state.uri.queryParameters['applianceId'],
            ),
            pageKey: ValueKey((
              'requests',
              session.state.user?.id,
              state.uri.queryParameters['applianceId'],
            )),
          ),
        ),
        GoRoute(
          path: AppRoutes.createServiceRequest,
          name: AppRouteNames.createServiceRequest,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            ServiceRequestFormPage(
              userId: session.state.user?.id ?? '',
              initialCategoryId: state.uri.queryParameters['categoryId'],
              initialApplianceId: state.uri.queryParameters['applianceId'],
              initialCity: session.state.user?.city ?? '',
            ),
            pageKey: ValueKey((
              'request-form',
              session.state.user?.id,
              state.uri.queryParameters['categoryId'],
              state.uri.queryParameters['applianceId'],
            )),
          ),
        ),
        GoRoute(
          path: AppRoutes.requestQuotes,
          name: AppRouteNames.requestQuotes,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            CustomerQuotesPage(
              userId: session.state.user?.id ?? '',
              requestId: state.pathParameters['requestId']!,
            ),
            pageKey: ValueKey(
              'request-quotes-${session.state.user?.id}-${state.pathParameters['requestId']}',
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.requestMatches,
          name: AppRouteNames.requestMatches,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            RequestMatchesPage(
              userId: session.state.user?.id ?? '',
              requestId: state.pathParameters['requestId']!,
            ),
            pageKey: ValueKey(
              'matching-${session.state.user?.id}-${state.pathParameters['requestId']}',
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.providerMatchingSettings,
          name: AppRouteNames.providerMatchingSettings,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            ProviderMatchingSettingsPage(userId: session.state.user?.id ?? ''),
            pageKey: ValueKey('matching-settings-${session.state.user?.id}'),
          ),
        ),
        GoRoute(
          path: AppRoutes.inspectionDispatch,
          name: AppRouteNames.inspectionDispatch,
          // Historical participants retain access after a profile-role change.
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            InspectionDispatchPage(
              userId: session.state.user?.id ?? '',
              initialApplianceId: state.uri.queryParameters['applianceId'],
              initialRequestId: state.uri.queryParameters['requestId'],
              startNew: state.uri.queryParameters['new'] == 'true',
            ),
            pageKey: ValueKey((
              'inspections',
              session.state.user?.id,
              session.state.user?.role,
              state.uri.queryParameters['applianceId'],
              state.uri.queryParameters['requestId'],
              state.uri.queryParameters['new'],
            )),
          ),
        ),
        GoRoute(
          path: AppRoutes.customerAppliances,
          name: AppRouteNames.customerAppliances,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            CustomerAppliancesPage(
              userId: session.state.user?.id ?? '',
              initialApplianceId: state.uri.queryParameters['applianceId'],
            ),
            pageKey: ValueKey((
              'appliances',
              session.state.user?.id,
              state.uri.queryParameters['applianceId'],
            )),
          ),
        ),
        GoRoute(
          path: AppRoutes.providerPricing,
          name: AppRouteNames.providerPricing,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            ProviderPricingPage(userId: session.state.user?.id ?? ''),
            pageKey: ValueKey('pricing-${session.state.user?.id}'),
          ),
        ),
        GoRoute(
          path: AppRoutes.serviceRequestDetail,
          name: AppRouteNames.serviceRequestDetail,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            ServiceRequestDetailPage(
              userId: session.state.user?.id ?? '',
              requestId: state.pathParameters['requestId']!,
            ),
            pageKey: ValueKey(
              'request-${session.state.user?.id}-${state.pathParameters['requestId']}',
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.providerRequestFeed,
          name: AppRouteNames.providerRequestFeed,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            ProviderBrowsePage(userId: session.state.user?.id ?? ''),
            pageKey: ValueKey('provider-feed-${session.state.user?.id}'),
          ),
        ),
        GoRoute(
          path: AppRoutes.providerQuote,
          name: AppRouteNames.providerQuote,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            ProviderQuotePage(
              userId: session.state.user?.id ?? '',
              requestId: state.pathParameters['requestId']!,
            ),
            pageKey: ValueKey(
              'provider-quote-${session.state.user?.id}-${state.pathParameters['requestId']}',
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.providerQuotes,
          name: AppRouteNames.providerQuotes,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            ProviderBrowsePage(
              userId: session.state.user?.id ?? '',
              myQuotes: true,
            ),
            pageKey: ValueKey('provider-quotes-${session.state.user?.id}'),
          ),
        ),
        GoRoute(
          path: AppRoutes.jobs,
          name: AppRouteNames.jobs,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            JobsPage(userId: session.state.user?.id ?? ''),
            pageKey: ValueKey('jobs-${session.state.user?.id}'),
          ),
        ),
        GoRoute(
          path: AppRoutes.jobDetail,
          name: AppRouteNames.jobDetail,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            JobDetailPage(
              userId: session.state.user?.id ?? '',
              jobId: state.pathParameters['jobId']!,
            ),
            pageKey: ValueKey(
              'job-${session.state.user?.id}-${state.pathParameters['jobId']}',
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.secureGuard,
          name: AppRouteNames.secureGuard,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            const SecurityGuardPage(),
            pageKey: ValueKey('secureguard-${session.state.user?.id}'),
          ),
        ),
        GoRoute(
          path: AppRoutes.securityAlertDetail,
          name: AppRouteNames.securityAlertDetail,
          pageBuilder: (context, state) => _motionPage(
            context,
            state,
            SecurityAlertDetailPage(alertId: state.pathParameters['alertId']!),
            pageKey: ValueKey(
              'secureguard-alert-${state.pathParameters['alertId']}',
            ),
          ),
        ),
        StatefulShellRoute(
          navigatorContainerBuilder: (_, navigationShell, children) =>
              AnimatedBranchContainer(
                currentIndex: navigationShell.currentIndex,
                children: children,
              ),
          pageBuilder: (_, _, navigationShell) => NoTransitionPage<void>(
            key: ValueKey('shell-${session.state.user?.id}'),
            child: AppShell(navigationShell: navigationShell),
          ),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: AppRoutes.home,
                  name: AppRouteNames.home,
                  builder: (_, _) => const HomePage(),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: AppRoutes.notifications,
                  name: AppRouteNames.notifications,
                  builder: (_, _) => const NotificationsPage(),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: AppRoutes.profile,
                  name: AppRouteNames.profile,
                  builder: (_, _) => const ProfilePage(),
                ),
              ],
            ),
          ],
        ),
      ],
      errorBuilder: (context, _) => Scaffold(
        body: AppEmptyState(
          title: 'common.not_found'.tr(),
          actionLabel: 'navigation.home'.tr(),
          onAction: () => context.goNamed(AppRouteNames.home),
        ),
      ),
    );
  }

  final _SessionRefresh _refresh;
  late final GoRouter router;

  Page<void> _authPage(
    BuildContext context,
    GoRouterState state,
    Widget child,
  ) => _motionPage(
    context,
    state,
    BlocProvider(
      create: (context) => AuthBloc(repository: context.read<AuthRepository>()),
      child: AuthTheme(child: child),
    ),
  );

  Page<void> _motionPage(
    BuildContext context,
    GoRouterState state,
    Widget child, {
    LocalKey? pageKey,
  }) => CustomTransitionPage<void>(
    // Preserve account isolation without reusing keys across repeated pushes.
    key: pageKey == null ? state.pageKey : ValueKey((state.pageKey, pageKey)),
    transitionDuration: AppMotion.durationOf(context, AppDurations.quick),
    reverseTransitionDuration: AppMotion.durationOf(context, AppDurations.fast),
    child: child,
    transitionsBuilder: (context, animation, _, child) {
      if (!AppMotion.isEnabled(context)) return child;
      final progress = animation.drive(CurveTween(curve: AppCurves.decelerate));
      return FadeTransition(
        opacity: progress,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.012),
            end: Offset.zero,
          ).animate(progress),
          child: child,
        ),
      );
    },
  );

  void dispose() {
    router.dispose();
    _refresh.dispose();
  }
}

class _SessionRefresh extends ChangeNotifier {
  _SessionRefresh(Stream<SessionState> stream) {
    // Profile edits/loading feedback do not change access or navigator identity.
    _subscription = stream
        .map((state) => (state.status, state.user?.id, state.user?.role))
        .distinct()
        .listen((_) => notifyListeners());
  }

  late final StreamSubscription<(SessionStatus, String?, UserRole?)>
  _subscription;

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}
