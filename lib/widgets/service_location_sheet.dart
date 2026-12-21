import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../screens/address_management_screen.dart';
import '../services/address_service.dart';
import '../services/geocoding_bridge.dart';
import '../theme/app_colors.dart';
import 'web_location_permission.dart';

/// Where the customer's vehicle is RIGHT NOW (roadside help comes here, not
/// to the saved home address). Returns null if the sheet is closed.
///
/// The result goes to booking-api as options.location:
///   • {'source': 'gps', 'address', 'latitude', 'longitude', 'landmark'}
///   • {'source': 'saved', 'address_id', 'landmark'} — the server reads the
///     saved address itself.
/// Plus 'name' and 'address'/'latitude'/'longitude' for showing it at
/// checkout.
Future<Map<String, dynamic>?> showServiceLocationSheet(
  BuildContext context, {
  String title = "Where's your vehicle right now?",
  String subtitle = 'Our technician comes straight here.',
  String confirmLabel = 'Confirm location',
}) {
  HapticFeedback.selectionClick();
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    // A calm slide-up instead of the default snap.
    sheetAnimationStyle: AnimationStyle(
      duration: const Duration(milliseconds: 380),
      reverseDuration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    ),
    builder: (_) => _ServiceLocationSheet(title: title, subtitle: subtitle, confirmLabel: confirmLabel),
  );
}

const _gold = Color(0xFFD4A017);

enum _GpsState { locating, found, failed }

class _ServiceLocationSheet extends StatefulWidget {
  const _ServiceLocationSheet({required this.title, required this.subtitle, required this.confirmLabel});

  final String title;
  final String subtitle;
  final String confirmLabel;

  @override
  State<_ServiceLocationSheet> createState() => _ServiceLocationSheetState();
}

class _ServiceLocationSheetState extends State<_ServiceLocationSheet> with SingleTickerProviderStateMixin {
  final _addressService = AddressService();
  final _landmark = TextEditingController();
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();

  _GpsState _gps = _GpsState.locating;
  String _gpsError = '';
  Position? _position;
  String _gpsAddress = '';

  List<Map<String, dynamic>> _saved = const [];
  bool _savedLoading = true;

  /// 'gps' or a saved address id.
  String? _choice;

  @override
  void initState() {
    super.initState();
    _locate();
    _loadSaved();
  }

  @override
  void dispose() {
    _pulse.dispose();
    _landmark.dispose();
    super.dispose();
  }

  Future<void> _loadSaved({String? selectNewest}) async {
    try {
      final list = await _addressService.getUserAddresses();
      if (!mounted) return;
      setState(() {
        _saved = list.where((a) => a['latitude'] != null && a['longitude'] != null).toList();
        _savedLoading = false;
        if (selectNewest != null && _saved.isNotEmpty) {
          final known = selectNewest.split(',').toSet();
          final fresh = _saved.where((a) => !known.contains('${a['id']}')).toList();
          if (fresh.isNotEmpty) _choice = '${fresh.last['id']}';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _savedLoading = false);
    }
  }

  Future<void> _locate() async {
    setState(() {
      _gps = _GpsState.locating;
      _gpsError = '';
    });
    try {
      if (kIsWeb) {
        if (!await askForWebLocation(context)) throw const PermissionDeniedException('denied');
      } else {
        if (!await Geolocator.isLocationServiceEnabled()) {
          throw const LocationServiceDisabledException();
        }
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
          throw const PermissionDeniedException('denied');
        }
      }
      final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high)
          .timeout(const Duration(seconds: 20));
      String line = '';
      try {
        final marks = await placemarkFromCoordinates(pos.latitude, pos.longitude);
        if (marks.isNotEmpty) line = _addressLine(marks.first);
      } catch (_) {}
      if (line.isEmpty) {
        line = 'Near ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
      }
      if (!mounted) return;
      setState(() {
        _position = pos;
        _gpsAddress = line;
        _gps = _GpsState.found;
        _choice ??= 'gps';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _gps = _GpsState.failed;
        _gpsError = e is LocationServiceDisabledException
            ? 'Location is turned off. Turn it on, then tap Try again.'
            : e is PermissionDeniedException
                ? "We can't see your location. Allow location for Reperi, or pick a saved place below."
                : "Couldn't find your location. Try again, or pick a saved place below.";
        if (_choice == 'gps') _choice = null;
      });
      if (kIsWeb && e is PermissionDeniedException) await showWebLocationBlockedHelp(context);
    }
  }

