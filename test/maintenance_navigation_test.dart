import 'package:flutter_test/flutter_test.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/routing/app_router.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/ui/auth/bloc/session_bloc.dart';

void main() {
  const customer = AppUser(
    id: 'customer',
    email: 'customer@example.test',
    name: 'Customer',
    role: UserRole.customer,
  );
  const provider = AppUser(
    id: 'provider',
    email: 'provider@example.test',
    name: 'Provider',
    role: UserRole.provider,
  );

  test(
    'maintenance paths are centrally named and isolated by application role',
    () {
      const customerSession = SessionState(
        status: SessionStatus.authenticated,
        user: customer,
      );
      const providerSession = SessionState(
        status: SessionStatus.authenticated,
        user: provider,
      );
      expect(AppRouteNames.customerAppliances, 'customerAppliances');
      expect(AppRouteNames.providerPricing, 'providerPricing');
      expect(
        redirectForSession(customerSession, AppRoutes.customerAppliances),
        isNull,
      );
      expect(
        redirectForSession(providerSession, AppRoutes.providerPricing),
        isNull,
      );
      expect(
        redirectForSession(customerSession, AppRoutes.providerPricing),
        AppRoutes.home,
      );
      expect(
        redirectForSession(providerSession, AppRoutes.customerAppliances),
        AppRoutes.home,
      );
      expect(
        redirectForSession(
          providerSession,
          '${AppRoutes.customerAppliances}/private',
        ),
        AppRoutes.home,
      );
    },
  );

  for (final path in [
    AppRoutes.customerAppliances,
    AppRoutes.providerPricing,
  ]) {
    test(
      '$path rejects anonymous, unresolved, failed and recovering sessions',
      () {
        expect(
          redirectForSession(
            const SessionState(status: SessionStatus.unauthenticated),
            path,
          ),
          AppRoutes.login,
        );
        expect(
          redirectForSession(const SessionState(), path),
          AppRoutes.splash,
        );
        expect(
          redirectForSession(
            const SessionState(status: SessionStatus.failure),
            path,
          ),
          AppRoutes.splash,
        );
        expect(
          redirectForSession(
            const SessionState(
              status: SessionStatus.passwordRecovery,
              user: customer,
            ),
            path,
          ),
          AppRoutes.resetPassword,
        );
      },
    );
  }
}
