import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';

sealed class LoginState {
  const LoginState();
}

final class LoginStart extends LoginState {
  const LoginStart({this.error});
  final String? error;
}

final class LoginRequesting extends LoginState {
  const LoginRequesting();
}

/// Showing the one-time code while polling GitHub for approval.
final class LoginAwaitingApproval extends LoginState {
  const LoginAwaitingApproval(this.code);
  final DeviceCode code;
}

final class LoginWithToken extends LoginState {
  const LoginWithToken({this.busy = false, this.error});
  final bool busy;
  final String? error;
}

final class LoginDone extends LoginState {
  const LoginDone(this.account);
  final GitHubAccount account;
}

/// Drives the Sign in with GitHub screen (device flow, or a PAT fallback).
/// The router leaves `/login` as soon as the account stream emits.
class LoginController extends Notifier<LoginState> {
  int _attempt = 0;

  @override
  LoginState build() => const LoginStart();

  GitHubAuth get _auth => ref.read(githubAuthProvider);

  Future<void> startDeviceFlow() async {
    final attempt = ++_attempt;
    state = const LoginRequesting();
    final code = await _auth.startDeviceFlow();
    if (attempt != _attempt) return;
    switch (code) {
      case Err(:final error):
        state = LoginStart(error: error.message);
      case Ok(:final value):
        state = LoginAwaitingApproval(value);
        final result = await _auth.completeDeviceFlow(value);
        if (attempt != _attempt) return;
        state = switch (result) {
          Ok(:final value) => LoginDone(value),
          Err(:final error) => LoginStart(error: error.message),
        };
    }
  }

  void useToken() {
    _attempt++;
    state = const LoginWithToken();
  }

  Future<void> submitToken(String token) async {
    final attempt = ++_attempt;
    state = const LoginWithToken(busy: true);
    final result = await _auth.signInWithToken(token.trim());
    if (attempt != _attempt) return;
    state = switch (result) {
      Ok(:final value) => LoginDone(value),
      Err(:final error) => LoginWithToken(error: error.message),
    };
  }

  /// "Start over": stops polling for the pending code.
  void reset() {
    _attempt++;
    if (state case LoginAwaitingApproval(:final code)) _auth.cancelDeviceFlow(code);
    state = const LoginStart();
  }
}

final loginControllerProvider = NotifierProvider.autoDispose<LoginController, LoginState>(
  LoginController.new,
);
