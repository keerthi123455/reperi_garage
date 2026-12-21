import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_colors.dart';
import 'auth_ui.dart' show AuthPage;

// ═════════════════════════════════════════════════════════════════════════
//  OTP motion — the look of the "email me a code" flow (sign up + log in).
//
//  Only the LOOK lives here. The screens keep their own logic, buttons,
//  links and navigation exactly as before:
//   • runOtpSending()  — runs the screen's own send call behind a
//     full-screen "sending your code" animation (at least ~2 s), then
//     slides up into the code screen. Errors are re-thrown unchanged, so
//     the screen's existing error handling shows the same messages.
//   • OtpCodeEntry     — 6 boxes on top of the screen's own code
//     controller (paste / autofill still work). Shows a mechanic fixing a
//     red car while the screen checks the code; the car drives off when
//     it's right; a puff of smoke + gentle shake when it's wrong.
// ═════════════════════════════════════════════════════════════════════════

const Color _gold = Color(0xFFD4A017);
const Color _goldDark = Color(0xFFB98A0F);
const Color _green = Color(0xFF1FAA59);
const Color _red = Color(0xFFD9363E);

/// For AnimatedSwitcher: the old child fades out in the first half, the new
/// one fades in during the second half, so two texts never overlap.
const Curve kOtpHandOff = Interval(0.5, 1.0, curve: Curves.easeOut);

Widget otpHandOffTransition(Widget child, Animation<double> animation) =>
    FadeTransition(opacity: CurvedAnimation(parent: animation, curve: kOtpHandOff), child: child);

bool _reduceMotion(BuildContext context) => MediaQuery.maybeOf(context)?.disableAnimations ?? false;

// ── 1. Sending ───────────────────────────────────────────────────────────

/// Runs [send] (the screen's own `signInWithOtp(...)` call) while a
/// full-screen animation shows what's happening:
///   [firstStep] → "Emailing you a 6-digit code" → "Opening the code screen".
///
/// [onSent] runs as soon as the email is confirmed sent — before the
/// animation slides away — so the screen can switch to its code step
/// underneath. Any error from [send] is re-thrown as-is.
Future<void> runOtpSending(
  BuildContext context, {
  required String email,
  required Future<void> Function() send,
  required VoidCallback onSent,
  String firstStep = 'Getting things ready',
}) async {
  HapticFeedback.selectionClick();
  // Close the keyboard and forget the focused field (e.g. Email), so it
  // doesn't jump back open when the code screen appears.
  FocusManager.instance.primaryFocus?.unfocus();
  final result = await Navigator.of(context).push<_SendResult>(
    PageRouteBuilder<_SendResult>(
      // Not opaque: the screen underneath stays laid out while this covers
      // it, so the code step can already be scrolled into place.
      opaque: false,
      transitionDuration: const Duration(milliseconds: 320),
      reverseTransitionDuration: const Duration(milliseconds: 520),
      pageBuilder: (_, _, _) => _OtpSendingScreen(email: email, send: send, onSent: onSent, firstStep: firstStep),
      transitionsBuilder: (_, animation, _, child) {
        // In: fade. Out: slide up, revealing the code screen. The wrappers
        // stay the same widgets both ways so the screen is never rebuilt
        // (a rebuild would send a second email).
        final leaving = animation.status == AnimationStatus.reverse;
        return FadeTransition(
          opacity: leaving
              ? const AlwaysStoppedAnimation<double>(1)
              : CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: SlideTransition(
            position: leaving
                ? Tween(begin: const Offset(0, -1), end: Offset.zero)
                    .animate(CurvedAnimation(parent: animation, curve: Curves.easeInCubic))
                : const AlwaysStoppedAnimation<Offset>(Offset.zero),
            child: child,
          ),
        );
      },
    ),
  );
  final error = result?.error;
  if (error != null) Error.throwWithStackTrace(error, result!.stack ?? StackTrace.current);
}

class _SendResult {
  const _SendResult([this.error, this.stack]);
  final Object? error;
  final StackTrace? stack;
}

enum _SendPhase { preparing, sealed, flying, sent }

class _OtpSendingScreen extends StatefulWidget {
  const _OtpSendingScreen({required this.email, required this.send, required this.onSent, required this.firstStep});

  final String email;
  final Future<void> Function() send;
  final VoidCallback onSent;
  final String firstStep;

  @override
  State<_OtpSendingScreen> createState() => _OtpSendingScreenState();
}

class _OtpSendingScreenState extends State<_OtpSendingScreen> with TickerProviderStateMixin {
  static const _minShow = Duration(milliseconds: 2200);

