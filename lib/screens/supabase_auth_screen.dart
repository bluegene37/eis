// Gene - Nov, 24, 2026: Soft UI 2.0 Supabase Auth & Workspace Bootstrap screen
// shown in Supabase mode when unauthenticated or when creating the first workspace.
// Gene - Dec, 5, 2026: add TOTP 2FA verification, password reset flow, signup confirmation, strength hints, and failed-login cooldown

import 'dart:async' show Timer;
// Gene - Dec, 25, 2026: import kIsWeb so password reset passes current browser origin as redirectTo
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
import '../widgets/neumorphic_widgets.dart';

class SupabaseAuthScreen extends StatefulWidget {
  final IesApiClient api;
  final VoidCallback onAuthenticated;
  final VoidCallback onOpenBackendDialog;
  final VoidCallback onSwitchToLocalEngine;
  // Gene - Dec, 4, 2026: hide local/backend switcher buttons in locked cloud builds
  final bool cloudOnly;

  const SupabaseAuthScreen({
    super.key,
    required this.api,
    required this.onAuthenticated,
    required this.onOpenBackendDialog,
    required this.onSwitchToLocalEngine,
    this.cloudOnly = false,
  });

  @override
  State<SupabaseAuthScreen> createState() => _SupabaseAuthScreenState();
}

class _SupabaseAuthScreenState extends State<SupabaseAuthScreen> {
  static final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  bool _isSignUp = false;
  bool _isResetMode = false;
  bool _obscurePassword = true;
  bool _seedDemo = true;
  bool _busy = false;
  String? _error;
  String? _infoMessage;

