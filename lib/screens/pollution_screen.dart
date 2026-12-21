import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import '../theme/theme_controller.dart';
import 'payment_screen.dart';
import '../services/catalog_service.dart';
import '../widgets/catalog_gate.dart';
import '../widgets/included_lines.dart';
import '../services/contact_settings.dart';

/// Pollution-certificate pickup/drop-off offer screen.
///
/// [vehicleId] identifies which vehicle this booking is for (mirrors the
/// pattern used by ServicingPackageScreen/WashingPackageScreen etc.).
/// [onAvail] overrides the default "Book Now" behaviour (push
/// PaymentScreen, then record the booking in `pollution_booking`) —
/// left as a callback rather than hardcoding it as the only option, the
/// same way other package screens are awaited with `.then(...)`.
class PollutionScreen extends StatefulWidget {
  const PollutionScreen({
    super.key,
    required this.vehicleId,
    this.onAvail,
  });

  final String vehicleId;
  final VoidCallback? onAvail;

  static const _heroAsset = 'assets/images/pollution_hero.jpg';
  /// The service in the Supabase `services` table — its price is shown
  /// here and charged by the server.
  static const _serviceKey = 'pollution_check';

  @override
  State<PollutionScreen> createState() => _PollutionScreenState();
}

class _PollutionScreenState extends State<PollutionScreen> {
  /// Filled in by PaymentScreen when this screen was opened before the
  /// customer had a vehicle (see PaymentScreen.onVehicleResolved), so the
  /// booking saved below is attached to the right vehicle.
  String? _resolvedVehicleId;
  String get _vehicleId => _resolvedVehicleId ?? widget.vehicleId;

  @override
  void initState() {
    super.initState();
    // AppColors' fields are mutated in place by themeController, not routed
    // through an InheritedWidget — nothing marks this screen dirty on its
    // own when the toggle flips, so it must listen and rebuild itself.
    themeController.addListener(_onThemeChanged);
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  Future<void> _callSupport() async {
    await launchUrl(ContactSettings.telUri());
  }


  void _bookNow() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PaymentScreen(
          title: CatalogService.byKey(PollutionScreen._serviceKey)?.name ?? 'Pollution Certificate Check',
          duration: CatalogService.byKey(PollutionScreen._serviceKey)?.duration ?? 'Same day',
          vehicleId: _vehicleId,
          onVehicleResolved: (id) => _resolvedVehicleId = id,
          // Saved to `pollution_booking` by the server, with doorstep
          // pickup & drop and the dedicated delivery partner.
          serviceKeys: const [PollutionScreen._serviceKey],
          bookingSection: 'pollution',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CatalogGate(builder: (context) {
    if (CatalogService.byKey(PollutionScreen._serviceKey) == null) {
      return const CatalogEmpty(message: 'Pollution certificate pickup isn\'t available right now. Please check back soon.');
    }

    return Scaffold(
      backgroundColor: AppColors.ink,
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _Hero()),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Solid card that stands apart from the page (black in
                  // light mode, white in dark mode) so the 3 steps get read.
                  // Built with isDark from AppColors each rebuild — not
                  // const — so it flips when the theme toggles.
                  _HowItWorksCard(isDark: AppColors.isDark),
                  const SizedBox(height: 26),
                  _PriceCard(
                    price: CatalogService.byKey(PollutionScreen._serviceKey)?.priceText ?? '',
                    onAvail: widget.onAvail ?? _bookNow,
                    onCall: _callSupport,
                  ),
                  if ((CatalogService.byKey(PollutionScreen._serviceKey)?.note ?? '').isNotEmpty) ...[
                    const SizedBox(height: 10),
                    PackageNote(text: CatalogService.byKey(PollutionScreen._serviceKey)!.note),
                  ],
                  const SizedBox(height: 18),
                  const _TrackingCard(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    });
  }
}

/// Full-bleed hero image with the headline overlaid on a bottom gradient,
/// plus a floating back button — keeps the top of the screen feeling like
/// one image rather than an image-then-text stack.
class _Hero extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        AspectRatio(
          aspectRatio: 4 / 3,
          child: Image.asset(
            PollutionScreen._heroAsset,
            fit: BoxFit.cover,
          ),
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  AppColors.ink.withOpacity(0.55),
                  AppColors.ink,
                ],
                stops: const [0.35, 0.75, 1.0],
              ),
            ),
          ),
        ),
        Positioned(
          top: 8,
          left: 8,
          child: SafeArea(
            bottom: false,
            child: _BackButton(),
          ),
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 22,
          child: RichText(
            text: TextSpan(
              style: GoogleFonts.manrope(
                fontSize: 26,
                height: 1.25,
                fontWeight: FontWeight.w800,
                color: AppColors.txt,
              ),
              children: [
                const TextSpan(text: 'Get your pollution certificate\nbefore it '),
                TextSpan(
                  text: 'expires',
                  style: TextStyle(color: AppColors.accent),
                ),
                const TextSpan(text: '.'),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _BackButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.ink.withOpacity(0.55),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => Navigator.maybePop(context),
        child: const Padding(
          padding: EdgeInsets.all(8),
          child: Icon(Symbols.arrow_back, color: Colors.white, size: 20),
        ),
      ),
    );
  }
}