  static String _addressLine(Placemark p) {
    final parts = <String>[];
    void add(String? s) {
      final t = (s ?? '').trim();
      if (t.isNotEmpty && !parts.contains(t)) parts.add(t);
    }

    add(p.name);
    add(p.street);
    add(p.subLocality);
    add(p.locality);
    final pin = (p.postalCode ?? '').trim();
    final line = parts.where((s) => s != pin).join(', ');
    return pin.isEmpty ? line : '$line $pin';
  }

  Future<void> _addNew() async {
    final known = _saved.map((a) => '${a['id']}').join(',');
    await Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 320),
        reverseTransitionDuration: const Duration(milliseconds: 260),
        pageBuilder: (_, __, ___) => const AddressManagementScreen(returnAfterSave: true),
        transitionsBuilder: (_, a, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.04), end: Offset.zero)
                .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      ),
    );
    if (mounted) await _loadSaved(selectNewest: known);
  }

  Map<String, dynamic>? get _result {
    final landmark = _landmark.text.trim();
    if (_choice == 'gps' && _position != null) {
      return {
        'source': 'gps',
        'name': 'Your current location',
        'address': _gpsAddress,
        'latitude': _position!.latitude,
        'longitude': _position!.longitude,
        'accuracy_m': _position!.accuracy.round(),
        if (landmark.isNotEmpty) 'landmark': landmark,
      };
    }
    for (final a in _saved) {
      if ('${a['id']}' == _choice) {
        return {
          'source': 'saved',
          'address_id': '${a['id']}',
          'name': (a['name'] ?? 'Saved place').toString(),
          'address': (a['address'] ?? '').toString(),
          'latitude': a['latitude'],
          'longitude': a['longitude'],
          if (landmark.isNotEmpty) 'landmark': landmark,
        };
      }
    }
    return null;
  }

  void _pick(String id) {
    HapticFeedback.selectionClick();
    setState(() => _choice = id);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final ready = _result != null;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 600, maxHeight: MediaQuery.of(context).size.height * 0.9),
          child: Container(
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      margin: const EdgeInsets.only(top: 10, bottom: 6),
                      width: 42,
                      height: 5,
                      decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                      physics: const BouncingScrollPhysics(),
                      children: [
                        Text(widget.title,
                            style: TextStyle(color: AppColors.txt, fontSize: 22, fontWeight: FontWeight.w900, height: 1.2)),
                        const SizedBox(height: 4),
                        Text(widget.subtitle, style: TextStyle(color: AppColors.mut, fontSize: 14)),
                        const SizedBox(height: 16),
                        _OptionCard(
                          selected: _choice == 'gps',
                          onTap: _gps == _GpsState.found ? () => _pick('gps') : null,
                          child: _gpsBody(),
                        ),
                        const SizedBox(height: 18),
                        Text('SAVED PLACES',
                            style: TextStyle(color: AppColors.mut, fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                        const SizedBox(height: 4),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: _savedLoading
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                  child: Text('Loading your places…', style: TextStyle(color: AppColors.mut, fontSize: 13)),
                                )
                              : Column(
                                  children: [
                                    for (var i = 0; i < _saved.length; i++)
                                      _Appear(
                                        index: i,
                                        child: Padding(
                                          padding: const EdgeInsets.only(top: 8),
                                          child: _OptionCard(
                                            selected: _choice == '${_saved[i]['id']}',
                                            onTap: () => _pick('${_saved[i]['id']}'),
                                            child: _SavedRow(address: _saved[i], selected: _choice == '${_saved[i]['id']}'),
                                          ),
                                        ),
                                      ),
                                    if (_saved.isEmpty)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 10),
                                        child: Text('No saved places yet.', style: TextStyle(color: AppColors.mut, fontSize: 13)),
                                      ),
                                  ],
                                ),
                        ),
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: _addNew,
                            style: TextButton.styleFrom(foregroundColor: _gold, padding: const EdgeInsets.symmetric(vertical: 10)),
                            icon: const Icon(Icons.add_rounded, size: 20),
                            label: const Text('Somewhere else', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _landmark,
                          maxLength: 120,
                          textCapitalization: TextCapitalization.sentences,
                          style: TextStyle(color: AppColors.txt, fontSize: 14.5),
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: 'Landmark (optional) — e.g. opposite Shell pump',
                            hintStyle: TextStyle(color: AppColors.mut, fontSize: 14),
                            prefixIcon: Icon(Icons.flag_outlined, color: AppColors.mut, size: 20),
                            filled: true,
                            fillColor: AppColors.surfaceSunken,
                            contentPadding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: const BorderSide(color: _gold, width: 1.4),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 220),
                      opacity: ready ? 1 : 0.45,
                      child: SizedBox(
                        height: 56,
                        child: ElevatedButton(
                          onPressed: ready
                              ? () {
                                  HapticFeedback.mediumImpact();
                                  Navigator.pop(context, _result);
                                }
                              : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _gold,
                            disabledBackgroundColor: _gold,
                            foregroundColor: AppColors.onAccentDark,
                            disabledForegroundColor: AppColors.onAccentDark,
                            elevation: 0,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                          ),
                          child: Text(ready ? widget.confirmLabel : 'Pick where your vehicle is',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _gpsBody() {
    final selected = _choice == 'gps';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Radio(selected: selected),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.my_location_rounded, color: _gold, size: 18),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text('Use my current location',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: AppColors.txt, fontSize: 15.5, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SizeTransition(sizeFactor: a, axisAlignment: -1, child: child),
                ),
                child: switch (_gps) {
                  _GpsState.locating => Row(
                      key: const ValueKey('locating'),
                      children: [
                        _PulseDot(controller: _pulse),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text('Finding where you are…', style: TextStyle(color: AppColors.mut, fontSize: 13.5)),
                        ),
                      ],
                    ),
                  _GpsState.found => Column(
                      key: const ValueKey('found'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_gpsAddress, style: TextStyle(color: AppColors.txt, fontSize: 13.5, height: 1.4)),
                        const SizedBox(height: 3),
                        Text(
                          (_position?.accuracy ?? 0) > 0
                              ? 'Accurate to ${_position!.accuracy.round()} m · just now'
                              : 'Updated just now',
                          style: TextStyle(color: AppColors.mut, fontSize: 12),
                        ),
                      ],
                    ),
                  _GpsState.failed => Column(
                      key: const ValueKey('failed'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_gpsError, style: TextStyle(color: AppColors.mut, fontSize: 13, height: 1.4)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: _locate,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _gold,
                                side: const BorderSide(color: _gold),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              child: const Text('Try again', style: TextStyle(fontWeight: FontWeight.w800)),
                            ),
                            if (!kIsWeb)
                              TextButton(
                                onPressed: () => Geolocator.openAppSettings(),
                                style: TextButton.styleFrom(foregroundColor: AppColors.mut),
                                child: const Text('Open settings'),
                              ),
                          ],
                        ),
                      ],
                    ),
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A choice card: gold border + soft gold wash when selected, eased.
class _OptionCard extends StatelessWidget {
  const _OptionCard({required this.selected, required this.child, this.onTap});

