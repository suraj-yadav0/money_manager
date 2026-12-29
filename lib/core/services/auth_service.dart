import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/firebase_config.dart';

/// Service managing user authentication with Firebase Auth and Guest Mode fallback
class AuthService {
  static const String _guestModeKey = 'quantro_is_guest_mode';
  static const String _explicitSignOutKey = 'quantro_explicit_sign_out';
  static const String _lastAuthProviderKey = 'quantro_last_auth_provider';

  final SharedPreferences? _prefs;
  final FirebaseAuth? Function()? _authGetter;
  final Future<GoogleSignInAccount?> Function()? _silentGoogleSignInFn;
  final Future<GoogleSignInAccount?> Function()? _interactiveGoogleSignInFn;
  final Future<void> Function()? _googleSignOutFn;
  Future<User?>? _restoreSessionFuture;

  AuthService(
    this._prefs, {
    FirebaseAuth? Function()? authGetter,
    Future<GoogleSignInAccount?> Function()? silentGoogleSignIn,
    Future<GoogleSignInAccount?> Function()? interactiveGoogleSignIn,
    Future<void> Function()? googleSignOut,
  })  : _authGetter = authGetter,
        _silentGoogleSignInFn = silentGoogleSignIn,
        _interactiveGoogleSignInFn = interactiveGoogleSignIn,
        _googleSignOutFn = googleSignOut;

  /// Get current authenticated Firebase user
  User? get currentUser => auth?.currentUser;

  /// Check if user is currently logged in via Firebase
  bool get isLoggedIn => currentUser != null;

  /// Check if user has selected Guest (Offline-Only) Mode
  bool get isGuestMode => _prefs?.getBool(_guestModeKey) ?? false;

  /// Whether the user explicitly signed out in this install
  bool get hasExplicitlySignedOut => _prefs?.getBool(_explicitSignOutKey) ?? false;

  /// Last interactive provider used ('google' or 'email')
  String? get lastAuthProvider => _prefs?.getString(_lastAuthProviderKey);

  /// Auth state change stream
  Stream<User?>? get authStateStream => auth?.authStateChanges();

  /// Sign up with Email and Password
  Future<UserCredential> signUpWithEmail({
    required String email,
    required String password,
  }) async {
    final firebaseAuth = _requireFirebase();
    final credential = await firebaseAuth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    await _prefs?.setBool(_explicitSignOutKey, false);
    await _prefs?.setString(_lastAuthProviderKey, 'email');
    await setGuestMode(false);
    return credential;
  }

  /// Sign in with Email and Password
  Future<UserCredential> signInWithEmail({
    required String email,
    required String password,
  }) async {
    final firebaseAuth = _requireFirebase();
    final credential = await firebaseAuth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    await _prefs?.setBool(_explicitSignOutKey, false);
    await _prefs?.setString(_lastAuthProviderKey, 'email');
    await setGuestMode(false);
    return credential;
  }

  static final GoogleSignIn _googleSignIn = GoogleSignIn(
    clientId: kIsWeb ? '277150463102-2nve9qflhf00urksfbe290rpkm5gsv4f.apps.googleusercontent.com' : null,
    serverClientId: '277150463102-2nve9qflhf00urksfbe290rpkm5gsv4f.apps.googleusercontent.com',
  );

  /// Sign in with Google OAuth
  Future<bool> signInWithGoogle() async {
    final firebaseAuth = _requireFirebase();
    try {
      if (kIsWeb) {
        final googleProvider = GoogleAuthProvider();
        googleProvider.setCustomParameters({'prompt': 'select_account'});
        try {
          final userCredential = await firebaseAuth.signInWithPopup(googleProvider);
          if (userCredential.user == null) return false;
          await _prefs?.setBool(_explicitSignOutKey, false);
          await _prefs?.setString(_lastAuthProviderKey, 'google');
          await setGuestMode(false);
          return true;
        } on FirebaseAuthException catch (e) {
          if (e.code == 'popup-closed-by-user' || e.code == 'cancelled-popup-request') {
            return false;
          }
          if (e.code == 'popup-blocked') {
            await firebaseAuth.signInWithRedirect(googleProvider);
            return true;
          }
          if (e.code == 'unauthorized-domain') {
            throw Exception(
              'Domain not authorized in Firebase Console. Add this domain under Authentication > Settings > Authorized domains.',
            );
          }
          rethrow;
        }
      }

      final googleUser = await (_interactiveGoogleSignInFn != null
          ? _interactiveGoogleSignInFn()
          : _googleSignIn.signIn());
      if (googleUser == null) return false;

      final googleAuth = await googleUser.authentication;
      if (googleAuth.accessToken == null && googleAuth.idToken == null) {
        throw Exception('Google authentication did not return valid tokens. Please try again.');
      }
      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      await firebaseAuth.signInWithCredential(credential);
      await _prefs?.setBool(_explicitSignOutKey, false);
      await _prefs?.setString(_lastAuthProviderKey, 'google');
      await setGuestMode(false);
      return true;
    } catch (e) {
      debugPrint('Google sign in error: $e');
      final errorStr = e.toString();
      if (errorStr.contains(': 10') || errorStr.contains('ApiException: 10')) {
        throw Exception(
          'Google Sign-In configuration error (Code 10). The APK SHA-1 fingerprint (1F:58:6E:C3:EF:28:D6:3D:4D:BD:3B:C8:9F:D6:0F:F8:63:CB:5D:F2) must be registered in Firebase Console under Android Project Settings.',
        );
      }
      rethrow;
    }
  }