  late final AnimationController _hover =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  late final AnimationController _trail =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 500));

  _SendPhase _phase = _SendPhase.preparing;
  bool _lastDone = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _hover.dispose();
    _trail.dispose();
    super.dispose();
  }

  Future<void> _pause(int ms) => Future.delayed(Duration(milliseconds: ms));

  Future<void> _run() async {
    if (_started) return;
    _started = true;
    final started = DateTime.now();
    // Start sending straight away; the intro plays meanwhile. The error is
    // caught here so it's never "unhandled" while the intro runs.
    final outcome = Future.sync(widget.send).then<_SendResult?>(
      (_) => null,
      onError: (Object e, StackTrace s) => _SendResult(e, s),
    );

    await _pause(450);
    if (!mounted) return;
    setState(() => _phase = _SendPhase.sealed);
    HapticFeedback.lightImpact();
    await _pause(450);
    if (!mounted) return;
    setState(() => _phase = _SendPhase.flying);
    if (!_reduceMotion(context)) {
      _hover.repeat(reverse: true);
      _trail.repeat();
    }

    final failed = await outcome;
    final left = _minShow - DateTime.now().difference(started);
    if (left > Duration.zero) await Future.delayed(left);
    if (!mounted) return;

    if (failed != null) {
      Navigator.of(context).pop(failed);
      return;
    }

    _hover.stop();
    _trail.stop();
    setState(() => _phase = _SendPhase.sent);
    HapticFeedback.mediumImpact();
    widget.onSent();
    await _pause(900);
    if (!mounted) return;
    setState(() => _lastDone = true);
    await _pause(260);
    if (!mounted) return;
    Navigator.of(context).pop(const _SendResult());
  }

  @override
  Widget build(BuildContext context) {
    final sent = _phase == _SendPhase.sent;
    final sealed = _phase != _SendPhase.preparing;
    final flying = _phase == _SendPhase.flying;
    // Keeps the (now frozen) hover position while it leaves — no snap back.
    final hovering = flying || sent;
    return PopScope(
      canPop: false, // the code is on its way — back is ignored for these 2 seconds
      child: Scaffold(
        backgroundColor: AppColors.ink,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _InboxIcon(sent: sent),
                    SizedBox(
                      height: 76,
                      child: AnimatedOpacity(
                        opacity: flying ? 1 : 0,
                        duration: const Duration(milliseconds: 260),
                        child: AnimatedBuilder(
                          animation: _trail,
                          builder: (_, _) => CustomPaint(
                            size: const Size(4, 76),
                            painter: _TrailPainter(_trail.value),
                          ),
                        ),
                      ),
                    ),
                    AnimatedBuilder(
                      animation: _hover,
                      builder: (context, child) {
                        final t = Curves.easeInOut.transform(_hover.value);
                        return Transform.translate(
                          offset: Offset(0, hovering ? -12 * t : 0),
                          child: Transform.rotate(angle: hovering ? -0.035 * t : 0, child: child),
                        );
                      },
                      child: AnimatedSlide(
                        offset: sent ? const Offset(0, -1.6) : Offset.zero,
                        duration: const Duration(milliseconds: 480),
                        curve: Curves.easeInCubic,
                        child: AnimatedScale(
                          scale: sent ? 0.2 : 1,
                          duration: const Duration(milliseconds: 480),
                          curve: Curves.easeInCubic,
                          child: AnimatedOpacity(
                            opacity: sent ? 0 : 1,
                            duration: const Duration(milliseconds: 380),
                            child: _BigEnvelope(sealed: sealed),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 360),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 360),
                      // Old text fades out first, new fades in after — never on top of each other.
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: CurvedAnimation(parent: a, curve: kOtpHandOff),
                        child: SlideTransition(
                          position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a),
                          child: child,
                        ),
                      ),
                      child: Text(
                        sent ? 'Code sent! Check your email' : 'Sending your code',
                        key: ValueKey(sent),
                        textAlign: TextAlign.center,
                        style: GoogleFonts.manrope(color: AppColors.txt, fontSize: 23, fontWeight: FontWeight.w900, height: 1.25),
                      ),
                    ),
                    ),
                    const SizedBox(height: 8),
                    Text.rich(
                      TextSpan(
                        children: [
                          const TextSpan(text: 'to '),
                          TextSpan(
                            text: widget.email,
                            style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                      textAlign: TextAlign.center,
                      style: GoogleFonts.manrope(color: AppColors.mut, fontSize: 14.5, height: 1.4),
                    ),
                    const SizedBox(height: 30),
                    _StepRow(
                      label: widget.firstStep,
                      state: _phase == _SendPhase.preparing ? _StepState.now : _StepState.done,
                    ),
                    const SizedBox(height: 16),
                    _StepRow(
                      label: 'Emailing you a 6-digit code',
                      state: _phase == _SendPhase.preparing
                          ? _StepState.waiting
                          : (sent ? _StepState.done : _StepState.now),
                    ),
                    const SizedBox(height: 16),
                    _StepRow(
                      label: 'Opening the code screen',
                      state: !sent ? _StepState.waiting : (_lastDone ? _StepState.done : _StepState.now),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InboxIcon extends StatelessWidget {
  const _InboxIcon({required this.sent});

  final bool sent;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: sent ? 1.12 : 1,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutBack,
      child: SizedBox(
        width: 66,
        height: 66,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: 60,
              height: 60,
              margin: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                color: AppColors.surfaceRaised,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: sent ? _green : AppColors.line, width: 1.6),
              ),
              child: Icon(Icons.inbox_rounded, size: 30, color: sent ? _green : AppColors.mut),
            ),
            Positioned(
              right: -2,
              top: 0,
              child: AnimatedScale(
                scale: sent ? 1 : 0,
                duration: const Duration(milliseconds: 360),
                curve: Curves.easeOutBack,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: const BoxDecoration(color: _green, shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: Text('1', style: GoogleFonts.manrope(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w900)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrailPainter extends CustomPainter {
  _TrailPainter(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = _gold
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    const dash = 6.0, gap = 6.0;
    final x = size.width / 2;
    for (var y = -12 + t * 12; y < size.height; y += dash + gap) {
      final a = math.max(0.0, y), b = math.min(size.height, y + dash);
      if (b > a) canvas.drawLine(Offset(x, a), Offset(x, b), p);
    }
  }

  @override
  bool shouldRepaint(_TrailPainter old) => old.t != t;
}

/// The gold envelope. Open flap → closes, and the black "R" stamp presses on.
class _BigEnvelope extends StatelessWidget {
  const _BigEnvelope({required this.sealed});

  final bool sealed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 156,
      height: 108,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: sealed ? 1 : 0),
        duration: const Duration(milliseconds: 480),
        curve: Curves.easeInOutCubic,
        builder: (context, closed, _) => Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Positioned.fill(child: CustomPaint(painter: _EnvelopePainter(closed))),
            Positioned(
              top: 46,
              child: Opacity(
                opacity: closed.clamp(0.0, 1.0).toDouble(),
                child: Transform.scale(
                  scale: 2.2 - 1.2 * Curves.easeOutBack.transform(closed.clamp(0.0, 1.0).toDouble()),
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: const BoxDecoration(color: Color(0xFF121212), shape: BoxShape.circle),
                    alignment: Alignment.center,
                    child: Text('R', style: GoogleFonts.manrope(color: _gold, fontSize: 20, fontWeight: FontWeight.w900)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EnvelopePainter extends CustomPainter {
  _EnvelopePainter(this.closed);

  /// 0 = flap open (pointing up), 1 = sealed (pointing down).
  final double closed;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(18));
    canvas.drawRRect(r, Paint()..color = _gold);
    final apexY = -size.height * 0.55 + (size.height * 0.55 + size.height * 0.6) * closed;
    final flap = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, apexY)
      ..close();
    canvas.drawPath(flap, Paint()..color = _goldDark);
  }

  @override
  bool shouldRepaint(_EnvelopePainter old) => old.closed != closed;
}

enum _StepState { waiting, now, done }

class _StepRow extends StatelessWidget {
  const _StepRow({required this.label, required this.state});

  final String label;
  final _StepState state;

  @override
  Widget build(BuildContext context) {
    final Widget icon = switch (state) {
      _StepState.waiting => Container(
          key: const ValueKey('w'),
          width: 24,
          height: 24,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.line, width: 2)),
        ),
      _StepState.now => const SizedBox(
          key: ValueKey('n'),
          width: 24,
          height: 24,
          child: Padding(
            padding: EdgeInsets.all(2),
            child: CircularProgressIndicator(strokeWidth: 2.6, color: _gold),
          ),
        ),
      _StepState.done => Container(
          key: const ValueKey('d'),
          width: 24,
          height: 24,
          decoration: const BoxDecoration(color: _green, shape: BoxShape.circle),
          child: const Icon(Icons.check_rounded, color: Colors.white, size: 16),
        ),
    };
    return Row(
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          transitionBuilder: (c, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: c),
          child: icon,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 260),
            style: GoogleFonts.manrope(
              color: state == _StepState.waiting ? AppColors.mut : AppColors.txt,
              fontSize: 15,
              fontWeight: state == _StepState.now ? FontWeight.w800 : FontWeight.w600,
              height: 1.3,
            ),
            child: Text(label),
          ),
        ),
      ],
    );
  }
}

/// The small gold envelope shown at the top of the code step (in place of
/// the car + scooter), so it follows on from the sending animation.
class OtpEnvelopeBadge extends StatelessWidget {
  const OtpEnvelopeBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Transform.scale(scale: 0.6 + 0.4 * t, child: Opacity(opacity: t.clamp(0.0, 1.0).toDouble(), child: child)),
      child: SizedBox(
        width: 84,
        height: 58,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(child: CustomPaint(painter: _EnvelopePainter(1))),
            Positioned(
              top: 24,
              child: Container(
                width: 24,
                height: 24,
                decoration: const BoxDecoration(color: Color(0xFF121212), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Text('R', style: GoogleFonts.manrope(color: _gold, fontSize: 12, fontWeight: FontWeight.w900)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── 2. Code entry ────────────────────────────────────────────────────────

/// The warm Reperi yellow of the success page.
const Color kReperiYellow = Color(0xFFFCC605);
const Color _navy = Color(0xFF012259);

/// The 6 code boxes, sitting on the screen's own [controller] (so paste,
/// autofill and the screen's verify code all work as before).
///
/// The keyboard opens only when the boxes are tapped.
///
/// The screen tells it what's happening:
///  • [checking] — its verify call is running → a soft gold wave runs
///    through the boxes.
///  • [verified] — the code was right → the warm yellow page opens in a
///    circle from the boxes, the red car drives through, tick. It stays
///    until the screen moves on (Home / back), then fades away.
///  • [failures] — bump it each time the code is wrong → the boxes shake,
///    the digits drop out, and a red line says the OTP was wrong.
/// [onCompleted] fires when the 6th digit is in (the screen calls its own
/// verify function there, same as tapping its Verify button).
class OtpCodeEntry extends StatefulWidget {
  const OtpCodeEntry({
    super.key,
    required this.controller,
    required this.checking,
    required this.verified,
    required this.failures,
    required this.onCompleted,
    this.email,
    this.onChangeEmail,
    this.scrollAnchor,
    this.length = 6,
  });

  final TextEditingController controller;
  final bool checking;
  final bool verified;
  final int failures;
  final VoidCallback onCompleted;

  /// Shown in the "check your email" box when the screen's own title
  /// doesn't already say where the code went.
  final String? email;

  /// "Wrong email? Change email" in the note — the screen's own action for
  /// going back to the email. Null hides the link.
  final VoidCallback? onChangeEmail;

  /// Something above the code (e.g. the Email field) to land with at the
  /// top of the screen, so it shows whole instead of half cut off.
  final GlobalKey? scrollAnchor;
  final int length;

  @override
  State<OtpCodeEntry> createState() => _OtpCodeEntryState();
}

class _OtpCodeEntryState extends State<OtpCodeEntry> with TickerProviderStateMixin {
  final _focus = FocusNode();
  final _boxesKey = GlobalKey();
  late final AnimationController _shake =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 460));
  late final AnimationController _wave =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  late final AnimationController _fall =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 760));
  // Slow breathing glow on the code panel until it's tapped.
  late final AnimationController _glow =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  bool _glowStarted = false;

  _SuccessHandle? _success;
  bool _error = false; // red boxes
  bool _errorText = false; // the red line under them
  String? _falling; // the wrong code while its digits drop out
  int _run = 0; // cancels an older sequence when a newer one starts

  static const _fallDirs = [-1.0, 0.8, -0.6, 1.0, -0.9, 0.6];

  String get _code => widget.controller.text;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _focus.addListener(_focusChanged);
    if (widget.checking) _later(_startChecking);
    // No auto keyboard. Scroll the page so the code boxes are where you land
    // — done while the "sending" animation still covers the screen, so it's
    // already in place when that slides away.
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToMe(0));
    // Once more after the page's own size animations have settled.
    Future.delayed(const Duration(milliseconds: 520), () => _scrollToMe(0));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_glowStarted) {
      _glowStarted = true;
      if (!_still) _glow.repeat(reverse: true);
    }
  }

  /// Nothing typed, not tapped yet: the panel glows and the first box shows
  /// a blinking cursor, so it's obvious where the code goes.
  bool get _inviting =>
      !_focus.hasFocus &&
      _code.isEmpty &&
      !_error &&
      !widget.checking &&
      !widget.verified &&
      _falling == null &&
      _success == null;

  @override
  void didUpdateWidget(OtpCodeEntry old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
    // Start the sequences just after this update, not in the middle of it.
    if (widget.failures != old.failures) {
      _later(_runFailure);
    } else if (widget.verified && !old.verified) {
      _later(_runSuccess);
    } else if (widget.checking && !old.checking) {
      _later(_startChecking);
    } else if (!widget.checking && old.checking && !widget.verified) {
      _later(_stopChecking);
    }
  }

  void _later(void Function() f) => Future.microtask(() {
        if (mounted) f();
      });

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    _shake.dispose();
    _wave.dispose();
    _fall.dispose();
    _glow.dispose();
    // Screen is going away (e.g. on to Home) — the yellow page fades out
    // over whatever comes next.
    _success?.release();
    super.dispose();
  }

  bool get _still => _reduceMotion(context);

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (_falling != null && _code != _falling) _falling = null;
      if (_code.isNotEmpty && _falling == null) {
        _error = false;
        _errorText = false;
      }
    });
    if (_code.length == widget.length &&
        !widget.checking &&
        !widget.verified &&
        _success == null &&
        _falling == null) {
      HapticFeedback.lightImpact();
      widget.onCompleted();
    }
  }

  /// Puts the top of the code section just under the status bar / top bar.
  void _scrollToMe(int frames) {
    if (!mounted || frames > 30) return;
    final box = context.findRenderObject();
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return;
    if (box is! RenderBox || !box.hasSize || !box.attached) {
      // Not laid out yet — try on the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToMe(frames + 1));
      return;
    }
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final position = scrollable.position;
    final covered = AuthPage.coveredTopOf(context) ?? MediaQuery.paddingOf(context).top;
    final vp = position.viewportDimension;
    final minGap = covered + 12;
    final meTop = viewport.getOffsetToReveal(box, 0).offset; // offset that puts the code section at the top
    // Room under the code section for Resend + the Verify button.
    final need = box.size.height + 110;
    double target;
    final anchor = widget.scrollAnchor?.currentContext?.findRenderObject();
    if (anchor is RenderBox && anchor.hasSize && anchor.attached) {
      // Land with the anchor (e.g. the Email field) whole, just under the top…
      target = viewport.getOffsetToReveal(anchor, 0).offset - minGap;
      // …unless that pushes the code or Verify off the bottom.
      if ((meTop - target) + need > vp) target = meTop - math.max(minGap, vp - need);
    } else {
      var gap = math.max(minGap, vp * 0.18);
      if (gap + need > vp) gap = math.max(minGap, vp - need);
      target = meTop - gap;
    }
    target = target.clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
    if ((target - position.pixels).abs() < 1) return;
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    if (visible && !_still) {
      position.animateTo(target, duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic);
    } else {
      position.jumpTo(target); // still covered — just be there
    }
  }

  void _startChecking() {
    _run++;
    _focus.unfocus();
    setState(() {
      _error = false;
      _errorText = false;
    });
    if (!_still) _wave.repeat();
  }

  void _stopChecking() {
    _wave
      ..stop()
      ..reset();
    if (mounted) setState(() {});
  }

  Offset? _boxesCenter() {
    final box = _boxesKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  void _runSuccess() {
    _stopChecking();
    HapticFeedback.mediumImpact();
    _success ??= _SuccessHandle.show(context, origin: _boxesCenter());
  }

  Future<void> _runFailure() async {
    final me = ++_run;
    _stopChecking();
    // Failed after the code was accepted (e.g. saving the account).
    _success?.release();
    _success = null;
    final wrong = _code;
    setState(() {
      _error = true;
      _falling = wrong.isEmpty ? null : wrong;
    });
    HapticFeedback.heavyImpact();
    if (_still) {
      setState(() => _errorText = true);
      await Future.delayed(const Duration(milliseconds: 300));
    } else {
      _shake.forward(from: 0);
      // The red line comes in as the digits finish dropping out.
      Future.delayed(const Duration(milliseconds: 380), () {
        if (mounted && me == _run && _error) setState(() => _errorText = true);
      });
      await _fall.forward(from: 0);
    }
    if (!mounted || me != _run) return;
    setState(() => _falling = null);
    _fall.reset();
    // Clear the wrong code — unless they've already started changing it.
    if (_code == wrong) widget.controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _EmailNote(
          email: widget.email,
          onChangeEmail: widget.onChangeEmail,
          enabled: !widget.checking && !widget.verified && _success == null,
        ),
        const SizedBox(height: 14),
        _panel(),
        AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 320),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, -0.35), end: Offset.zero).animate(a),
                child: child,
              ),
            ),
            child: _errorText
                ? Padding(
                    key: const ValueKey('wrong'),
                    padding: const EdgeInsets.only(top: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error_outline_rounded, color: _red, size: 18),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'The OTP was wrong or expired. Try again.',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.manrope(
                              color: _red,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox(key: ValueKey('ok'), width: double.infinity),
          ),
        ),
      ],
    );
  }

  /// "Enter the 6-digit code" panel around the boxes — gold border with a
  /// slow glow while it's waiting, red after a wrong code. Tapping anywhere
  /// on it opens the keyboard.
  Widget _panel() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (widget.checking || widget.verified) return;
        _focus.requestFocus();
      },
      child: AnimatedBuilder(
        animation: _glow,
        builder: (context, child) {
          final inviting = _inviting;
          final g = inviting ? (_still ? 0.6 : Curves.easeInOut.transform(_glow.value)) : 0.0;
          final border = _error ? _red : (inviting ? Color.lerp(_gold.withValues(alpha: 0.55), _gold, g)! : _gold);
          return Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: border, width: 1.6),
              boxShadow: inviting
                  ? [BoxShadow(color: _gold.withValues(alpha: 0.16 * (0.4 + 0.6 * g)), blurRadius: 0, spreadRadius: 1 + 4 * g)]
                  : null,
            ),
            child: child,
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.dialpad_rounded, size: 18, color: _goldDark),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Enter the 6-digit code',
                    style: GoogleFonts.manrope(
                      color: AppColors.txt,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _boxes(),
          ],
        ),
      ),
    );
  }

  Widget _boxes() {
    return AnimatedBuilder(
      animation: Listenable.merge([_shake, _wave, _fall]),
      builder: (context, _) {
        final t = _shake.value;
        final dx = math.sin(t * math.pi * 6) * 7 * (1 - t);
        return Transform.translate(
          offset: Offset(dx, 0),
          child: LayoutBuilder(
            builder: (context, c) {
              // Narrow screens: tighter gaps and boxes, never wider than the row.
              final gap = c.maxWidth < 250 ? 6.0 : 8.0;
              final w = ((c.maxWidth - gap * (widget.length - 1)) / widget.length).clamp(22.0, 50.0).toDouble();
              final shown = _falling ?? _code;
              final inviting = _inviting;
              final checking = _wave.isAnimating;
              return SizedBox(
                key: _boxesKey,
                height: 58,
                child: Stack(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < widget.length; i++) ...[
                          if (i > 0) SizedBox(width: gap),
                          _Box(
                            width: w,
                            char: i < shown.length ? shown[i] : null,
                            active: _falling == null && i == _code.length && (_focus.hasFocus || inviting),
                            error: _error,
                            wave: checking ? _waveAt(i) : 0,
                            fall: _falling == null
                                ? null
                                : ((_fall.value * 760 - i * 45) / 520).clamp(0.0, 1.0).toDouble(),
                            fallDir: _fallDirs[i % _fallDirs.length],
                          ),
                        ],
                      ],
                    ),
                    // The real input, invisible, on top of the boxes — taps,
                    // paste, autofill and the keyboard all go to it.
                    Positioned.fill(
                      child: Opacity(
                        opacity: 0.01,
                        child: TextField(
                          controller: widget.controller,
                          focusNode: _focus,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          scrollPadding: _scrollPad(context),
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(widget.length),
                          ],
                          showCursor: false,
                          enableSuggestions: false,
                          autocorrect: false,
                          style: const TextStyle(color: Colors.transparent, fontSize: 1),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            counterText: '',
                            isCollapsed: true,
                          ),
                          onTap: () => setState(() {}),
                          onSubmitted: (_) {
                            if (_code.length == widget.length && !widget.checking) widget.onCompleted();
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  /// When the keyboard opens, the page scrolls so the "Enter the 6-digit
  /// code" label above and the red line / Resend below stay in view too —
  /// never under the top strip or the keyboard (less room on short screens).
  EdgeInsets _scrollPad(BuildContext context) {
    final mq = MediaQuery.of(context);
    final covered = AuthPage.coveredTopOf(context) ?? mq.padding.top;
    final room = mq.size.height - mq.viewInsets.bottom - covered;
    // Roomy: the label above + red line, Resend and the Verify button below.
    if (room > 430) return EdgeInsets.fromLTRB(20, covered + 52, 20, 160);
    if (room > 330) return EdgeInsets.fromLTRB(20, covered + 52, 20, 96);
    return EdgeInsets.fromLTRB(20, covered + 8, 20, 16);
  }


  /// A soft pulse that travels left → right through the boxes.
  double _waveAt(int i) {
    final p = (_wave.value - i * 0.11) % 1.0;
    return p < 0.5 ? math.sin(p / 0.5 * math.pi) : 0.0;
  }
}

// ── 3. Success: warm yellow page with the red car ───────────────────────
//
// Lives in the app's top overlay (not a route), so the screen's own
// navigation — Home, closing the login sheet, Back — works exactly as
// before underneath it; when the screen moves on, this fades away on top.

class _SuccessHandle {
  OverlayEntry? _entry;
  bool _removed = false;
  final ValueNotifier<bool> leaving = ValueNotifier(false);
  Timer? _safety;

  static _SuccessHandle show(BuildContext context, {Offset? origin}) {
    final h = _SuccessHandle();
    h._entry = OverlayEntry(builder: (_) => _SuccessPage(handle: h, origin: origin));
    Overlay.of(context, rootOverlay: true).insert(h._entry!);
    // If the screen never moves on, don't leave the page up for ever.
    h._safety = Timer(const Duration(seconds: 8), h.release);
    return h;
  }

  void release() {
    if (!_removed) leaving.value = true;
  }

  void _remove() {
    if (_removed) return;
    _removed = true;
    _safety?.cancel();
    _entry?.remove();
    _entry?.dispose();
  }
}

class _SuccessPage extends StatefulWidget {
  const _SuccessPage({required this.handle, this.origin});

  final _SuccessHandle handle;
  final Offset? origin;

  @override
  State<_SuccessPage> createState() => _SuccessPageState();
}

class _SuccessPageState extends State<_SuccessPage> with TickerProviderStateMixin {
  /// The whole sequence, in ms (fits inside the screens' 2.2 s hold).
  static const double total = 2100;
  late final AnimationController _t =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2100));
  late final AnimationController _out =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
  bool _started = false;

  @override
  void initState() {
    super.initState();
    widget.handle.leaving.addListener(_leave);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (_reduceMotion(context)) {
      _t.value = 1; // straight to the tick
    } else {
      _t.forward();
    }
  }

  @override
  void dispose() {
    widget.handle.leaving.removeListener(_leave);
    _t.dispose();
    _out.dispose();
    super.dispose();
  }

  void _leave() {
    if (!widget.handle.leaving.value || _out.isAnimating || _out.value > 0) return;
    _out.forward().whenCompleteOrCancel(widget.handle._remove);
  }

  double _seg(double ms, double from, double to, Curve curve) =>
      curve.transform(((ms - from) / (to - from)).clamp(0.0, 1.0).toDouble());

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_t, _out]),
      builder: (context, _) {
        final ms = _t.value * total;
        final size = MediaQuery.sizeOf(context);
        final origin = widget.origin ?? size.center(Offset.zero);
        // Circle grows from the code boxes until it covers the screen.
        final far = [
          origin,
          Offset(size.width - origin.dx, origin.dy),
          Offset(origin.dx, size.height - origin.dy),
          Offset(size.width - origin.dx, size.height - origin.dy),
        ].map((o) => o.distance).reduce(math.max);
        final reveal = _seg(ms, 0, 650, Curves.easeInOutCubic);
        final words = _seg(ms, 900, 1350, Curves.easeOutCubic);
        return Opacity(
          opacity: 1 - Curves.easeOut.transform(_out.value),
          child: AbsorbPointer(
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle.dark,
              child: ClipPath(
                clipper: _CircleReveal(origin, reveal >= 1 ? far * 1.5 : far * reveal),
                child: Material(
                  color: kReperiYellow,
                  child: SafeArea(
                    child: LayoutBuilder(
                      builder: (context, c) {
                        // Sized from the actual screen: as wide as fits (with
                        // side margins), never more than ~38% of the height.
                        var sceneW = math.min(c.maxWidth - 48, 420.0);
                        var sceneH = sceneW * 0.6;
                        if (sceneH > c.maxHeight * 0.38) {
                          sceneH = c.maxHeight * 0.38;
                          sceneW = sceneH / 0.6;
                        }
                        return Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: sceneW,
                                  height: sceneH,
                                  child: CustomPaint(painter: _SuccessPainter(ms, c.maxWidth)),
                                ),
                                const SizedBox(height: 26),
                                Opacity(
                                  opacity: words,
                                  child: Transform.translate(
                                    offset: Offset(0, 12 * (1 - words)),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          "You're verified",
                                          textAlign: TextAlign.center,
                                          style: GoogleFonts.manrope(
                                            color: _navy,
                                            fontSize: 26,
                                            fontWeight: FontWeight.w800,
                                            height: 1.2,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          'Welcome to Reperi',
                                          textAlign: TextAlign.center,
                                          style: GoogleFonts.manrope(
                                            color: _navy.withValues(alpha: 0.72),
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w600,
                                            height: 1.4,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CircleReveal extends CustomClipper<Path> {
  _CircleReveal(this.center, this.radius);

  final Offset center;
  final double radius;

  @override
  Path getClip(Size size) => Path()..addOval(Rect.fromCircle(center: center, radius: radius));

  @override
  bool shouldReclip(_CircleReveal old) => old.center != center || old.radius != radius;
}

/// The red car drives in, settles, the navy tick pops above it, and the car
/// drives off. [ms] is the time into the sequence; [screenW] lets the car
/// enter and leave from the screen edges.
class _SuccessPainter extends CustomPainter {
  _SuccessPainter(this.ms, this.screenW);

  final double ms;
  final double screenW;

  static const Color carRed = Color(0xFFE5484D);
  static const Color carDark = Color(0xFFC33A40);
  static const Color glass = Color(0xFFCFE6FF);
  static const Color tyre = Color(0xFF1B2430);
  static const Color hub = Color(0xFFB9C3CF);

  double _seg(double from, double to, Curve curve) =>
      curve.transform(((ms - from) / (to - from)).clamp(0.0, 1.0).toDouble());

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final carW = w * 0.62;
    final s = carW / 132; // car drawn on a 132-wide grid
    final carH = 62 * s;
    final ground = h - 6;
    final parkX = (w - carW) / 2;
    final edge = (screenW - w) / 2; // the scene box's margin to the screen edge
    final startX = -edge - carW - 12;
    final endX = w + edge + 12;

    final inT = _seg(200, 950, Curves.easeOutCubic);
    final outT = _seg(1450, 2050, Curves.easeInCubic);
    final x = ms < 1450 ? startX + (parkX - startX) * inT : parkX + (endX - parkX) * outT;
    final moving = (ms > 200 && ms < 950) || (ms > 1450 && ms < 2050);
    final speed = ms < 1450 ? (1 - inT) : outT; // 0..1, for the speed lines
    // A soft settle when it parks.
    final settle = ms > 950 && ms < 1250 ? math.sin((ms - 950) / 300 * math.pi) * (1 - (ms - 950) / 300) : 0.0;
    final wheelTurn = (x - startX) / (10 * s);

    // Tick above the car.
    final tick = _seg(900, 1350, Curves.easeOutBack);
    if (tick > 0) {
      final c = Offset(w / 2, h * 0.26);
      final r = w * 0.115;
      canvas.drawCircle(c, r * tick, Paint()..color = _navy);
      final k = _seg(1050, 1400, Curves.easeOutCubic);
      if (k > 0) {
        final u = r / 30;
        final path = Path()
          ..moveTo(c.dx - 13 * u, c.dy + 1 * u)
          ..lineTo(c.dx - 4 * u, c.dy + 10 * u)
          ..lineTo(c.dx + 14 * u, c.dy - 10 * u);
        final metric = path.computeMetrics().first;
        canvas.drawPath(
          metric.extractPath(0, metric.length * k),
          Paint()
            ..color = kReperiYellow
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.5 * u
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }

    // Shadow, speed lines, car.
    if (x > -carW - edge - 10 && x < w + edge + 10) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x + carW / 2, ground), width: carW * 0.9, height: 8 * s),
        Paint()..color = _navy.withValues(alpha: 0.14),
      );
      if (moving && speed > 0.05) {
        final line = Paint()
          ..color = _navy.withValues(alpha: 0.28 * speed)
          ..strokeWidth = 3 * s
          ..strokeCap = StrokeCap.round;
        for (var i = 0; i < 3; i++) {
          final y = ground - carH * (0.35 + i * 0.18);
          final len = carW * (0.18 + 0.12 * i) * speed;
          canvas.drawLine(Offset(x - 8 * s - len, y), Offset(x - 8 * s, y), line);
        }
      }
      canvas.save();
      canvas.translate(x, ground - carH - 3 * s * settle);
      canvas.scale(s);
      _car(canvas, wheelTurn);
      canvas.restore();
    }
  }

  void _car(Canvas canvas, double turn) {
    Paint p(Color c) => Paint()
      ..color = c
      ..isAntiAlias = true;
    final body = Path()
      ..moveTo(8, 44)
      ..quadraticBezierTo(8, 34, 18, 33)
      ..lineTo(36, 31)
      ..lineTo(50, 16)
      ..quadraticBezierTo(54, 12, 62, 12)
      ..lineTo(86, 12)
      ..quadraticBezierTo(93, 12, 97, 18)
      ..lineTo(106, 31)
      ..lineTo(118, 34)
      ..quadraticBezierTo(124, 36, 124, 44)
      ..lineTo(124, 50)
      ..lineTo(8, 50)
      ..close();
    canvas.drawPath(body, p(carRed));
    canvas.drawPath(
      Path()
        ..moveTo(54, 19)
        ..quadraticBezierTo(57, 16, 62, 16)
        ..lineTo(70, 16)
        ..lineTo(70, 30)
        ..lineTo(42, 31)
        ..close(),
      p(glass),
    );
    canvas.drawPath(
      Path()
        ..moveTo(74, 16)
        ..lineTo(86, 16)
        ..quadraticBezierTo(90, 16, 93, 20)
        ..lineTo(100, 30)
        ..lineTo(74, 30)
        ..close(),
      p(glass),
    );
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(8, 44, 116, 6), const Radius.circular(2)), p(carDark));
    canvas.drawCircle(const Offset(120, 41), 2.6, p(const Color(0xFFFFE08A)));
    for (final cx in [34.0, 98.0]) {
      canvas.drawCircle(Offset(cx, 52), 10, p(tyre));
      canvas.drawCircle(Offset(cx, 52), 4, p(hub));
      canvas.save();
      canvas.translate(cx, 52);
      canvas.rotate(turn);
      canvas.drawRect(const Rect.fromLTWH(-1, -8, 2, 16), p(hub.withValues(alpha: 0.6)));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_SuccessPainter o) => o.ms != ms || o.screenW != screenW;
}

class _EmailNote extends StatelessWidget {
  const _EmailNote({this.email, this.onChangeEmail, this.enabled = true});

  final String? email;
  final VoidCallback? onChangeEmail;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final strong = TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800);
    final base = GoogleFonts.manrope(color: AppColors.txt, fontSize: 13.5, height: 1.45);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: _gold.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.mark_email_unread_outlined, color: _goldDark, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      if (email != null && email!.trim().isNotEmpty) ...[
                        const TextSpan(text: 'We sent a 6-digit code to '),
                        TextSpan(text: email!.trim(), style: strong),
                        const TextSpan(text: '. '),
                      ],
                      const TextSpan(text: 'Open your email and find the message from '),
                      TextSpan(text: 'Reperi', style: strong),
                      const TextSpan(text: '.\n'),
                      TextSpan(text: 'Not there? Check Spam or Promotions.', style: TextStyle(color: AppColors.mut)),
                    ],
                  ),
                  style: base,
                ),
                if (onChangeEmail != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Wrong email? ', style: base.copyWith(color: AppColors.mut)),
                        InkWell(
                          onTap: enabled ? onChangeEmail : null,
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                            child: Text(
                              'Change email',
                              style: base.copyWith(
                                color: enabled ? AppColors.txt : AppColors.mut,
                                fontWeight: FontWeight.w800,
                                decoration: TextDecoration.underline,
                                decorationColor: _gold,
                                decorationThickness: 2,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({
    required this.width,
    required this.char,
    required this.active,
    required this.error,
    this.wave = 0,
    this.fall,
    this.fallDir = 1,
  });

  final double width;
  final String? char;
  final bool active;
  final bool error;

  /// 0..1 — the gold "checking" pulse passing through this box.
  final double wave;

  /// 0..1 while this box's digit drops out (wrong code); null otherwise.
  final double? fall;
  final double fallDir;

  @override
  Widget build(BuildContext context) {
    final border = error ? _red : (active ? _gold : Color.lerp(AppColors.line, _gold, wave * 0.9)!);
    final digit = Text(
      char ?? '',
      style: GoogleFonts.manrope(color: AppColors.txt, fontSize: 24, fontWeight: FontWeight.w900),
    );
    final Widget content;
    final f = fall;
    if (f != null && char != null) {
      // Wrong code: the digit tips over and drops out of the box.
      final e = Curves.easeIn.transform(f);
      content = Transform.translate(
        offset: Offset(fallDir * 5 * e, 34 * e),
        child: Transform.rotate(
          angle: fallDir * 0.55 * e,
          child: Opacity(opacity: (1 - e).clamp(0.0, 1.0).toDouble(), child: digit),
        ),
      );
    } else {
      content = AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, a) => ClipRect(
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.7), end: Offset.zero).animate(a),
            child: FadeTransition(opacity: a, child: child),
          ),
        ),
        child: char == null
            ? (active ? const _Caret(key: ValueKey('caret')) : const SizedBox(key: ValueKey('empty')))
            : Transform.translate(
                key: ValueKey('c$char'),
                offset: Offset(0, -3 * wave),
                child: digit,
              ),
      );
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      width: width,
      height: 56,
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border, width: active || error || wave > 0.3 ? 1.8 : 1.4),
        boxShadow: active ? [BoxShadow(color: _gold.withValues(alpha: 0.20), blurRadius: 0, spreadRadius: 3)] : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12.5),
        child: Center(child: content),
      ),
    );
  }
}

class _Caret extends StatefulWidget {
  const _Caret({super.key});

  @override
  State<_Caret> createState() => _CaretState();
}

class _CaretState extends State<_Caret> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000))
    ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) => Opacity(
        opacity: _c.value < 0.5 ? 1 : 0,
        child: Container(width: 2, height: 24, color: _gold),
      ),
    );
  }
}

/// The little road scene: a red car with its bonnet up and a mechanic
/// working on it (sparks fly); on success he gives a thumbs-up and the car
/// zooms off; on a wrong code the car coughs out a puff of smoke.
/// Drawn on a 240 × 120 grid, scaled to fit.