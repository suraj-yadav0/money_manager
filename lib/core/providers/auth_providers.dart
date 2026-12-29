import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/auth_service.dart';
import '../services/sync_service.dart';
import 'app_state_provider.dart';

/// AuthService Provider
final authServiceProvider = Provider<AuthService>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider).valueOrNull;
  return AuthService(prefs);
});

/// SyncService Provider
final syncServiceProvider = Provider<SyncService>((ref) {
  final db = ref.watch(databaseProvider);
  return SyncService(db);
});

/// Stream of Firebase Auth state changes
final authStateStreamProvider = StreamProvider<User?>((ref) {
  final authService = ref.watch(authServiceProvider);
  return authService.authStateStream ?? Stream.value(null);
});

/// Attempts a silent Google/Firebase session restore on launch when not signed out
final sessionRestoreProvider = FutureProvider<User?>((ref) async {
  final authService = ref.watch(authServiceProvider);
  return await authService.restoreSession();
});

/// Current Logged-in Firebase User
final currentUserProvider = Provider<User?>((ref) {
  final streamUser = ref.watch(authStateStreamProvider).valueOrNull;
  if (streamUser != null) return streamUser;
  final restoredUser = ref.watch(sessionRestoreProvider).valueOrNull;
  if (restoredUser != null) return restoredUser;
  final authService = ref.watch(authServiceProvider);
  return authService.currentUser;
});

/// StateNotifier for Guest (Offline-Only) Mode
class GuestModeNotifier extends StateNotifier<bool> {
  final AuthService _authService;

  GuestModeNotifier(this._authService) : super(_authService.isGuestMode);

  Future<void> enableGuestMode() async {
    await _authService.setGuestMode(true);
    state = true;
  }

  Future<void> disableGuestMode() async {
    await _authService.setGuestMode(false);
    state = false;
  }
}

final guestModeProvider =
    StateNotifierProvider<GuestModeNotifier, bool>((ref) {
  final authService = ref.watch(authServiceProvider);
  return GuestModeNotifier(authService);
});

/// StateNotifier tracking Cloud Sync Status
class SyncStatusState {
  final SyncStatus status;
  final String? message;
  final DateTime? lastSyncTime;

  SyncStatusState({
    required this.status,
    this.message,
    this.lastSyncTime,
  });

  SyncStatusState copyWith({
    SyncStatus? status,
    String? message,
    DateTime? lastSyncTime,
  }) {
    return SyncStatusState(
      status: status ?? this.status,
      message: message ?? this.message,
      lastSyncTime: lastSyncTime ?? this.lastSyncTime,
    );
  }
}

class SyncNotifier extends StateNotifier<SyncStatusState> {
  final SyncService _syncService;

  SyncNotifier(this._syncService)
      : super(SyncStatusState(status: SyncStatus.idle));

  Future<SyncResult> triggerSync() async {
    if (state.status == SyncStatus.syncing) {
      return await _syncService.syncAll();
    }
    state = state.copyWith(status: SyncStatus.syncing, message: 'Syncing with cloud...');
    try {
      final result = await _syncService.syncAll();

      if (result.success) {
        state = state.copyWith(
          status: SyncStatus.success,
          message: result.message,
          lastSyncTime: DateTime.now(),
        );
      } else {
        state = state.copyWith(
          status: SyncStatus.error,
          message: result.message,
        );
      }
      return result;
    } catch (e) {
      final res = SyncResult(success: false, message: 'Sync failed: $e');
      state = state.copyWith(
        status: SyncStatus.error,
        message: res.message,
      );
      return res;
    }
  }
}

final syncNotifierProvider =
    StateNotifierProvider<SyncNotifier, SyncStatusState>((ref) {
  final syncService = ref.watch(syncServiceProvider);
  return SyncNotifier(syncService);
});
