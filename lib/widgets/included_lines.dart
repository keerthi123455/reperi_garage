import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// How many "What's included" lines a package CARD shows before "+N more".
const int kCardIncludedLines = 4;

/// The bullet in front of each line.
enum IncludedBullet { check, dot }

/// The first [max] "What's included" lines of a package, as check-marked
/// chips — the card view on the tiered package screens. The lines come from
/// the `services` table (`features`), so they're edited from the CRM's
/// Packages tab without an app update.
///
/// More than [max] lines → a "+N more" link that smoothly opens the card to
/// show them all ("Show less" folds it back). Long lines are trimmed with "…"
/// instead of overflowing, on any phone size and font scale.
class IncludedChips extends StatefulWidget {
  const IncludedChips({
    super.key,
    required this.lines,
    required this.accent,
    this.duration,
    this.note,
    this.max = kCardIncludedLines,
    this.fontSize = 12,
  });

  final List<String> lines;
  final Color accent;
  final int max;
  final double fontSize;

  /// "4–5 hours" etc. (services.duration) — a small clock chip above the lines.
  final String? duration;

  /// The CRM note under the package (CatalogItem.note) — shown below the lines.
  final String? note;

  @override
  State<IncludedChips> createState() => _IncludedChipsState();
}

class _IncludedChipsState extends State<IncludedChips> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final live = widget.lines.where((l) => l.trim().isNotEmpty).toList();
    final time = (widget.duration ?? '').trim();
    final note = (widget.note ?? '').trim();
    if (live.isEmpty && time.isEmpty && note.isEmpty) return const SizedBox.shrink();
    final shown = _open ? live : live.take(widget.max).toList();
    final extra = live.length - widget.max;

    return _Smooth(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (time.isNotEmpty) ...[PackageTime(text: time, accent: widget.accent), const SizedBox(height: 10)],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < shown.length; i++)
                _FadeRise(
                  key: ValueKey('chip-$i-${shown[i]}'),
                  delay: Duration(milliseconds: 40 * (i < widget.max ? i : i - widget.max)),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: widget.accent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check_circle, color: widget.accent, size: 13),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            shown[i].trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppColors.txt,
                              fontSize: widget.fontSize,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (extra > 0) _MoreToggle(open: _open, extra: extra, accent: widget.accent, onTap: () => setState(() => _open = !_open)),
          if (note.isNotEmpty) ...[const SizedBox(height: 8), PackageNote(text: note)],
        ],
      ),
    );
  }
}

/// The first [max] lines one under another (cards that list lines rather
/// than showing chips), with the same smooth "+N more" / "Show less".
class IncludedList extends StatefulWidget {
  const IncludedList({
    super.key,
    required this.lines,
    required this.accent,
    this.duration,
    this.note,
    this.max = kCardIncludedLines,
    this.fontSize = 13,
    this.textColor,
    this.bullet = IncludedBullet.check,
    this.iconSize = 16,
    this.gap = 8,
  });

  final List<String> lines;
  final Color accent;
  final int max;
  final double fontSize;
  final Color? textColor;
  final IncludedBullet bullet;
  final double iconSize;
  final double gap;

  /// "4–5 hours" etc. (services.duration) — a small clock chip above the lines.
  final String? duration;

  /// The CRM note under the package (CatalogItem.note) — shown below the lines.
  final String? note;

  @override
  State<IncludedList> createState() => _IncludedListState();
}

class _IncludedListState extends State<IncludedList> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final live = widget.lines.where((l) => l.trim().isNotEmpty).toList();
    final time = (widget.duration ?? '').trim();
    final note = (widget.note ?? '').trim();
    if (live.isEmpty && time.isEmpty && note.isEmpty) return const SizedBox.shrink();
    final shown = _open ? live : live.take(widget.max).toList();
    final extra = live.length - widget.max;
    return _Smooth(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (time.isNotEmpty) ...[PackageTime(text: time, accent: widget.accent), const SizedBox(height: 10)],
          for (var i = 0; i < shown.length; i++)
            _FadeRise(
              key: ValueKey('line-$i-${shown[i]}'),
              delay: Duration(milliseconds: 40 * (i < widget.max ? i : i - widget.max)),
              child: Padding(
                padding: EdgeInsets.only(bottom: i == shown.length - 1 ? 0 : widget.gap + 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.bullet == IncludedBullet.check)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(Icons.check_circle, color: widget.accent, size: widget.iconSize),
                      )
                    else
                      Container(
                        margin: EdgeInsets.only(top: widget.fontSize * 0.45),
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(color: widget.accent, shape: BoxShape.circle),
                      ),
                    SizedBox(width: widget.bullet == IncludedBullet.check ? 10 : 10),
                    Expanded(
                      child: Text(
                        shown[i].trim(),
                        style: TextStyle(
                          color: widget.textColor ?? AppColors.txt.withOpacity(0.85),
                          fontSize: widget.fontSize,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (extra > 0) _MoreToggle(open: _open, extra: extra, accent: widget.accent, onTap: () => setState(() => _open = !_open)),
          if (note.isNotEmpty) ...[const SizedBox(height: 8), PackageNote(text: note)],
        ],
      ),
    );
  }
}

/// How long a package takes ("4–5 hours"), as a small clock chip.
class PackageTime extends StatelessWidget {
  const PackageTime({super.key, required this.text, required this.accent});

  final String text;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final t = text.trim();
    if (t.isEmpty) return const SizedBox.shrink();
    return Semantics(
      label: 'Takes $t',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.txt.withOpacity(0.06),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule_rounded, size: 13, color: accent),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                t,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: AppColors.txt.withOpacity(0.85), fontSize: 11.5, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The CRM note under a package ("Consumables charged extra"): a small ⓘ
/// line. [boxed] gives it a soft gold box (used at checkout).
class PackageNote extends StatelessWidget {
  const PackageNote({super.key, required this.text, this.boxed = false});

  final String text;
  final bool boxed;

  @override
  Widget build(BuildContext context) {
    final t = text.trim();
    if (t.isEmpty) return const SizedBox.shrink();
    const gold = Color(0xFFC9A227);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(Icons.info_outline_rounded, size: 14, color: boxed ? gold : AppColors.mut),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            t,
            style: TextStyle(
              color: boxed ? gold : AppColors.mut,
              fontSize: 12,
              height: 1.4,
              fontWeight: boxed ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ],
    );
    if (!boxed) return row;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: gold.withOpacity(0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: row,
    );
  }
}

/// "+2 more" / "Show less" with a turning chevron.
class _MoreToggle extends StatelessWidget {
  const _MoreToggle({required this.open, required this.extra, required this.accent, required this.onTap});

  final bool open;
  final int extra;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: open ? 'Show fewer lines' : 'Show $extra more lines',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 10, 8, 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                open ? 'Show less' : '+$extra more',
                style: TextStyle(color: accent, fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 2),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                child: Icon(Icons.keyboard_arrow_down_rounded, color: accent, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Grows / shrinks smoothly when lines are shown or hidden.
class _Smooth extends StatelessWidget {
  const _Smooth({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSize(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topLeft,
        child: child,
      );
}

/// A short, calm entrance: fade in while rising 6 px. Runs once per line.
class _FadeRise extends StatelessWidget {
  const _FadeRise({super.key, required this.child, this.delay = Duration.zero});

  final Widget child;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    final total = const Duration(milliseconds: 320) + delay;
    final start = delay.inMilliseconds / total.inMilliseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: total,
      curve: Interval(start, 1, curve: Curves.easeOutCubic),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 6 * (1 - t)), child: child),
      ),
      child: child,
    );
  }
}
