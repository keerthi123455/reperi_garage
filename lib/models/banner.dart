import '../services/home_content_service.dart';

/// Home screen banner paths.
///
/// The constants below are the hardcoded defaults — used as a fallback
/// when the CMS can't be reached. In normal operation `HomeContentService`
/// loads the live list from the `home_content` table on launch, and the
/// getters here return THAT instead, so a tile taken offline from the CRM
/// disappears from the home screen without needing an app update.
///
/// A getter returns the `displaySrc` of each live item in the section
/// (the uploaded image URL, or the bundled `assets/images/...` path if no
/// upload yet). The constants are kept so a cold start without network
/// still shows the stock home screen.

/// Fallback — hardcoded 4-wheeler coverflow (portrait, 9:16).
const List<String> _kCoverflowBannersFallback = [
  'assets/images/service.jpg',
  'assets/images/washing.jpg',
  'assets/images/wheelmanagement.jpg',
  'assets/images/paintcare.jpg',
  'assets/images/ac.jpg',
  'assets/images/lighting_services_banner.jpeg',
  'assets/images/other_services_banner.jpeg',
];

List<String> get kCoverflowBanners {
  final cms = HomeContentService.forSection('coverflow');
  if (cms.isEmpty) return _kCoverflowBannersFallback;
  return [for (final i in _shown(cms)) i.displaySrc!];
}

/// Which screen each coverflow slide opens — same order as
/// [kCoverflowBanners]. Always the bundled asset path the home screen's tap
/// handler knows, even after the CRM swaps the picture for an uploaded one
/// (the picture then becomes a web link, so it can't be used for routing).
List<String> get kCoverflowTapTargets {
  final cms = HomeContentService.forSection('coverflow');
  if (cms.isEmpty) return _kCoverflowBannersFallback;
  return [for (final i in _shown(cms)) _tapTarget(i, _kCoverflowBannersFallback)];
}

/// Which coverflow entry is centered on first open.
const String kDefaultCoverflowBanner = 'assets/images/service.jpg';

/// Fallback — hardcoded 2-up service tiles (landscape, 3:2).
const List<String> _kServiceBannersFallback = [
  'assets/images/tyres.jpeg',
  'assets/images/spares.jpeg',
  'assets/images/servicing.jpeg',
  'assets/images/painting.jpeg',
  'assets/images/detailing.jpeg',
  'assets/images/dent.jpeg',
  'assets/images/carspa.jpeg',
  'assets/images/claim.jpeg',
];

List<String> get kServiceBanners {
  final cms = HomeContentService.forSection('tile');
  if (cms.isEmpty) return _kServiceBannersFallback;
  return [for (final i in _shown(cms)) i.displaySrc!];
}

/// Which screen each service tile opens — same order as [kServiceBanners].
/// See [kCoverflowTapTargets].
List<String> get kServiceTapTargets {
  final cms = HomeContentService.forSection('tile');
  if (cms.isEmpty) return _kServiceBannersFallback;
  return [for (final i in _shown(cms)) _tapTarget(i, _kServiceBannersFallback)];
}

// ── Standalone banners ──────────────────────────────────────────────
// The getter always returns the path to display (CMS upload if any,
// otherwise the bundled asset). To hide a banner on the home screen when
// its CMS row is offline, call isBannerActive() before rendering it:
//
//    if (isBannerActive('banner:emergency'))
//      PromoBanner(assetPath: kEmergencyBanner, …)
//
// Rows the CMS doesn't know about (CMS not loaded yet / brand-new banner
// not seeded in the DB) always count as active, so a cold start without
// network still shows the stock home screen.

// Looks up the banner in CMS. If the row is OFFLINE, returns an empty
// string — PromoBanner renders nothing for '' (see widgets/promo_banner.
// dart), so the tile disappears from the home screen. If the row is live,
// returns its uploaded image URL. If the CMS has never heard of this key
// (CMS not loaded yet / brand-new banner not seeded), returns the bundled
// asset so a cold start still shows the stock home screen.
String _banner(String cmsKey, String fallback) {
  final matches = HomeContentService.all.where((i) => i.key == cmsKey).toList();
  if (matches.isEmpty) return fallback;
  final item = matches.first;
  if (!item.isActive) return ''; // hidden by the CRM
  return item.displaySrc ?? fallback;
}

