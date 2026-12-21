import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/guest_mode.dart';
import '../theme/app_colors.dart';
import '../widgets/auth_ui.dart';
import '../widgets/error_display.dart';
import '../widgets/guest_sheets.dart';
import '../widgets/otp_motion.dart';
import 'home_screen.dart';
import 'login_screen.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key, this.fromLogin = false, this.returnOnSuccess = false});

  /// Opened from the login screen's "Create an account" — then "Log in"
  /// just goes back to it.
  final bool fromLogin;

  /// Opened (via that login) from the "sign in to continue" sheet: after
  /// signing up, hand back to it instead of opening a fresh Home, so the
  /// booking carries on.
  final bool returnOnSuccess;

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen>
    with SingleTickerProviderStateMixin {
  final usernameController = TextEditingController();
  final phoneController = TextEditingController();
  final passwordController = TextEditingController();
  final otpController = TextEditingController();

  bool _isLoading = false;
  bool _obscurePassword = true;

  // Set once signUp() succeeds without immediately returning a session —
  // that means the Supabase project has "Confirm email" turned on, so a
  // verification code was sent and this screen has to collect it before
  // the account is actually usable. If a session comes back right away
  // instead (confirmation disabled project-side), this never gets set and
  // signup goes straight to Home exactly as before this feature existed.
  bool _awaitingOtp = false;
  bool _verifyingOtp = false;

  // Look only (OtpCodeEntry): checking → mechanic scene, verified → car
  // drives off, each failure → shake + clear.
  bool _checkingCode = false;
  bool _otpVerified = false;
  int _otpFailures = 0;

  /// The "checking" wave shows for at least this long, so it never flashes.
  static const _minCheck = Duration(milliseconds: 700);
  Future<void> _holdUntil(DateTime started, Duration minimum) async {
    final left = minimum - DateTime.now().difference(started);
    if (left > Duration.zero) await Future.delayed(left);
  }

  late AnimationController _fadeController;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _fadeController,
      curve: Curves.easeOut,
    );
    _fadeController.forward();
    // The yellow "Sign in as guest" sheet is now shown ONLY when the user
    // explicitly taps the Continue as guest button (see _guestTapped).
  }

  void _continueAsGuest() {
    if (!mounted) return;
    if (widget.returnOnSuccess) {
      // From the "sign in to continue" sheet: just step back (not signed up).
      final route = ModalRoute.of(context);
      if (route == null || !route.isActive) return;
      final navigator = Navigator.of(context);
      navigator.popUntil((r) => identical(r, route));
      navigator.pop(false);
      return;
    }
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const HomeScreen()),
      (route) => false,
    );
  }

  @override
  void dispose() {
    usernameController.dispose();
    phoneController.dispose();
    passwordController.dispose();
    otpController.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  Future<void> _handleSignUp() async {
    final email = usernameController.text.trim();
    final phone = phoneController.text.trim();
    final password = passwordController.text.trim();

    if (email.isEmpty || phone.isEmpty || password.isEmpty) {
      ErrorDisplay.showPremiumToast(
        context,
        message: 'Fill in your email, phone, and password to create an account.',
        icon: Icons.info_outline_rounded,
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      // Sends the code through Supabase's regular email-OTP delivery (the
      // same "Magic Link" template the garage/admin reset flow and this
      // screen's own login-OTP option use) rather than calling
      // auth.signUp() and depending on a separate "Confirm signup"
      // template. shouldCreateUser: true creates the auth user right now,
      // with no password set yet — verifying the code below (see
      // _verifySignupOtp for why that verify uses OtpType.signup, not
      // .email, despite the send call being identical either way) both
      // confirms the email and returns a session, which is what then lets
      // _verifySignupOtp actually set the password.
      // Same call as before — it now runs behind the full-screen "sending
      // your code" animation, which switches to the code step (onSent)
      // only once the email has really gone out.
      await runOtpSending(
        context,
        email: email,
        firstStep: 'Creating your account',
        send: () => Supabase.instance.client.auth
            .signInWithOtp(email: email, shouldCreateUser: true)
            .timeout(const Duration(seconds: 15)),
        onSent: () {
          if (!mounted) return;
          setState(() {
            _awaitingOtp = true;
            _isLoading = false;
            _checkingCode = false;
            _otpVerified = false;
            otpController.clear();
          });
        },
      );
      return;
    } on TimeoutException {
      if (!mounted) return;
      ErrorDisplay.showPremiumError(
        context,
        error: 'timeout',
        customMessage: 'That took too long — check your internet connection and try again.',
      );
    } catch (e) {
      if (!mounted) return;
      ErrorDisplay.showPremiumError(context, error: e);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // pushReplacement only swaps this SignupScreen for HomeScreen —
  // LoginScreen (pushed underneath when the user tapped "Register Now")
  // would stay buried as the stack's first route. The bottom nav's Home
  // button pops back to whatever route is first, so a freshly-registered
  // user tapping Home would get popped all the way back to that buried
  // LoginScreen — looking like a logout. Clearing the whole stack here
  // guarantees Home is the first route.
  void _goHome() {
    if (widget.returnOnSuccess) {
      // Back to the login underneath with "signed up" — it closes itself
      // too, and the "sign in to continue" sheet carries on the booking.
      final route = ModalRoute.of(context);
      if (route == null || !route.isActive) return;
      final navigator = Navigator.of(context);
      navigator.popUntil((r) => identical(r, route));
      navigator.pop(true);
      return;
    }
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const HomeScreen()),
      (route) => false,
    );
  }

  Future<void> _verifySignupOtp() async {
    final email = usernameController.text.trim();
    final phone = phoneController.text.trim();
    final password = passwordController.text.trim();
    // Strip anything but digits — some OTP email templates format the
    // code with a space or dash for readability (e.g. "123 456"), and a
    // straight copy-paste would otherwise send that exact string to
    // verifyOTP, which fails as "invalid" even though the digits
    // themselves are correct.
    final code = otpController.text.replaceAll(RegExp(r'[^0-9]'), '');

    if (code.isEmpty) {
      ErrorDisplay.showPremiumToast(
        context,
        message: 'Enter the code we sent to your email.',
        icon: Icons.info_outline_rounded,
      );
      return;
    }

    setState(() {
      _verifyingOtp = true;
      _checkingCode = true;
    });
    final checkStarted = DateTime.now();

    try {
      // type: OtpType.signup, not .email — GoTrue categorizes a brand-new
      // account's first confirmation code differently server-side from an
      // existing account's login/reset code, even though signInWithOtp
      // sends both through the identical "Magic Link" email template.
      // Verifying a new account's code with .email produces a generic
      // "token has expired or is invalid" / otp_expired error every time,
      // regardless of how fast or correctly the code is typed — that
      // mismatch, not a real formatting or expiry issue, was the actual
      // cause of repeated "expired" failures here.
      final response = await Supabase.instance.client.auth
          .verifyOTP(email: email, token: code, type: OtpType.signup)
          .timeout(const Duration(seconds: 15));

      await _holdUntil(checkStarted, _minCheck);
      if (!mounted) return;

      if (response.session == null) {
        // Wrong / expired code: the boxes shake, the digits drop out and a
        // red line says so (no toast).
        setState(() {
          _verifyingOtp = false;
          _checkingCode = false;
          _otpFailures++;
        });
        return;
      }

      // Right code → the car drives off while the account is finished.
      setState(() => _otpVerified = true);
      final verifiedAt = DateTime.now();

      // The OTP-created account has no password yet (signInWithOtp never
      // takes one) — now that verifyOTP has authenticated this session,
      // set the real password and phone the person entered on the form.
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: password, data: {'phone': phone}),
      );

      await _holdUntil(verifiedAt, const Duration(milliseconds: 2200));
      if (!mounted) return;
      _goHome();
    } on TimeoutException {
      await _holdUntil(checkStarted, _minCheck);
      if (!mounted) return;
      // Not a wrong code — the connection was slow: keep the toast, no shake.
      setState(() {
        _verifyingOtp = false;
        _checkingCode = false;
        _otpVerified = false;
      });
      ErrorDisplay.showPremiumError(
        context,
        error: 'timeout',
        customMessage: 'That took too long — check your internet connection and try again.',
      );
    } catch (e) {
      await _holdUntil(checkStarted, _minCheck);
      if (!mounted) return;
      // Wrong / expired code: the boxes shake, the digits drop out and a
      // red line says so (no toast).
      setState(() {
        _verifyingOtp = false;
        _checkingCode = false;
        _otpVerified = false;
        _otpFailures++;
      });
    }
  }

  Future<void> _resendSignupOtp() async {
    final email = usernameController.text.trim();
    setState(() => _verifyingOtp = true);
    try {
      // Re-sending is just another signInWithOtp call, same as sending the
      // first one — Supabase's own rate-limiting is what stops this being
      // spammed, not anything this app needs to track itself.
      await runOtpSending(
        context,
        email: email,
        firstStep: 'Getting a fresh code',
        send: () => Supabase.instance.client.auth
            .signInWithOtp(email: email, shouldCreateUser: true)
            .timeout(const Duration(seconds: 15)),
        onSent: () {
          if (mounted) setState(() => otpController.clear());
        },
      );
      if (!mounted) return;
      ErrorDisplay.showPremiumToast(
        context,
        message: 'Code resent to $email.',
        icon: Icons.mark_email_read_rounded,
      );
    } catch (e) {
      if (!mounted) return;
      ErrorDisplay.showPremiumError(
        context,
        error: e,
        customMessage: 'Could not resend the code. Please try again.',
      );
    } finally {
      if (mounted) setState(() => _verifyingOtp = false);
    }
  }

  /// Guest button on this screen.
  Future<void> _guestTapped() async {
    await GuestMode.enable(source: 'signup_button');
    _continueAsGuest();
  }

  /// "Already have an account? Log in". This is now the first screen the
  /// app opens on, so Login usually isn't underneath — push it. If this
  /// screen was opened from Login ("Create an account"), just go back.
  void _openLogin() {
    final navigator = Navigator.of(context);
    // Only go "back" when the screen underneath really is the login screen.
    if (widget.fromLogin && navigator.canPop()) {
      navigator.pop();
    } else {
      navigator.push(MaterialPageRoute(builder: (_) => const LoginScreen(fromSignup: true)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fadeAnimation,
      child: AuthPage(
        topBar: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 12, 0),
          child: Row(
            children: [
              if (Navigator.of(context).canPop())
                IconButton(
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: Icon(Icons.arrow_back_rounded, color: AppColors.txt),
                ),
              const Spacer(),
              TextButton(
                onPressed: _openLogin,
                style: TextButton.styleFrom(foregroundColor: AppColors.txt),
                child: const Text('Log in', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ),
        children: [
          const Center(child: AuthWordmark()),
          const SizedBox(height: 18),
          AnimatedSize(
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 380),
              switchInCurve: Curves.easeOutCubic,
              child: _awaitingOtp
                  ? const Padding(
                      key: ValueKey('envelope'),
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: OtpEnvelopeBadge(),
                    )
                  : const AuthHero(key: ValueKey('hero')),
            ),
          ),
          ),
          const SizedBox(height: 16),
          // AnimatedSize: when the subtitle goes 2 lines -> 1, the card below
          // glides up instead of jumping while the mechanic is working.
          AnimatedSize(
            duration: const Duration(milliseconds: 360),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 360),
            transitionBuilder: otpHandOffTransition,
            child: AuthTitle(
              // Title stays put while the code is checked (the boxes show
              // that) — no flicker between "checking" and "try again".
              key: ValueKey('$_awaitingOtp$_otpVerified'),
              title: !_awaitingOtp
                  ? 'Car & bike care\nat your doorstep'
                  : _otpVerified
                      ? "You're verified"
                      : 'Check your email',
              subtitle: !_awaitingOtp
                  ? 'Create your free account — it takes a minute.'
                  : _otpVerified
                      ? 'Welcome to Reperi — setting things up…'
                      : 'We sent a 6-digit code to ${usernameController.text.trim()}.',
            ),
          ),
          ),
          const SizedBox(height: 20),
          // Form ↔ code step glide into each other (height + hand-off fade).
          AuthCard(
            child: AuthSmoothSwap(
              child: KeyedSubtree(
                key: ValueKey(_awaitingOtp),
                child: _awaitingOtp ? _buildOtpVerifyStep() : _buildSignupFormStep(),
              ),
            ),
          ),
          AuthSmoothSwap(
            child: _awaitingOtp
                ? const SizedBox(key: ValueKey('code'), width: double.infinity)
                : Column(
                    key: const ValueKey('form'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 18),
                      const AuthOrDivider(),
                      const SizedBox(height: 18),
                      AuthGuestButton(onTap: _guestTapped),
                      const SizedBox(height: 16),
                      AuthSwitchLink(
                        question: 'Already have an account?',
                        action: 'Log in',
                        onTap: _openLogin,
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          const AuthLegalNote(),
        ],
      ),
    );
  }

  Widget _buildSignupFormStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuthField(
          label: 'Email',
          controller: usernameController,
          hint: 'you@example.com',
          icon: Icons.alternate_email_rounded,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 14),
        AuthField(
          label: 'Phone number',
          controller: phoneController,
          hint: '98765 43210',
          icon: Icons.phone_rounded,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 14),
        AuthField(
          label: 'Create a password',
          controller: passwordController,
          hint: 'At least 6 characters',
          icon: Icons.lock_outline_rounded,
          obscure: _obscurePassword,
          onToggleObscure: () => setState(() => _obscurePassword = !_obscurePassword),
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (!_isLoading) _handleSignUp();
          },
        ),
        const SizedBox(height: 18),
        AuthPrimaryButton(
          label: 'Create account',
          loading: _isLoading,
          onTap: _handleSignUp,
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.mark_email_read_outlined, size: 16, color: AppColors.mut),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                "We'll email you a code to confirm.",
                style: TextStyle(color: AppColors.mut, fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Shown once the confirmation code has been sent (see _handleSignUp).
  Widget _buildOtpVerifyStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OtpCodeEntry(
          controller: otpController,
          // Same as the "Change email" button below.
          onChangeEmail: _verifyingOtp
              ? null
              : () => setState(() {
                    _awaitingOtp = false;
                    otpController.clear();
                  }),
          checking: _checkingCode,
          verified: _otpVerified,
          failures: _otpFailures,
          // The 6th digit does what tapping "Verify & continue" does.
          onCompleted: () {
            if (!_verifyingOtp) _verifySignupOtp();
          },
        ),
        const SizedBox(height: 18),
        AuthPrimaryButton(
          label: 'Verify & continue',
          loading: _verifyingOtp,
          onTap: _verifySignupOtp,
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              onPressed: _verifyingOtp ? null : _resendSignupOtp,
              style: TextButton.styleFrom(foregroundColor: AppColors.txt),
              child: const Text('Resend code', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            ),
            TextButton(
              onPressed: _verifyingOtp
                  ? null
                  : () => setState(() {
                        _awaitingOtp = false;
                        otpController.clear();
                      }),
              style: TextButton.styleFrom(foregroundColor: AppColors.mut),
              child: const Text('Change email', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ],
    );
  }
}
