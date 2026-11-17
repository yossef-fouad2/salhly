import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/marketplace.dart';
import '../../data/models/service_request.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../../data/repositories/service_request_repository.dart';
import '../../utils/failure.dart';

class ServiceRequestDetailState extends Equatable {
  const ServiceRequestDetailState({
    this.request,
    this.loading = false,
    this.cancelling = false,
    this.readingPhotoId,
    this.errorMessage,
    this.job,
    this.bookingLoading = false,
    this.bookingError,
  });
  final ServiceRequest? request;
  final bool loading;
  final bool cancelling;
  final String? readingPhotoId;
  final String? errorMessage;
  final ServiceJob? job;
  final bool bookingLoading;
  final String? bookingError;
  bool get busy => loading || cancelling || readingPhotoId != null;

  static const _unchanged = Object();
  ServiceRequestDetailState copyWith({
    ServiceRequest? request,
    bool? loading,
    bool? cancelling,
    String? readingPhotoId,
    String? errorMessage,
    Object? job = _unchanged,
    bool? bookingLoading,
    Object? bookingError = _unchanged,
  }) => ServiceRequestDetailState(
    request: request ?? this.request,
    loading: loading ?? this.loading,
    cancelling: cancelling ?? this.cancelling,
    readingPhotoId: readingPhotoId,
    errorMessage: errorMessage,
    job: identical(job, _unchanged) ? this.job : job as ServiceJob?,
    bookingLoading: bookingLoading ?? this.bookingLoading,
    bookingError: identical(bookingError, _unchanged)
        ? this.bookingError
        : bookingError as String?,
  );
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    request,
    loading,
    cancelling,
    readingPhotoId,
    errorMessage,
    job,
    bookingLoading,
    bookingError,
  ];
}

class ServiceRequestDetailCubit extends Cubit<ServiceRequestDetailState> {
  ServiceRequestDetailCubit({
    required this.userId,
    required this.requestId,
    required this._repository,
    MarketplaceRepository? marketplaceRepository,
  }) : _marketplace = marketplaceRepository,
       super(const ServiceRequestDetailState());
  final String userId;
  final String requestId;
  final ServiceRequestRepository _repository;
  final MarketplaceRepository? _marketplace;
  int _bookingGeneration = 0;

  Future<void> load() async {
    if (isClosed || state.busy) return;
    _bookingGeneration++;
    emit(ServiceRequestDetailState(request: state.request, loading: true));
    final result = await _repository.loadRequest(requestId, userId: userId);
    if (isClosed) return;
    result.fold(_fail, (request) {
      if (request.id != requestId || request.customerId != userId) {
        _fail(const ServerFailure('requests.errors.access'));
        return;
      }
      emit(ServiceRequestDetailState(request: request));
    });
    if (state.request != null && state.errorMessage == null) {
      await loadBooking();
    }
  }

  Future<void> loadBooking() async {
    final marketplace = _marketplace;
    if (isClosed ||
        marketplace == null ||
        state.request == null ||
        state.loading ||
        state.cancelling ||
        state.bookingLoading) {
      return;
    }
    final generation = ++_bookingGeneration;
    emit(
      state.copyWith(
        bookingLoading: true,
        job: null,
        bookingError: null,
        errorMessage: state.errorMessage,
      ),
    );
    final result = await marketplace.loadCustomerQuotes(
      requestId,
      userId: userId,
      limit: 1,
    );
    if (isClosed || generation != _bookingGeneration) return;
    result.fold(
      (failure) => emit(
        state.copyWith(
          bookingLoading: false,
          job: null,
          bookingError: failure.message,
          errorMessage: state.errorMessage,
        ),
      ),
      (book) {
        final job = book.job;
        if (book.customerId != userId ||
            book.requestId != requestId ||
            (job != null &&
                (job.customerId != userId ||
                    job.requestId != requestId ||
                    !ServiceRequestDraft.validId(job.id)))) {
          emit(
            state.copyWith(
              bookingLoading: false,
              job: null,
              bookingError: 'marketplace.errors.access',
              errorMessage: state.errorMessage,
            ),
          );
          return;
        }
        emit(
          state.copyWith(
            bookingLoading: false,
            job: job,
            bookingError: null,
            errorMessage: state.errorMessage,
          ),
        );
      },
    );
  }

  Future<void> cancel() async {
    if (isClosed ||
        state.busy ||
        state.request?.status != ServiceRequestStatus.open) {
      return;
    }
    emit(state.copyWith(cancelling: true));
    final result = await _repository.cancelRequest(requestId, userId: userId);
    if (isClosed) return;
    result.fold(
      _fail,
      (request) => emit(state.copyWith(request: request, cancelling: false)),
    );
  }

  Future<Uint8List?> readPhoto(String photoId) async {
    if (isClosed ||
        state.busy ||
        !(state.request?.photos.any((photo) => photo.id == photoId) ?? false)) {
      return null;
    }
    emit(state.copyWith(readingPhotoId: photoId));
    final result = await _repository.loadPhoto(
      userId: userId,
      requestId: requestId,
      photoId: photoId,
    );
    if (isClosed) return null;
    return result.fold(
      (failure) {
        _fail(failure);
        return null;
      },
      (bytes) {
        emit(state.copyWith());
        return bytes;
      },
    );
  }

  void _fail(Failure failure) {
    if (failure.message == 'requests.errors.access' ||
        failure.message == 'requests.errors.not_found') {
      _bookingGeneration++;
      emit(ServiceRequestDetailState(errorMessage: failure.message));
      return;
    }
    emit(
      state.copyWith(
        loading: false,
        cancelling: false,
        errorMessage: failure.message,
      ),
    );
  }
}
