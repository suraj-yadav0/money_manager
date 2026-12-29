import 'dart:ffi' show DynamicLibrary;
import 'package:drift/native.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/navigation/app_shell.dart';
import 'package:money_manager/core/providers/app_state_provider.dart';
import 'package:money_manager/core/providers/auth_providers.dart';
import 'package:money_manager/core/providers/update_providers.dart';
import 'package:money_manager/core/services/auth_service.dart';
import 'package:money_manager/core/services/notification_service.dart';
import 'package:money_manager/core/services/sync_service.dart';
import 'package:money_manager/core/services/update_service.dart';
import 'package:money_manager/features/auth/screens/auth_screen.dart';
import 'package:money_manager/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/open.dart';

class _FakeUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? email;
  _FakeUser({this.uid = 'user-123', this.email = 'user@example.com'});
}

class _FakeUserCredential extends Fake implements UserCredential {
  @override
  final User? user;
  _FakeUserCredential(this.user);
}

class _FakeFirebaseAuth extends Fake implements FirebaseAuth {
  User? _currentUser;
  int signInWithCredentialCalls = 0;
  int signOutCalls = 0;

  _FakeFirebaseAuth([this._currentUser]);

  @override
  User? get currentUser => _currentUser;

  @override
  Stream<User?> authStateChanges() => Stream.value(_currentUser);

  @override
  Future<UserCredential> signInWithCredential(AuthCredential credential) async {
    signInWithCredentialCalls++;
    _currentUser = _FakeUser();
    return _FakeUserCredential(_currentUser);
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    _currentUser = null;
  }
}

class _FakeGoogleAuth extends Fake implements GoogleSignInAuthentication {
  @override
  String? get accessToken => 'fake-access-token';

  @override
  String? get idToken => 'fake-id-token';
}

class _FakeGoogleAccount extends Fake implements GoogleSignInAccount {
  @override
  String get email => 'user@example.com';

  @override
  Future<GoogleSignInAuthentication> get authentication async => _FakeGoogleAuth();
}

class _FakeUpdateService extends Fake implements UpdateService {
  @override
  Future<AppUpdateInfo?> checkLatestRelease() async => null;
}

class _FakeNotificationService extends Fake implements NotificationService {
  @override
  Future<void> initialize() async {}

  @override
  Future<void> checkAndNotifyCards(List<BankAccount> accounts) async {}
}

class _FakeSyncNotifier extends StateNotifier<SyncStatusState> implements SyncNotifier {
  _FakeSyncNotifier() : super(SyncStatusState(status: SyncStatus.idle));

  @override
  Future<SyncResult> triggerSync() async => SyncResult(success: true, message: 'ok');
}

