import 'dart:async';

import 'package:flutter/material.dart';
import '../services/error_handler.dart';

/// Modern error display utilities for consistent error UX across the app
class ErrorDisplay {
  /// Closes ONLY the dialog/route that [context] belongs to — for
  /// self-dismissing popups (toasts, success animations) on a timer.
  /// A plain Navigator.of(context).pop() closes whatever is on top at that
  /// moment, which may be a different dialog, sheet or screen opened in
  /// the meantime.
  static void closeOwnRoute(BuildContext context) {
    if (!context.mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  /// Show error as a styled snackbar (bottom sheet message)
  /// Best for: Quick errors, non-blocking operations, field validation
  static void showErrorSnackBar(
    BuildContext context, {
    required String message,
    Duration duration = const Duration(seconds: 4),
    VoidCallback? onRetry,
  }) {
    // Called with a context whose widget was already removed (e.g. a
    // dialog's context right after Navigator.pop) this lookup is what
    // throws the "'_dependents.isEmpty': is not true" red screen — skip
    // quietly instead.
    if (!context.mounted) return;
    final scaffold = ScaffoldMessenger.of(context);
    scaffold.hideCurrentSnackBar();

    scaffold.showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const SizedBox(width: 8),
            const Icon(Icons.error_outline_rounded, color: Colors.white, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  height: 1.4,
                ),
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(width: 12),
              GestureDetector(
                onTap: () {
                  scaffold.hideCurrentSnackBar();
                  onRetry();
                },
                child: const Text(
                  'RETRY',
                  style: TextStyle(
                    color: Color(0xFFD4A017),
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ]
          ],
        ),
        backgroundColor: Colors.red.shade700,
        elevation: 6,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        behavior: SnackBarBehavior.floating,
        duration: duration,
      ),
    );
  }