/// "How it works" — 3 short, bold steps on a solid card.
/// Light mode: black card, white text. Dark mode: the opposite (white card,
/// black text), so it always stands out from the page. Gold numbers in both.
/// No fixed heights: every line wraps, so large phone text sizes just make
/// the card taller (never overflow).
class _HowItWorksCard extends StatelessWidget {
  const _HowItWorksCard({required this.isDark});
  final bool isDark;

  static const _steps = [
    'We pick up your car from your home.',
    'We send you a photo of the test.',
    'We bring your car back with the certificate.',
  ];

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? Colors.white : AppColors.onAccentDark;
    final fg = isDark ? AppColors.onAccentDark : Colors.white;
    // Darker gold on the white card so the small caps stay readable.
    final gold = isDark ? AppColors.accent2 : AppColors.accent;
    final divider = isDark ? const Color(0xFFECE9E2) : const Color(0xFF2A2416);

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: isDark ? Colors.white : const Color(0xFF3A3018)),
        boxShadow: isDark
            ? null
            : const [BoxShadow(color: Color(0x2E12100B), blurRadius: 24, offset: Offset(0, 10))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'HOW IT WORKS',
            style: GoogleFonts.manrope(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.8,
              color: gold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '3 easy steps',
            style: GoogleFonts.manrope(
              fontSize: 25,
              height: 1.2,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
              color: fg,
            ),
          ),
          const SizedBox(height: 22),
          for (var i = 0; i < _steps.length; i++)
            _StepRow(
              index: i + 1,
              text: _steps[i],
              isLast: i == _steps.length - 1,
              textColor: fg,
            ),
          const SizedBox(height: 18),
          Container(height: 1, color: divider),
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(Symbols.verified, fill: 1, size: 21, color: gold),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'YOU STAY AT HOME',
                  style: GoogleFonts.manrope(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                    color: gold,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One step: solid gold number, gold line down to the next number, and the
/// step in big bold text.
class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.index,
    required this.text,
    required this.isLast,
    required this.textColor,
  });
  final int index;
  final String text;
  final bool isLast;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: AppColors.accent,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$index',
                  textScaler: TextScaler.noScaling, // must fit the 40px circle
                  style: GoogleFonts.manrope(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.onAccentDark,
                  ),
                ),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2.5,
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    color: AppColors.accent,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 6, bottom: isLast ? 2 : 24),
              child: Text(
                text,
                style: GoogleFonts.manrope(
                  fontSize: 19.5,
                  height: 1.3,
                  fontWeight: FontWeight.w800,
                  color: textColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Elevated, isolated price + CTA — kept visually separate from the
/// explanatory content above so it reads as "the offer" rather than
/// just another line of text.
class _PriceCard extends StatelessWidget {
  const _PriceCard({required this.price, required this.onAvail, required this.onCall});
  final String price;
  final VoidCallback onAvail;
  final VoidCallback onCall;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.surfaceRaised,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Avail this convenience at just',
            style: GoogleFonts.manrope(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.mut,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            price,
            style: GoogleFonts.manrope(
              fontSize: 32,
              fontWeight: FontWeight.w800,
              color: AppColors.txt,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    onPressed: onAvail,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: AppColors.onAccentDark,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      'Book Now',
                      style: GoogleFonts.manrope(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 50,
                height: 50,
                child: OutlinedButton(
                  onPressed: onCall,
                  style: OutlinedButton.styleFrom(
                    padding: EdgeInsets.zero,
                    side: BorderSide(color: AppColors.accent, width: 1.4),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Icon(Symbols.call, color: AppColors.accent, size: 20),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Safety/trust reassurance — deliberately styled softer than the price
/// card (outline instead of solid fill, icon-led) since its job is to
/// ease "handing my car to a stranger" anxiety, not to sell.
class _TrackingCard extends StatelessWidget {
  const _TrackingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.accent.withOpacity(0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Symbols.location_on, color: AppColors.accent, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'See where your vehicle is at all times',
                  style: GoogleFonts.manrope(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.txt,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Live tracking keeps you posted from pickup to drop-off, so your car is never out of sight.',
                  style: GoogleFonts.manrope(
                    fontSize: 12.5,
                    height: 1.4,
                    fontWeight: FontWeight.w500,
                    color: AppColors.mut,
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