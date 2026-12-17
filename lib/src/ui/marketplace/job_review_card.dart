import '../../imports/imports.dart';
import 'job_detail_cubit.dart';
import 'marketplace_widgets.dart';

class JobReviewCard extends StatelessWidget {
  const JobReviewCard({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<JobDetailCubit, JobDetailState>(
        builder: (context, state) {
          final cubit = context.read<JobDetailCubit>();
          return AppCard(
            title:
                (state.rating == null
                        ? 'bookings.rate_technician'
                        : 'bookings.rating_saved')
                    .tr(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: AppSpacing.sm),
                if (state.reviewLoading)
                  LinearProgressIndicator(semanticsLabel: 'common.loading'.tr())
                else ...[
                  Wrap(
                    children: [
                      for (var stars = 1; stars <= 5; stars++)
                        IconButton(
                          key: ValueKey('job-review-rating-$stars'),
                          tooltip: 'bookings.rate_stars'.tr(
                            namedArgs: {
                              'stars': marketplaceNumber(context, stars),
                            },
                          ),
                          isSelected:
                              stars <= (state.rating ?? state.draftRating ?? 0),
                          icon: const Icon(Icons.star_outline_rounded),
                          selectedIcon: const Icon(Icons.star_rounded),
                          onPressed: state.canReview
                              ? () => cubit.selectRating(stars)
                              : null,
                        ),
                    ],
                  ),
                  if (state.rating == null) ...[
                    Text('bookings.rating_note'.tr()),
                    SizedBox(height: AppSpacing.md),
                    if (state.reviewError != null) ...[
                      Text(state.reviewError!.tr()),
                      SizedBox(height: AppSpacing.sm),
                    ],
                    if (state.uncertain)
                      AppButton(
                        key: const ValueKey('job-review-retry'),
                        label: 'common.retry'.tr(),
                        isLoading: state.transitioning,
                        onPressed: state.busy ? null : cubit.retryPending,
                      )
                    else if (!state.reviewLoaded)
                      TextButton(
                        onPressed: state.busy ? null : cubit.loadReview,
                        child: Text('common.retry'.tr()),
                      )
                    else
                      AppButton(
                        key: const ValueKey('job-review-submit'),
                        label: 'bookings.submit_rating'.tr(),
                        isLoading: state.transitioning,
                        onPressed: state.canReview && state.draftRating != null
                            ? cubit.submitReview
                            : null,
                      ),
                  ],
                ],
              ],
            ),
          );
        },
      );
}