String get kMonthlyWashBanner => _banner('banner:monthlywash', 'assets/images/monthlywash.jpeg');
String get kPpfBanner          => _banner('banner:ppf',         'assets/images/PPFbanner.jpeg');
String get kEmergencyBanner    => _banner('banner:emergency',   'assets/images/emergency.jpeg');
String get kBatteryBanner      => _banner('banner:battery',     'assets/images/battery.jpeg');
String get kFleetBanner        => _banner('banner:fleet',       'assets/images/fleet.jpeg');
String get kPartnerBanner      => _banner('banner:partner',     'assets/images/partner.jpeg');
String get kPollutionBanner    => _banner('banner:pollution',   'assets/images/pollution.jpeg');
String get kInspectionBanner   => _banner('banner:inspection',  'assets/images/inspection.jpeg');

/// Fallback — hardcoded 2-wheeler coverflow.
const List<String> _kTwoWheelerCoverflowBannersFallback = [
  'assets/images/servicing_twowheeler.jpeg',
  'assets/images/washing_twowheeler.jpeg',
];

List<String> get kTwoWheelerCoverflowBanners {
  final cms = HomeContentService.forSection('twowheeler');
  if (cms.isEmpty) return _kTwoWheelerCoverflowBannersFallback;
  return [for (final i in _shown(cms)) i.displaySrc!];
}

/// Which screen each two-wheeler slide opens — same order as
/// [kTwoWheelerCoverflowBanners]. See [kCoverflowTapTargets].
List<String> get kTwoWheelerCoverflowTapTargets {
  final cms = HomeContentService.forSection('twowheeler');
  if (cms.isEmpty) return _kTwoWheelerCoverflowBannersFallback;
  return [for (final i in _shown(cms)) _tapTarget(i, _kTwoWheelerCoverflowBannersFallback)];
}

// ── Tap routing helpers ───────────────────────────────────────────────

/// The items that actually get a picture (same filter for the image list
/// and the tap-target list, so index i always means the same tile).
List<HomeContentItem> _shown(List<HomeContentItem> items) =>
    items.where((i) => (i.displaySrc ?? '').isNotEmpty).toList();

/// The bundled asset path that names this tile's screen:
///  1. its `legacy_asset` (kept when a new picture is uploaded), else
///  2. the stock asset whose file name matches the key ('tile:tyres' →
///     assets/images/tyres.jpeg), else
///  3. the picture itself (only works when it's a bundled asset).
String _tapTarget(HomeContentItem item, List<String> stock) {
  // 0. Chosen in the CRM ("Opens") — wins over everything else.
  final chosen = item.tapTarget?.trim() ?? '';
  if (chosen.isNotEmpty) return '$kTargetPrefix$chosen';
  final legacy = item.legacyAsset?.trim() ?? '';
  if (legacy.isNotEmpty) return legacy;
  final name = _norm(item.key.contains(':') ? item.key.split(':').last : item.key);
  String stemOf(String asset) {
    final file = asset.split('/').last.toLowerCase();
    return _norm(file.contains('.') ? file.substring(0, file.lastIndexOf('.')) : file);
  }
  for (final asset in stock) {
    if (stemOf(asset) == name) return asset;
  }
  // Close match ('wheel' → wheelmanagement, 'lighting' → lighting_services_banner).
  if (name.length >= 3) {
    for (final asset in stock) {
      final stem = stemOf(asset);
      if (stem.startsWith(name) || name.startsWith(stem)) return asset;
    }
  }
  return item.displaySrc ?? '';
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// A tap target chosen in the CRM looks like 'target:pollution'.
const String kTargetPrefix = 'target:';

/// The CRM's "Opens" choice for a standalone banner ('banner:ppf' …), or
/// null when it should keep its own default.
String? bannerTapTarget(String cmsKey) {
  for (final i in HomeContentService.all) {
    if (i.key == cmsKey) return (i.tapTarget?.isNotEmpty ?? false) ? i.tapTarget : null;
  }
  return null;
}
