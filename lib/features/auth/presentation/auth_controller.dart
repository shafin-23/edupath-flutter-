import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_error.dart';
import '../../../core/providers.dart';
import '../data/auth_models.dart';
import '../data/auth_repository.dart';

enum AuthStatus { loading, authenticated, unauthenticated }

class AuthState {
  const AuthState({
    this.status = AuthStatus.loading,
    this.user,
    this.isSubmitting = false,
    this.errorMessage,
    this.fieldErrors = const {},
    this.sessionNotice,
  });

  final AuthStatus status;
  final UserProfile? user;
  final bool isSubmitting;
  final String? errorMessage;
  final Map<String, String> fieldErrors;
  final String? sessionNotice;

  bool get isAuthenticated =>
      status == AuthStatus.authenticated && user != null;

  AuthState copyWith({
    AuthStatus? status,
    UserProfile? user,
    bool clearUser = false,
    bool? isSubmitting,
    String? errorMessage,
    bool clearError = false,
    Map<String, String>? fieldErrors,
    String? sessionNotice,
    bool clearNotice = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      user: clearUser ? null : (user ?? this.user),
      isSubmitting: isSubmitting ?? this.isSubmitting,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      fieldErrors: fieldErrors ?? this.fieldErrors,
      sessionNotice: clearNotice ? null : (sessionNotice ?? this.sessionNotice),
    );
  }
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    api: ref.watch(apiClientProvider),
    tokenStorage: ref.watch(tokenStorageProvider),
    db: ref.watch(appDatabaseProvider),
    wsClient: ref.watch(wsClientProvider),
    downloadManager: ref.watch(downloadManagerProvider),
  );
});

class AuthController extends Notifier<AuthState> {
  StreamSubscription<void>? _sessionExpiredSub;

  @override
  AuthState build() {
    final expiredStream = ref.watch(sessionExpiredEventsProvider).stream;
    _sessionExpiredSub = expiredStream.listen((_) {
      _handleForcedExpiry();
    });

    ref.onDispose(() {
      _sessionExpiredSub?.cancel();
    });

    Future.microtask(_bootstrap);
    return const AuthState();
  }

  Future<void> _bootstrap() async {
    final repo = ref.read(authRepositoryProvider);
    final user = await repo.restoreCachedUser();

    if (user == null) {
      state = const AuthState(status: AuthStatus.unauthenticated);
      return;
    }

    state = AuthState(status: AuthStatus.authenticated, user: user);

    // Connect live updates and pull delta changes without blocking offline startup.
    _startRealtimeAndSync();
  }

  Future<bool> login({
    required String email,
    required String password,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearNotice: true,
      fieldErrors: const {},
    );

    try {
      final user = await ref
          .read(authRepositoryProvider)
          .login(email: email, password: password);
      state = AuthState(status: AuthStatus.authenticated, user: user);
      _startRealtimeAndSync();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: e.userMessage,
        fieldErrors: e.fieldErrors,
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Unable to sign in right now. Please try again.',
      );
      return false;
    }
  }

  Future<bool> register({
    required String name,
    required String email,
    required String password,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearNotice: true,
      fieldErrors: const {},
    );

    try {
      final user = await ref.read(authRepositoryProvider).register(
            name: name,
            email: email,
            password: password,
          );
      state = AuthState(status: AuthStatus.authenticated, user: user);
      _startRealtimeAndSync();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: e.userMessage,
        fieldErrors: e.fieldErrors,
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Unable to create your account right now.',
      );
      return false;
    }
  }

  Future<void> logout() async {
    await ref.read(authRepositoryProvider).logout();
    state = const AuthState(status: AuthStatus.unauthenticated);
  }

  void clearError() {
    state = state.copyWith(clearError: true, fieldErrors: const {});
  }

  Future<void> _handleForcedExpiry() async {
    if (state.status == AuthStatus.unauthenticated) return;
    await ref.read(authRepositoryProvider).logout(callServer: false);
    state = const AuthState(
      status: AuthStatus.unauthenticated,
      sessionNotice: 'Your session expired. Please sign in again to keep syncing.',
    );
  }

  void _startRealtimeAndSync() {
    ref.read(wsClientProvider).connect();
    ref.read(syncControllerProvider.notifier).syncNow();
  }
}

final authControllerProvider =
    NotifierProvider<AuthController, AuthState>(AuthController.new);