  /// Show error as a beautiful dialog
  /// Best for: Critical errors, errors requiring user acknowledgment
  static void showErrorDialog(
    BuildContext context, {
    required String title,
    required String message,
    String actionLabel = 'OK',
    VoidCallback? onAction,
    VoidCallback? onRetry,
  }) {
    if (!context.mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111111),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.error_outline_rounded,
                color: Colors.red,
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 14,
            fontWeight: FontWeight.w500,
            height: 1.6,
          ),
        ),
        actions: [
          if (onRetry != null)
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                onRetry();
              },
              child: const Text(
                'RETRY',
                style: TextStyle(
                  color: Color(0xFFD4A017),
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              onAction?.call();
            },
            child: Text(
              actionLabel,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Show error as a styled banner at the top
  /// Best for: Non-intrusive, persistent errors, network issues
  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
      showErrorBanner(
    BuildContext context, {
    required String message,
    VoidCallback? onRetry,
  }) {
    return ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.red.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.warning_amber_rounded,
                    color: Colors.redAccent,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    message,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 10),
              GestureDetector(
                onTap: onRetry,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD4A017).withOpacity(0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'Try Again',
                    style: TextStyle(
                      color: Color(0xFFD4A017),
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              ),
            ]
          ],
        ),
        backgroundColor: Colors.red.shade900.withOpacity(0.9),
        elevation: 8,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        margin: const EdgeInsets.all(12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
      ),
    );
  }

  /// A slim, self-dismissing premium toast — rendered through the root
  /// overlay via showGeneralDialog rather than ScaffoldMessenger's
  /// showSnackBar. A SnackBar attaches to whichever Scaffold is highest in
  /// the widget tree, so one triggered while a dialog/bottom sheet is open
  /// renders *underneath* it — invisible until the dialog closes. This
  /// renders above everything, including an open dialog, and looks the
  /// same everywhere it's used instead of every screen hand-rolling its
  /// own SnackBar styling.
  static void showPremiumToast(
    BuildContext context, {
    required String message,
    IconData icon = Icons.check_circle_rounded,
    Color accent = const Color(0xFFD4A017),
    VoidCallback? onRetry,
    Duration duration = const Duration(milliseconds: 2400),
  }) {
    // Same guard as showErrorSnackBar — a toast requested from a context
    // that's already been popped is dropped instead of crashing.
    if (!context.mounted) return;
    // The toast floats in the app's top overlay instead of being pushed as
    // a (transparent, full-screen) dialog route — so the screen underneath
    // keeps working while it shows: taps, scrolling, typing, Back.
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    // One toast at a time — a new one replaces the one on screen (before,
    // a second toast stacked right on top of the first).
    _currentToast?.remove();
    final handle = _ToastHandle();
    handle.entry = OverlayEntry(
      builder: (_) => _PremiumToast(
        message: message,
        icon: icon,
        accent: accent,
        duration: duration,
        onRetry: onRetry,
        onGone: () {
          if (_currentToast == handle) _currentToast = null;
          handle.remove();
        },
      ),
    );
    _currentToast = handle;
    overlay.insert(handle.entry!);
  }

  static _ToastHandle? _currentToast;

  /// Convenience wrapper around [showPremiumToast] for error copy —
  /// resolves [error] through [ErrorHandler.getUserMessage] first so
  /// screens never have to show a raw exception string.
  static void showPremiumError(
    BuildContext context, {
    required dynamic error,
    String? customMessage,
    VoidCallback? onRetry,
  }) {
    showPremiumToast(
      context,
      message: customMessage ?? ErrorHandler.getUserMessage(error),
      icon: Icons.error_outline_rounded,
      accent: const Color(0xFFE5484D),
      onRetry: onRetry,
    );
  }

  /// Parse error and show appropriate error message
  /// Handles the entire error-to-UI pipeline in one call
  static void showError(
    BuildContext context, {
    required dynamic error,
    String? customMessage,
    VoidCallback? onRetry,
    bool useDialog = false,
  }) {
    final message = customMessage ?? ErrorHandler.getUserMessage(error);

    if (useDialog) {
      showErrorDialog(
        context,
        title: 'Something Went Wrong',
        message: message,
        onRetry: onRetry,
      );
    } else {
      showErrorSnackBar(
        context,
        message: message,
        onRetry: onRetry,
      );
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// The toast body for ErrorDisplay.showPremiumToast — a slim rounded card,
// icon badge, and optional "RETRY" tap target, self-dismissing after
// [duration] unless tapped first.
// ─────────────────────────────────────────────────────────────────────────────
/// Removes a toast's overlay entry exactly once.
class _ToastHandle {
  OverlayEntry? entry;
  bool _removed = false;

  void remove() {
    if (_removed) return;
    _removed = true;
    entry?.remove();
    entry?.dispose();
  }
}

class _PremiumToast extends StatefulWidget {
  const _PremiumToast({
    required this.message,
    required this.icon,
    required this.accent,
    required this.duration,
    required this.onGone,
    this.onRetry,
  });

  final String message;
  final IconData icon;
  final Color accent;
  final Duration duration;
  final VoidCallback onGone;
  final VoidCallback? onRetry;

  @override
  State<_PremiumToast> createState() => _PremiumToastState();
}

class _PremiumToastState extends State<_PremiumToast> with SingleTickerProviderStateMixin {
  // Same look and timing as before: 260 ms fade + rise in, [duration] on
  // screen (counted from when it appears), 260 ms out.
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  Timer? _timer;
  bool _closing = false;
  bool _disposing = false;

  @override
  void initState() {
    super.initState();
    _c.forward();
    _timer = Timer(widget.duration, _dismiss);
  }

  @override
  void dispose() {
    _disposing = true; // already being taken off screen — don't remove it again
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  void _dismiss() {
    if (!mounted || _closing) return;
    _closing = true;
    _timer?.cancel();
    _c.reverse().whenCompleteOrCancel(() {
      if (!_disposing) widget.onGone();
    });
  }

  @override
  Widget build(BuildContext context) {
    // Sits above the keyboard when it's open (before, it hid behind it).
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Align(
      alignment: Alignment.bottomCenter,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: 20 + keyboard, left: 24, right: 24),
          // Touches go straight through to the screen underneath — unless the
          // toast has a RETRY button, which stays tappable.
          // Never wider than a phone toast, even on an iPad.
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: IgnorePointer(
            ignoring: widget.onRetry == null,
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, child) {
                final t = Curves.easeOutCubic.transform(_c.value.clamp(0.0, 1.0));
                return Opacity(
                  opacity: _c.value.clamp(0.0, 1.0),
                  child: Transform.translate(offset: Offset(0, (1 - t) * 24), child: child),
                );
              },
              child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1C),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: widget.accent.withOpacity(0.32)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.45),
                    blurRadius: 26,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: widget.accent.withOpacity(0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(widget.icon, color: widget.accent, size: 16),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      widget.message,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                  ),
                  if (widget.onRetry != null) ...[
                    const SizedBox(width: 12),
                    GestureDetector(
                      onTap: () {
                        _dismiss();
                        widget.onRetry!();
                      },
                      child: Text(
                        'RETRY',
                        style: TextStyle(
                          color: widget.accent,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
            ),
          ),
          ),
        ),
      ),
    );
  }
}