  final bool selected;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: onTap != null,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? _gold.withOpacity(0.10) : AppColors.surfaceSunken,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? _gold : AppColors.line, width: selected ? 1.6 : 1),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _SavedRow extends StatelessWidget {
  const _SavedRow({required this.address, required this.selected});

  final Map<String, dynamic> address;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final name = (address['name'] ?? 'Saved place').toString();
    final n = name.toLowerCase();
    final icon = n.contains('home') || n.contains('house')
        ? Icons.home_rounded
        : (n.contains('work') || n.contains('office') ? Icons.work_rounded : Icons.place_rounded);
    return Row(
      children: [
        _Radio(selected: selected),
        const SizedBox(width: 12),
        Icon(icon, color: selected ? _gold : AppColors.mut, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.txt, fontSize: 15, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text((address['address'] ?? '').toString(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.mut, fontSize: 12.5, height: 1.35)),
            ],
          ),
        ),
      ],
    );
  }
}

class _Radio extends StatelessWidget {
  const _Radio({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: 20,
      height: 20,
      margin: const EdgeInsets.only(top: 1),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: selected ? _gold : AppColors.mut, width: 2),
      ),
      child: Center(
        child: AnimatedScale(
          scale: selected ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutBack,
          child: Container(width: 9, height: 9, decoration: const BoxDecoration(color: _gold, shape: BoxShape.circle)),
        ),
      ),
    );
  }
}

class _PulseDot extends StatelessWidget {
  const _PulseDot({required this.controller});

  final AnimationController controller;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 22,
      height: 22,
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final t = Curves.easeOut.transform(controller.value);
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 8 + 14 * t,
                height: 8 + 14 * t,
                decoration: BoxDecoration(shape: BoxShape.circle, color: _gold.withOpacity(0.35 * (1 - t))),
              ),
              Container(width: 9, height: 9, decoration: const BoxDecoration(shape: BoxShape.circle, color: _gold)),
            ],
          );
        },
      ),
    );
  }
}

/// Saved places fade and rise in one after another.
class _Appear extends StatelessWidget {
  const _Appear({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final delay = 50 * index;
    final total = 300 + delay;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(delay / total, 1, curve: Curves.easeOutCubic),
      builder: (context, t, child) =>
          Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 8 * (1 - t)), child: child)),
      child: child,
    );
  }
}