  /// Attempt to silently restore a persisted Firebase / Google session on launch.
  /// Returns null when the user has not logged in, is in guest mode, or explicitly signed out.
  Future<User?> restoreSession() {
    if (_restoreSessionFuture != null) {
      return _restoreSessionFuture!;
    }
    final future = _performRestoreSession();
    _restoreSessionFuture = future;
    return future.whenComplete(() {
      if (identical(_restoreSessionFuture, future)) {
        _restoreSessionFuture = null;
      }
    });
  }

  Future<User?> _performRestoreSession() async {
    if (isGuestMode || hasExplicitlySignedOut) {
      return null;
    }

    final firebaseAuth = auth;
    if (firebaseAuth == null) {
      return null;
    }

    final existingUser = firebaseAuth.currentUser;
    if (existingUser != null) {
      return existingUser;
    }

    if (kIsWeb) {
      return null;
    }

    try {
      final silentSignIn = _silentGoogleSignInFn ?? () => _googleSignIn.signInSilently();
      final googleUser = await silentSignIn().timeout(const Duration(seconds: 4));
      if (googleUser == null) {
        return null;
      }

      final googleAuth = await googleUser.authentication.timeout(const Duration(seconds: 4));
      if (googleAuth.accessToken == null && googleAuth.idToken == null) {
        return null;
      }

      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      final userCredential =
          await firebaseAuth.signInWithCredential(credential).timeout(const Duration(seconds: 6));

      await _prefs?.setBool(_explicitSignOutKey, false);
      await _prefs?.setString(_lastAuthProviderKey, 'google');
      await setGuestMode(false);
      return userCredential.user ?? firebaseAuth.currentUser;
    } catch (e) {
      debugPrint('Silent Google session restore skipped: $e');
      return firebaseAuth.currentUser;
    }
  }

  /// Check if user has password authentication provider
  bool get isPasswordUser {
    final user = currentUser;
    if (user == null) return false;
    return user.providerData.any((p) => p.providerId == 'password');
  }

  /// Send password reset email
  Future<void> resetPassword(String email) async {
    final firebaseAuth = _requireFirebase();
    await firebaseAuth.sendPasswordResetEmail(email: email.trim());
  }

  /// Verify password reset code received from email link
  Future<String> verifyPasswordResetCode(String code) async {
    final firebaseAuth = _requireFirebase();
    return await firebaseAuth.verifyPasswordResetCode(code);
  }

  /// Confirm password reset with new password using code from email
  Future<void> confirmPasswordReset({
    required String code,
    required String newPassword,
  }) async {
    final firebaseAuth = _requireFirebase();
    await firebaseAuth.confirmPasswordReset(
      code: code,
      newPassword: newPassword,
    );
  }

  /// Change password for currently logged-in user
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final user = currentUser;
    if (user == null || user.email == null) {
      throw Exception('No authenticated user found.');
    }
    final credential = EmailAuthProvider.credential(
      email: user.email!,
      password: currentPassword,
    );
    await user.reauthenticateWithCredential(credential);
    await user.updatePassword(newPassword);
  }

  /// Enable or disable Guest Mode
  Future<void> setGuestMode(bool value) async {
    await _prefs?.setBool(_guestModeKey, value);
    if (value) {
      await _prefs?.setBool(_explicitSignOutKey, false);
    }
  }

  /// Sign out from Firebase account
  Future<void> signOut() async {
    await _prefs?.setBool(_explicitSignOutKey, true);
    await _prefs?.remove(_lastAuthProviderKey);
    if (auth != null) {
      await auth!.signOut();
    }
    if (!kIsWeb) {
      try {
        await (_googleSignOutFn != null ? _googleSignOutFn() : _googleSignIn.signOut());
      } catch (e) {
        debugPrint('Google sign out error: $e');
      }
    }
    // Note: signing out does not force guest mode automatically; user goes to AuthScreen
    await setGuestMode(false);
  }

  FirebaseAuth _requireFirebase() {
    final instance = auth;
    if (instance == null) {
      throw Exception(
        'Firebase is not configured yet. Please configure credentials in Settings or continue in Offline Guest Mode.',
      );
    }
    return instance;
  }

  FirebaseAuth? get auth => _authGetter != null ? _authGetter() : FirebaseConfig.auth;
}