void main() {
  setUpAll(() {
    open.overrideFor(OperatingSystem.linux, () {
      try {
        return DynamicLibrary.open('/usr/lib/x86_64-linux-gnu/libsqlite3.so.0');
      } catch (_) {
        return DynamicLibrary.open('libsqlite3.so.0');
      }
    });
  });

  group('AuthService Password & Reset Tests', () {
    late AuthService authService;

    setUp(() {
      authService = AuthService(null);
    });

    test('isPasswordUser returns false when user is not logged in', () {
      expect(authService.isPasswordUser, isFalse);
    });

    test('changePassword throws exception when no user is authenticated', () async {
      expect(
        () async => await authService.changePassword(
          currentPassword: 'currentPassword123',
          newPassword: 'newPassword123',
        ),
        throwsA(isA<Exception>()),
      );
    });

    test('resetPassword throws exception when Firebase is not configured', () async {
      expect(
        () async => await authService.resetPassword('test@example.com'),
        throwsA(isA<Exception>()),
      );
    });

    test('verifyPasswordResetCode throws exception when Firebase is not configured', () async {
      expect(
        () async => await authService.verifyPasswordResetCode('sample-code-123'),
        throwsA(isA<Exception>()),
      );
    });

    test('confirmPasswordReset throws exception when Firebase is not configured', () async {
      expect(
        () async => await authService.confirmPasswordReset(
          code: 'sample-code-123',
          newPassword: 'newPassword123',
        ),
        throwsA(isA<Exception>()),
      );
    });
  });

  group('AuthService Session Persistence & Silent Google Restore Tests', () {
    test('restoreSession returns existing Firebase user without silent prompt', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakeAuth = _FakeFirebaseAuth(_FakeUser(uid: 'persisted-uid'));
      var silentCalls = 0;

      final authService = AuthService(
        prefs,
        authGetter: () => fakeAuth,
        silentGoogleSignIn: () async {
          silentCalls++;
          return _FakeGoogleAccount();
        },
      );

      final restored = await authService.restoreSession();
      expect(restored?.uid, 'persisted-uid');
      expect(silentCalls, 0);
    });

    test('restoreSession recovers Google session silently when Firebase currentUser is null', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakeAuth = _FakeFirebaseAuth(null);
      var silentCalls = 0;

      final authService = AuthService(
        prefs,
        authGetter: () => fakeAuth,
        silentGoogleSignIn: () async {
          silentCalls++;
          return _FakeGoogleAccount();
        },
      );

      final restored = await authService.restoreSession();
      expect(restored, isNotNull);
      expect(silentCalls, 1);
      expect(fakeAuth.signInWithCredentialCalls, 1);
      expect(authService.lastAuthProvider, 'google');
      expect(authService.hasExplicitlySignedOut, isFalse);
      expect(authService.isGuestMode, isFalse);
    });

    test('signOut blocks automatic silent re-login until user signs in again', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakeAuth = _FakeFirebaseAuth(_FakeUser());
      var silentCalls = 0;
      var googleSignOutCalls = 0;

      final authService = AuthService(
        prefs,
        authGetter: () => fakeAuth,
        silentGoogleSignIn: () async {
          silentCalls++;
          return _FakeGoogleAccount();
        },
        interactiveGoogleSignIn: () async => _FakeGoogleAccount(),
        googleSignOut: () async {
          googleSignOutCalls++;
        },
      );

      await authService.signOut();
      expect(fakeAuth.signOutCalls, 1);
      expect(googleSignOutCalls, 1);
      expect(authService.hasExplicitlySignedOut, isTrue);

      final restoredAfterSignOut = await authService.restoreSession();
      expect(restoredAfterSignOut, isNull);
      expect(silentCalls, 0);

      // Signing back in clears the explicit sign-out flag
      final signedIn = await authService.signInWithGoogle();
      expect(signedIn, isTrue);
      expect(authService.hasExplicitlySignedOut, isFalse);
      expect(authService.lastAuthProvider, 'google');
    });

    test('restoreSession skips silent Google sign-in in guest mode', () async {
      SharedPreferences.setMockInitialValues({'quantro_is_guest_mode': true});
      final prefs = await SharedPreferences.getInstance();
      final fakeAuth = _FakeFirebaseAuth(null);
      var silentCalls = 0;

      final authService = AuthService(
        prefs,
        authGetter: () => fakeAuth,
        silentGoogleSignIn: () async {
          silentCalls++;
          return _FakeGoogleAccount();
        },
      );

      final restored = await authService.restoreSession();
      expect(restored, isNull);
      expect(silentCalls, 0);
    });

    testWidgets('AuthWrapper navigates directly to AppShell when sessionRestoreProvider recovers Google user', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakeAuth = _FakeFirebaseAuth(null);
      final authService = AuthService(
        prefs,
        authGetter: () => fakeAuth,
        silentGoogleSignIn: () async => _FakeGoogleAccount(),
      );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.createMigrator().createAll();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWith((ref) => prefs),
            databaseProvider.overrideWithValue(db),
            authServiceProvider.overrideWithValue(authService),
            authStateStreamProvider.overrideWith((ref) => Stream.value(null)),
            isOnboardedProvider.overrideWith((ref) => Future.value(true)),
            updateServiceProvider.overrideWithValue(_FakeUpdateService()),
            notificationServiceProvider.overrideWithValue(_FakeNotificationService()),
            syncNotifierProvider.overrideWith((ref) => _FakeSyncNotifier()),
          ],
          child: const MoneyManagerApp(),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byType(AuthScreen), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
      await db.close();
    });

    testWidgets('AuthWrapper shows AuthScreen after explicit signOut', (tester) async {
      SharedPreferences.setMockInitialValues({'quantro_explicit_sign_out': true});
      final prefs = await SharedPreferences.getInstance();
      final fakeAuth = _FakeFirebaseAuth(null);
      final authService = AuthService(
        prefs,
        authGetter: () => fakeAuth,
        silentGoogleSignIn: () async => _FakeGoogleAccount(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWith((ref) => prefs),
            authServiceProvider.overrideWithValue(authService),
            authStateStreamProvider.overrideWith((ref) => Stream.value(null)),
            isOnboardedProvider.overrideWith((ref) => Future.value(true)),
          ],
          child: const MoneyManagerApp(),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byType(AuthScreen), findsOneWidget);
      expect(find.byType(AppShell), findsNothing);
    });
  });

  group('Password and Email Validation Logic', () {
    test('email validation identifies valid and invalid addresses', () {
      bool isValidEmail(String? val) {
        if (val == null || val.trim().isEmpty) return false;
        return val.contains('@') && val.contains('.');
      }

      expect(isValidEmail(''), isFalse);
      expect(isValidEmail('invalid-email'), isFalse);
      expect(isValidEmail('user@domain'), isFalse);
      expect(isValidEmail('user@domain.com'), isTrue);
      expect(isValidEmail('  test.user@company.co.in  '), isTrue);
    });

    test('password validation enforces minimum length of 6 characters', () {
      bool isValidPassword(String? val) {
        if (val == null || val.length < 6) return false;
        return true;
      }

      expect(isValidPassword(''), isFalse);
      expect(isValidPassword('12345'), isFalse);
      expect(isValidPassword('123456'), isTrue);
      expect(isValidPassword('securePassword!'), isTrue);
    });

    test('password match verification detects mismatches', () {
      bool doPasswordsMatch(String p1, String p2) {
        return p1.isNotEmpty && p1 == p2;
      }

      expect(doPasswordsMatch('secret1', 'secret2'), isFalse);
      expect(doPasswordsMatch('secret', 'secret'), isTrue);
      expect(doPasswordsMatch('', ''), isFalse);
    });
  });
}