  int _failedAttempts = 0;
  int _lockoutSecondsRemaining = 0;
  Timer? _lockoutTimer;

  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();
  final _mfaCodeCtrl = TextEditingController();
  // Gene - Dec, 25, 2026: support accepting workspace invite token during onboarding
  final _inviteTokenCtrl = TextEditingController();
  final _workspaceCtrl = TextEditingController(
    text: 'Philippine Enterprise Compliance Hub',
  );

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    _mfaCodeCtrl.dispose();
    _inviteTokenCtrl.dispose();
    _workspaceCtrl.dispose();
    super.dispose();
  }

  void _startLockoutCooldown(int seconds) {
    _lockoutTimer?.cancel();
    setState(() => _lockoutSecondsRemaining = seconds);
    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_lockoutSecondsRemaining <= 1) {
        timer.cancel();
        setState(() => _lockoutSecondsRemaining = 0);
      } else {
        setState(() => _lockoutSecondsRemaining -= 1);
      }
    });
  }

  Future<void> _submitAuth() async {
    if (_lockoutSecondsRemaining > 0) return;

    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    // if (email.isEmpty) { ... }
    // Gene - Dec, 5, 2026: validate email syntax, confirm password match, and track failed sign-in backoff
    if (!_emailPattern.hasMatch(email)) {
      setState(() {
        _error = 'Enter a valid work email address.';
        _infoMessage = null;
      });
      return;
    }
    if (_isSignUp) {
      final hasUpper = RegExp(r'[A-Z]').hasMatch(password);
      final hasLower = RegExp(r'[a-z]').hasMatch(password);
      final hasDigit = RegExp(r'[0-9]').hasMatch(password);
      if (password.length < 10 || !hasUpper || !hasLower || !hasDigit) {
        setState(() {
          _error =
              'Password must be at least 10 characters with uppercase, lowercase, and a digit.';
          _infoMessage = null;
        });
        return;
      }
      if (password != _confirmPasswordCtrl.text) {
        setState(() {
          _error = 'Passwords do not match.';
          _infoMessage = null;
        });
        return;
      }
    } else if (password.length < 6) {
      setState(() {
        _error = 'Enter your password (at least 6 characters).';
        _infoMessage = null;
      });
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _infoMessage = null;
    });

    try {
      final session = _isSignUp
          ? await widget.api.signUpWithSupabase(
              email: email,
              password: password,
            )
          : await widget.api.signInWithSupabase(
              email: email,
              password: password,
            );

      _failedAttempts = 0;
      _lockoutTimer?.cancel();
      _lockoutSecondsRemaining = 0;

      if (session.mfaRequired) {
        if (mounted) {
          setState(() {
            _mfaCodeCtrl.clear();
          });
        }
        return;
      }

      if (session.workspaces.isEmpty && _workspaceCtrl.text.trim().isNotEmpty) {
        await widget.api.bootstrapSupabaseWorkspace(
          workspaceName: _workspaceCtrl.text.trim(),
          seedDemo: _seedDemo,
        );
      }

      if (mounted) {
        widget.onAuthenticated();
      }
    } catch (e) {
      if (mounted) {
        final message = e.toString().replaceFirst('Exception: ', '');
        if (!_isSignUp) {
          _failedAttempts += 1;
          if (_failedAttempts >= 5) {
            final cooldown =
                _failedAttempts == 5 ? 15 : (_failedAttempts == 6 ? 30 : 60);
            _startLockoutCooldown(cooldown);
          }
        }
        setState(() => _error = message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitPasswordReset() async {
    final email = _emailCtrl.text.trim();
    if (!_emailPattern.hasMatch(email)) {
      setState(() {
        _error = 'Enter a valid work email address.';
        _infoMessage = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _infoMessage = null;
    });
    try {
      // await widget.api.sendPasswordResetEmail(email: email);
      // Gene - Dec, 25, 2026: pass browser origin on web so Supabase redirects back to this app for password recovery
      await widget.api.sendPasswordResetEmail(
        email: email,
        redirectTo: kIsWeb ? Uri.base.origin : null,
      );
    } catch (_) {
      // Avoid enumerating whether an email exists.
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _infoMessage =
              'If an account exists for $email, a password reset link has been sent.';
        });
      }
    }
  }

  // Gene - Dec, 25, 2026: finish password recovery flow when user returns from email reset link
  Future<void> _submitRecoveryNewPassword() async {
    final next = _passwordCtrl.text;
    final hasUpper = RegExp(r'[A-Z]').hasMatch(next);
    final hasLower = RegExp(r'[a-z]').hasMatch(next);
    final hasDigit = RegExp(r'[0-9]').hasMatch(next);
    if (next.length < 10 || !hasUpper || !hasLower || !hasDigit) {
      setState(() {
        _error =
            'New password must be at least 10 characters with uppercase, lowercase, and a digit.';
        _infoMessage = null;
      });
      return;
    }
    if (next != _confirmPasswordCtrl.text) {
      setState(() {
        _error = 'Passwords do not match.';
        _infoMessage = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _infoMessage = null;
    });
    try {
      await widget.api.updatePassword(newPassword: next);
      _passwordCtrl.clear();
      _confirmPasswordCtrl.clear();
      if (mounted) {
        widget.onAuthenticated();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _acceptInviteToken() async {
    final token = _inviteTokenCtrl.text.trim();
    if (token.isEmpty) {
      setState(() => _error = 'Enter your workspace invite token.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _infoMessage = null;
    });
    try {
      await widget.api.acceptSupabaseWorkspaceInvite(inviteToken: token);
      _inviteTokenCtrl.clear();
      if (mounted) widget.onAuthenticated();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitMfaCode() async {
    final code = _mfaCodeCtrl.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() {
        _error = 'Enter the 6-digit code from your authenticator app.';
      });
      return;
    }
    final factor = widget.api.sessionState.primaryTotpFactor;
    if (factor == null) {
      setState(() {
        _error = 'No verified TOTP authenticator factor found for this account.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _infoMessage = null;
    });
    try {
      final session = await widget.api.verifyTotpMfa(
        factorId: factor.id,
        code: code,
      );
      if (session.workspaces.isEmpty && _workspaceCtrl.text.trim().isNotEmpty) {
        await widget.api.bootstrapSupabaseWorkspace(
          workspaceName: _workspaceCtrl.text.trim(),
          seedDemo: _seedDemo,
        );
      }
      if (mounted) {
        widget.onAuthenticated();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createWorkspaceOnly() async {
    final name = _workspaceCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a workspace / company name.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.bootstrapSupabaseWorkspace(
        workspaceName: name,
        seedDemo: _seedDemo,
      );
      if (mounted) widget.onAuthenticated();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /*
  @override
  Widget build(BuildContext context) {
    final tokens = EisNeumorphicTokens.of(context);
    final isAuthenticated = widget.api.sessionState.isAuthenticated;
    final userEmail = widget.api.sessionState.email ?? '';
    ...
  */
  // Gene - Dec, 5, 2026: render MFA 2FA challenge, password reset, strength hints, and lockout banner in auth card
  Widget _strengthRule(
    EisNeumorphicTokens tokens,
    String label,
    bool passed,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          passed ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
          size: 14,
          color: passed ? tokens.success : tokens.textSecondary,
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: passed ? tokens.success : tokens.textSecondary,
            fontWeight: passed ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = EisNeumorphicTokens.of(context);
    final session = widget.api.sessionState;
    final mfaRequired = session.mfaRequired;
    // Gene - Dec, 25, 2026: show dedicated Set New Password card when returning from recovery email
    final recoveryPending = session.passwordRecoveryPending;
    final isAuthenticated =
        session.isAuthenticated && !mfaRequired && !recoveryPending;
    final userEmail = session.email ?? '';
    final pwd = _passwordCtrl.text;

    final String heading = recoveryPending
        ? 'Set New Account Password'
        : mfaRequired
            ? 'Two-Factor Authentication'
            : isAuthenticated
                ? 'Create Compliance Workspace'
                : _isResetMode
                    ? 'Reset Account Password'
                    : 'Supabase Auth • BIR EIS & CAS';

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: NeumorphicSurface(
            depth: NeumorphicDepth.raised,
            borderRadius: 24,
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const EisBrandLogo(size: 46),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              heading,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: tokens.textPrimary,
                                  ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            (isAuthenticated || mfaRequired || recoveryPending)
                                ? 'Signed in as $userEmail'
                                : 'Connected to ${widget.api.connectionLabel}',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (recoveryPending) ...[
                  NeumorphicWell(
                    borderRadius: 12,
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Choose a new password to finish recovering your account.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _passwordCtrl,
                    obscureText: _obscurePassword,
                    enabled: !_busy,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.newPassword],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'New Password',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: _obscurePassword
                            ? 'Show password'
                            : 'Hide password',
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _confirmPasswordCtrl,
                    obscureText: _obscurePassword,
                    enabled: !_busy,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.newPassword],
                    onSubmitted: (_) =>
                        _busy ? null : _submitRecoveryNewPassword(),
                    decoration: const InputDecoration(
                      labelText: 'Confirm New Password',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      _strengthRule(tokens, '10+ chars', pwd.length >= 10),
                      _strengthRule(
                        tokens,
                        'Upper & lower',
                        RegExp(r'[A-Z]').hasMatch(pwd) &&
                            RegExp(r'[a-z]').hasMatch(pwd),
                      ),
                      _strengthRule(
                        tokens,
                        'Digit',
                        RegExp(r'[0-9]').hasMatch(pwd),
                      ),
                    ],
                  ),
                ] else if (mfaRequired) ...[
                  NeumorphicWell(
                    borderRadius: 12,
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Enter the 6-digit verification code from your TOTP authenticator app (${session.primaryTotpFactor?.friendlyName ?? 'Authenticator'}) to unlock your workspace.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _mfaCodeCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    enabled: !_busy,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    onSubmitted: (_) => _busy ? null : _submitMfaCode(),
                    decoration: const InputDecoration(
                      labelText: '6-Digit Authenticator Code',
                      hintText: '123456',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ] else if (!isAuthenticated && _isResetMode) ...[
                  TextField(
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    enabled: !_busy,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(
                      labelText: 'Work Email',
                      hintText: 'accountant@company.ph',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _isResetMode = false;
                                _error = null;
                                _infoMessage = null;
                              }),
                      child: const Text('Back to Sign In'),
                    ),
                  ),
                ] else if (!isAuthenticated) ...[
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        label: Text('Sign In'),
                        icon: Icon(Icons.login_rounded),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text('Create Account'),
                        icon: Icon(Icons.person_add_alt_1_rounded),
                      ),
                    ],
                    selected: {_isSignUp},
                    onSelectionChanged: _busy
                        ? null
                        : (sel) => setState(() {
                              _isSignUp = sel.first;
                              _error = null;
                              _infoMessage = null;
                            }),
                  ),
                  const SizedBox(height: 16),
                  AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          enabled: !_busy,
                          autofillHints: const [AutofillHints.username],
                          decoration: const InputDecoration(
                            labelText: 'Work Email',
                            hintText: 'accountant@company.ph',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passwordCtrl,
                          obscureText: _obscurePassword,
                          textInputAction: _isSignUp
                              ? TextInputAction.next
                              : TextInputAction.done,
                          onSubmitted: _isSignUp
                              ? null
                              : (_) => (_busy || _lockoutSecondsRemaining > 0)
                                  ? null
                                  : _submitAuth(),
                          enabled: !_busy,
                          autofillHints: _isSignUp
                              ? const [AutofillHints.newPassword]
                              : const [AutofillHints.password],
                          onChanged: _isSignUp ? (_) => setState(() {}) : null,
                          decoration: InputDecoration(
                            labelText: 'Password',
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              tooltip: _obscurePassword
                                  ? 'Show password'
                                  : 'Hide password',
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                        ),
                        if (_isSignUp) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: _confirmPasswordCtrl,
                            obscureText: _obscurePassword,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _busy ? null : _submitAuth(),
                            enabled: !_busy,
                            autofillHints: const [AutofillHints.newPassword],
                            decoration: const InputDecoration(
                              labelText: 'Confirm Password',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              _strengthRule(tokens, '10+ chars', pwd.length >= 10),
                              _strengthRule(
                                tokens,
                                'Upper & lower',
                                RegExp(r'[A-Z]').hasMatch(pwd) &&
                                    RegExp(r'[a-z]').hasMatch(pwd),
                              ),
                              _strengthRule(
                                tokens,
                                'Digit',
                                RegExp(r'[0-9]').hasMatch(pwd),
                              ),
                            ],
                          ),
                        ] else ...[
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => setState(() {
                                        _isResetMode = true;
                                        _error = null;
                                        _infoMessage = null;
                                      }),
                              child: const Text('Forgot password?'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (!mfaRequired && !recoveryPending && (_isSignUp || isAuthenticated)) ...[
                  TextField(
                    controller: _workspaceCtrl,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Company / Workspace Name',
                      hintText: 'e.g. Mabuhay Tech PH',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _seedDemo,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _seedDemo = v ?? true),
                    title: const Text(
                      'Seed sample PH taxpayer & demo EIS invoices',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                  if (isAuthenticated) ...[
                    const Divider(height: 20),
                    Text(
                      'Or join an existing workspace with an invite token:',
                      style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _inviteTokenCtrl,
                            enabled: !_busy,
                            decoration: const InputDecoration(
                              labelText: 'Workspace Invite Token',
                              hintText: 'eis_inv_...',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _busy ? null : _acceptInviteToken,
                          child: const Text('Join'),
                        ),
                      ],
                    ),
                  ],
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Semantics(
                    container: true,
                    liveRegion: true,
                    child: NeumorphicWell(
                      borderRadius: 12,
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: tokens.danger,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ],
                if (_infoMessage != null) ...[
                  const SizedBox(height: 10),
                  Semantics(
                    container: true,
                    liveRegion: true,
                    child: NeumorphicWell(
                      borderRadius: 12,
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _infoMessage!,
                        style: TextStyle(
                          color: tokens.success,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _busy ||
                          (!mfaRequired &&
                              !recoveryPending &&
                              _lockoutSecondsRemaining > 0)
                      ? null
                      : recoveryPending
                          ? _submitRecoveryNewPassword
                          : mfaRequired
                              ? _submitMfaCode
                              : isAuthenticated
                                  ? _createWorkspaceOnly
                                  : _isResetMode
                                      ? _submitPasswordReset
                                      : _submitAuth,
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            semanticsLabel: 'Submitting authentication request',
                          ),
                        )
                      : Icon(
                          recoveryPending
                              ? Icons.password_rounded
                              : mfaRequired
                                  ? Icons.verified_user_rounded
                                  : isAuthenticated
                                      ? Icons.apartment_rounded
                                      : _isResetMode
                                          ? Icons.mark_email_read_outlined
                                          : (_isSignUp
                                              ? Icons.rocket_launch_rounded
                                              : Icons.lock_open_rounded),
                        ),
                  label: Text(
                    recoveryPending
                        ? 'Update Password & Continue'
                        : mfaRequired
                            ? 'Verify & Continue'
                            : isAuthenticated
                                ? 'Create Workspace & Continue'
                                : _isResetMode
                                    ? 'Send Reset Link'
                                    : (_lockoutSecondsRemaining > 0
                                        ? 'Locked (${_lockoutSecondsRemaining}s)'
                                        : (_isSignUp
                                            ? 'Sign Up & Initialize Workspace'
                                            : 'Sign In to Workspace')),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    if (!widget.cloudOnly)
                      TextButton.icon(
                        onPressed: _busy ? null : widget.onOpenBackendDialog,
                        icon: const Icon(Icons.tune_rounded, size: 16),
                        label: const Text('Backend Settings'),
                      ),
                    if (isAuthenticated || mfaRequired || recoveryPending)
                      TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () async {
                                await widget.api.signOutSupabase();
                                if (mounted) {
                                  _mfaCodeCtrl.clear();
                                  setState(() => _error = null);
                                }
                              },
                        icon: const Icon(Icons.logout_rounded, size: 16),
                        label: const Text('Sign Out'),
                      )
                    else if (!widget.cloudOnly)
                      TextButton.icon(
                        onPressed: _busy ? null : widget.onSwitchToLocalEngine,
                        icon: const Icon(Icons.memory_rounded, size: 16),
                        label: const Text('Use Local Engine'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
