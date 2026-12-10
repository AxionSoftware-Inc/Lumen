import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// Manages Google Sign-In state for Kanso (`com.kanso.app`).
class GoogleAuthService {
  GoogleAuthService._();

  static final GoogleAuthService instance = GoogleAuthService._();

  /// Web OAuth 2.0 Client ID used as `serverClientId` so Android returns
  /// verifiable ID tokens for backend authentication.
  static const String webServerClientId =
      '937679350559-32564hq1iu29uunu0ppopg9lojo4f3u3.apps.googleusercontent.com';

  /// Android OAuth 2.0 Client ID registered for `com.kanso.app`.
  static const String androidClientId =
      '937679350559-a9sc41lsbdpdgkjouhgbqos35hku4oob.apps.googleusercontent.com';

  /// Desktop OAuth 2.0 Client ID for Kanso Revit / Desktop connectors.
  static const String desktopClientId =
      '937679350559-uugq2i1jv5vuqafdfor4v4nsa7l0cuo7.apps.googleusercontent.com';

  final ValueNotifier<GoogleSignInAccount?> currentUser =
      ValueNotifier<GoogleSignInAccount?>(null);
  final ValueNotifier<bool> isBusy = ValueNotifier<bool>(false);
  final ValueNotifier<String?> lastError = ValueNotifier<String?>(null);

  Future<void>? _initFuture;
  StreamSubscription<GoogleSignInAuthenticationEvent>? _authSubscription;

  /// Initializes [GoogleSignIn] once and attempts silent/lightweight restore.
  Future<void> initialize() {
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    try {
      await GoogleSignIn.instance.initialize(
        serverClientId: webServerClientId,
      );
      _authSubscription ??= GoogleSignIn.instance.authenticationEvents.listen(
        (event) {
          switch (event) {
            case GoogleSignInAuthenticationEventSignIn(:final user):
              currentUser.value = user;
              lastError.value = null;
            case GoogleSignInAuthenticationEventSignOut():
              currentUser.value = null;
          }
        },
        onError: (Object error) {
          if (error is GoogleSignInException &&
              error.code == GoogleSignInExceptionCode.canceled) {
            return;
          }
          lastError.value = error.toString();
        },
      );

      // Do NOT call attemptLightweightAuthentication() automatically on cold
      // startup — on Android Credential Manager this triggers an annoying
      // "Signing back into your account..." prompt every time the app opens.
      // Interactive sign-in / Drive access runs only when the user taps Google.
    } catch (error) {
      debugPrint('GoogleAuthService initialize skipped: $error');
    }
  }

  /// Launches the interactive Google Sign-In flow.
  Future<GoogleSignInAccount?> signIn() async {
    if (isBusy.value) return currentUser.value;
    isBusy.value = true;
    lastError.value = null;
    try {
      await initialize();
      if (!GoogleSignIn.instance.supportsAuthenticate()) {
        lastError.value =
            'Google Sign-In interactive authentication is not supported on this platform.';
        return null;
      }
      final account = await GoogleSignIn.instance.authenticate();
      currentUser.value = account;
      return account;
    } on GoogleSignInException catch (e) {
      if (e.code != GoogleSignInExceptionCode.canceled) {
        lastError.value = e.description ?? 'Google Sign-In failed (${e.code.name}).';
      }
      return null;
    } catch (e) {
      lastError.value = 'Google Sign-In failed: $e';
      return null;
    } finally {
      isBusy.value = false;
    }
  }

  static const String driveFileScope =
      'https://www.googleapis.com/auth/drive.file';

  /// Returns a valid OAuth access token authorized for Google Drive (`drive.file`).
  Future<String?> authorizeDriveToken() async {
    try {
      await initialize();
      var user = currentUser.value ?? await signIn();
      if (user == null) return null;
      final authClient = user.authorizationClient;
      var auth = await authClient.authorizationForScopes(
        const <String>[driveFileScope],
      );
      auth ??= await authClient.authorizeScopes(
        const <String>[driveFileScope],
      );
      return auth.accessToken;
    } catch (e) {
      lastError.value = 'Google Drive ruxsatida xato: $e';
      return null;
    }
  }

  /// Signs out the current Google account.
  Future<void> signOut() async {
    if (isBusy.value) return;
    isBusy.value = true;
    lastError.value = null;
    try {
      await initialize();
      await GoogleSignIn.instance.signOut();
      currentUser.value = null;
    } catch (e) {
      lastError.value = 'Sign out failed: $e';
    } finally {
      isBusy.value = false;
    }
  }

  /// Returns 1-2 uppercase initials for [user], or `KA` when signed out.
  static String initialsFor(GoogleSignInAccount? user) {
    if (user == null) return 'KA';
    final raw = (user.displayName?.trim().isNotEmpty ?? false)
        ? user.displayName!.trim()
        : user.email.trim();
    if (raw.isEmpty) return 'KA';
    final parts = raw.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return raw.substring(0, raw.length >= 2 ? 2 : 1).toUpperCase();
  }
}
