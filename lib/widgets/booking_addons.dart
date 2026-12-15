import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/booking_api.dart';
import '../services/payment_service.dart';
import '../services/payment_service_factory.dart';
import '../theme/app_colors.dart';
import '../services/contact_settings.dart';

/// Add-ons the garage / washer asked for on one booking, shown inside that
/// booking's tile on the vehicle dashboard:
///  • Waiting (Requested) → a card with every add-on: Reject or Pay ₹X each,
///    plus "Pay all" when 2 or more are waiting. Paying asks: online now, or
///    at delivery (cash / UPI when the vehicle is returned).
///  • Pay at delivery (Approved + payment_method 'cod') → listed with the
///    amount to pay, and "Pay online now instead".
///  • Paid / Free → listed as sub-orders under the booking.
///  • Rejected    → a small "you rejected" line.
/// Shows nothing when there are no add-ons (or for roadside bookings).
class BookingAddons extends StatefulWidget {
  const BookingAddons({super.key, required this.booking});

  final Map<String, dynamic> booking;

  @override
  State<BookingAddons> createState() => _BookingAddonsState();
}

class _BookingAddonsState extends State<BookingAddons> {
  List<Map<String, dynamic>> _addons = const [];

  bool get _isRoadside =>
      (widget.booking['package_name'] ?? '').toString().toLowerCase().startsWith('roadside assistance');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant BookingAddons oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The dashboard re-fetches bookings on refresh → new map → reload.
    if (oldWidget.booking['id'] != widget.booking['id']) _addons = const [];
    if (!identical(oldWidget.booking, widget.booking)) _load();
  }

  Future<void> _load() async {
    final id = widget.booking['id'];
    if (id == null || _isRoadside) return;
    try {
      final rows = await Supabase.instance.client
          .from('addon_services')
          .select()
          .eq('booking_id', id)
          .neq('status', 'Cancelled')
          .order('created_at', ascending: true);
      if (!mounted) return;
      setState(() => _addons = List<Map<String, dynamic>>.from(rows as List));
    } catch (e) {
      // Table not created yet / offline — just show nothing.
      debugPrint('addon_services load failed: $e');
    }
  }

  Future<void> _review(
    List<Map<String, dynamic>> addons, {
    bool reject = false,
    bool allowCod = true,
  }) async {
    if (addons.isEmpty) return;
    HapticFeedback.selectionClick();
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => AddonReviewDialog(addons: addons, startWithReject: reject, allowCod: allowCod),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_isRoadside || _addons.isEmpty) return const SizedBox.shrink();

    final waiting = _addons.where(isAddonWaiting).toList();
    final atDelivery = _addons.where(isAddonPayAtDelivery).toList();
    // Paid add-ons and ₹0 ones the team did for free.
    final paid = _addons.where((a) => a['status'] == 'Paid' || a['status'] == 'Free').toList();
    final rejected = _addons.where((a) => a['status'] == 'Rejected').toList();

    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (waiting.isNotEmpty) ...[
            _WaitingCard(
              addons: waiting,
              onPay: (a) => _review([a]),
              onReject: (a) => _review([a], reject: true),
              onPayAll: waiting.length > 1 ? () => _review(waiting) : null,
            ),
            const SizedBox(height: 10),
          ],
          if (atDelivery.isNotEmpty) ...[
            _PayAtDeliveryCard(
              addons: atDelivery,
              onPayOnline: () => _review(atDelivery, allowCod: false),
            ),
            const SizedBox(height: 10),
          ],
          if (paid.isNotEmpty) _SubOrders(addons: paid),
          for (final a in rejected)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.block_rounded, size: 15, color: AppColors.mut),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Add-on rejected: ${a['package_name'] ?? ''} (${_price(a)})',
                      style: TextStyle(color: AppColors.mut, fontSize: 12.5, height: 1.3),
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

// ── Status helpers ───────────────────────────────────────────────────────

bool _isCod(Map<String, dynamic> a) => (a['payment_method'] ?? '').toString() == 'cod';

/// Waiting for the customer to approve and choose how to pay.
bool isAddonWaiting(Map<String, dynamic> a) =>
    a['status'] == 'Requested' || (a['status'] == 'Approved' && !_isCod(a));

/// Approved, to be paid by cash / UPI when the vehicle is returned.
bool isAddonPayAtDelivery(Map<String, dynamic> a) => a['status'] == 'Approved' && _isCod(a);

int _amount(Map<String, dynamic> a) {
  final p = a['price'];
  if (p is num) return p.round();
  return num.tryParse('${p ?? ''}')?.round() ?? 0;
}

String _price(Map<String, dynamic> a) {
  if (a['status'] == 'Free' || _amount(a) == 0) return 'FREE';
  final p = (a['package_price'] ?? '').toString();
  if (p.isNotEmpty) return p;
  return _rupees(_amount(a));
}

/// ₹1,23,456 — Indian digit grouping.
String _rupees(int amount) {
  final digits = amount.abs().toString();
  String grouped;
  if (digits.length <= 3) {
    grouped = digits;
  } else {
    final last3 = digits.substring(digits.length - 3);
    var rest = digits.substring(0, digits.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    grouped = '${parts.join(',')},$last3';
  }
  return '${amount < 0 ? '-' : ''}₹$grouped';
}

String _whoOf(List<Map<String, dynamic>> addons) =>
    addons.isNotEmpty && addons.every((a) => a['washer_id'] != null) ? 'washer' : 'garage';

const Color _kBlue = Color(0xFF1E5EFF);
const Color _kBlueDark = Color(0xFF123A9E);
const Color _kYellow = Color(0xFFFFD23F);
const Color _kGreen = Color(0xFF1FAA59);
const Color _kRed = Color(0xFFE5484D);
const Color _kGold = Color(0xFFD4A017);

// ── Waiting add-ons: Reject / Pay each, or Pay all ─────────────────────────

class _WaitingCard extends StatefulWidget {
  const _WaitingCard({
    required this.addons,
    required this.onPay,
    required this.onReject,
    required this.onPayAll,
  });

  final List<Map<String, dynamic>> addons;
  final ValueChanged<Map<String, dynamic>> onPay;
  final ValueChanged<Map<String, dynamic>> onReject;
  final VoidCallback? onPayAll;

  @override
  State<_WaitingCard> createState() => _WaitingCardState();
}

class _WaitingCardState extends State<_WaitingCard> with SingleTickerProviderStateMixin {
  late final AnimationController _glow =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final addons = widget.addons;
    final count = addons.length;
    final total = addons.fold<int>(0, (sum, a) => sum + _amount(a));
    final who = _whoOf(addons);

    return AnimatedBuilder(
      animation: _glow,
      builder: (_, child) => Container(
        decoration: BoxDecoration(
          color: AppColors.surfaceRaised,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _kBlue.withOpacity(0.55 + 0.35 * _glow.value), width: 1.6),
          boxShadow: [
            BoxShadow(color: _kBlue.withOpacity(0.10 + 0.14 * _glow.value), blurRadius: 10 + 8 * _glow.value),
          ],
        ),
        child: child,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header strip
          Container(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [_kBlue, _kBlueDark]),
              borderRadius: BorderRadius.vertical(top: Radius.circular(16.4)),
            ),
            child: Row(
              children: [
                const Icon(Icons.add_task_rounded, color: _kYellow, size: 19),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    count == 1 ? 'ADD-ON FROM YOUR ${who.toUpperCase()}' : '$count ADD-ONS FROM YOUR ${who.toUpperCase()}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _kYellow,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Waiting for you',
                  style: TextStyle(color: Colors.white.withOpacity(0.8), fontSize: 11.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (int i = 0; i < count; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  _WaitingRow(
                    addon: addons[i],
                    onOpen: () => widget.onPay(addons[i]),
                    onPay: () => widget.onPay(addons[i]),
                    onReject: () => widget.onReject(addons[i]),
                  ),
                ],
                if (widget.onPayAll != null) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: _kYellow,
                        foregroundColor: _kBlueDark,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: widget.onPayAll,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Pay all $count add-ons · ${_rupees(total)}',
                          maxLines: 1,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WaitingRow extends StatelessWidget {
  const _WaitingRow({
    required this.addon,
    required this.onOpen,
    required this.onPay,
    required this.onReject,
  });

  final Map<String, dynamic> addon;
  final VoidCallback onOpen;
  final VoidCallback onPay;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final a = addon;
    final description = (a['description'] ?? '').toString().trim();
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onOpen,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (a['package_name'] ?? 'Extra work').toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: AppColors.txt, fontSize: 14.5, fontWeight: FontWeight.w800, height: 1.25),
                      ),
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: AppColors.mut, fontSize: 12.5, height: 1.3),
                        ),
                      ],
                      if ((a['image_path'] ?? '').toString().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(Icons.photo_outlined, size: 14, color: AppColors.mut),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                'Photo attached · tap to see',
                                style: TextStyle(color: AppColors.mut, fontSize: 11.5, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  _price(a),
                  style: const TextStyle(color: _kGold, fontSize: 16, fontWeight: FontWeight.w900),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 42,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kRed,
                      side: BorderSide(color: _kRed.withOpacity(0.7)),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: onReject,
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Reject', maxLines: 1, style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: SizedBox(
                  height: 42,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _kBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: onPay,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Pay ${_price(a)}',
                        maxLines: 1,
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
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

// ── Approved, pay at delivery ──────────────────────────────────────────────

class _PayAtDeliveryCard extends StatelessWidget {
  const _PayAtDeliveryCard({required this.addons, required this.onPayOnline});

  final List<Map<String, dynamic>> addons;
  final VoidCallback onPayOnline;

  @override
  Widget build(BuildContext context) {
    final total = addons.fold<int>(0, (sum, a) => sum + _amount(a));
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kGold.withOpacity(0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.payments_outlined, size: 16, color: _kGold),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'APPROVED · PAY AT DELIVERY',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.mut, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.9),
                ),
              ),
            ],
          ),
          for (final a in addons) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    (a['package_name'] ?? 'Add-on').toString(),
                    style: TextStyle(color: AppColors.txt, fontSize: 13.5, fontWeight: FontWeight.w700, height: 1.3),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _price(a),
                  style: const TextStyle(color: _kGold, fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text(
            addons.length == 1
                ? 'Pay by cash or UPI when your vehicle is returned.'
                : 'Pay ${_rupees(total)} by cash or UPI when your vehicle is returned.',
            style: TextStyle(color: AppColors.mut, fontSize: 12.5, height: 1.35),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onPayOnline,
              style: TextButton.styleFrom(
                foregroundColor: _kBlue,
                padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 6),
              ),
              icon: const Icon(Icons.credit_card_rounded, size: 18),
              label: const Text('Pay online now instead', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Paid add-ons as sub-orders of the booking.
class _SubOrders extends StatelessWidget {
  const _SubOrders({required this.addons});

  final List<Map<String, dynamic>> addons;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'ADD-ONS (SUB-ORDERS)',
            style: TextStyle(color: AppColors.mut, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.9),
          ),
          for (final a in addons) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(Icons.subdirectory_arrow_right_rounded, size: 16, color: AppColors.mut),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    (a['package_name'] ?? 'Add-on').toString(),
                    style: TextStyle(color: AppColors.txt, fontSize: 13.5, fontWeight: FontWeight.w700, height: 1.3),
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _price(a),
                      style: const TextStyle(color: _kGold, fontSize: 13.5, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 3),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: _kGreen.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        a['status'] == 'Free' ? 'FREE' : 'PAID',
                        style: const TextStyle(color: _kGreen, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 0.8),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ── Popup: approve (pay online / at delivery) or reject ────────────────────

enum _View { review, paying, savingCod, reject, rejecting, paid, cod, rejected }

/// One add-on (with its photo, description and Reject) or several ("Pay
/// all"). The customer picks how to pay: online now (one Razorpay checkout
/// for the total) or at delivery. [allowCod] is false when the add-ons are
/// already "pay at delivery" and the customer chose to pay online instead.
class AddonReviewDialog extends StatefulWidget {
  const AddonReviewDialog({
    super.key,
    required this.addons,
    this.startWithReject = false,
    this.allowCod = true,
  });

  final List<Map<String, dynamic>> addons;
  final bool startWithReject;
  final bool allowCod;

  static String get kSupportPhone => ContactSettings.phone;

  @override
  State<AddonReviewDialog> createState() => _AddonReviewDialogState();
}

class _AddonReviewDialogState extends State<AddonReviewDialog> {
  late _View _view = widget.startWithReject && _single ? _View.reject : _View.review;
  String? _error;
  String? _imageUrl;
  String? _intentId;
  final _reason = TextEditingController();

  List<Map<String, dynamic>> get _list => widget.addons;
  bool get _single => widget.addons.length == 1;
  Map<String, dynamic> get a => widget.addons.first;
  List<String> get _ids => [for (final x in _list) x['id'].toString()];
  int get _total => _list.fold<int>(0, (sum, x) => sum + _amount(x));
  String get _totalText => _single ? _price(a) : _rupees(_total);

  /// Added by the washer (doorstep wash) or by the garage.
  String get _who => _whoOf(_list);

  String get _what => _single ? (a['package_name'] ?? 'The add-on').toString() : '${_list.length} add-ons';

  @override
  void initState() {
    super.initState();
    if (_single) _loadImage();
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _loadImage() async {
    final stored = (a['image_path'] ?? '').toString();
    if (stored.isEmpty) return;
    final path = stored.contains('/booking-images/') ? stored.split('/booking-images/').last : stored;
    try {
      final url = await Supabase.instance.client.storage.from('booking-images').createSignedUrl(path, 3600);
      if (mounted) setState(() => _imageUrl = url);
    } catch (_) {}
  }

  // ── Pay online now ──
  Future<void> _payOnline() async {
    setState(() {
      _view = _View.paying;
      _error = null;
    });

    final CreateResult created;
    try {
      created = await BookingApi.addonCreate(_ids);
    } catch (e) {
      _back(e is BookingApiException ? e.message : 'Couldn\'t start the payment. Please try again.');
      return;
    }
    _intentId = created.intentId;
    if (created.orderId == null || created.keyId == null || created.amountPaise == null) {
      _back('Couldn\'t start the payment. Please try again.');
      return;
    }

    final user = Supabase.instance.client.auth.currentUser;
    final PaymentResult result;
    try {
      result = await getPaymentService().openCheckout(
        orderId: created.orderId!,
        keyId: created.keyId!,
        amountInPaise: created.amountPaise!,
        name: (user?.userMetadata?['full_name'] ?? user?.userMetadata?['name'] ?? 'Reperi').toString(),
        email: user?.email ?? '',
        contact: ((user?.phone ?? '').isNotEmpty ? user!.phone! : (user?.userMetadata?['phone'] ?? '')).toString(),
      );
    } catch (_) {
      _back('Couldn\'t open the payment. Please try again.');
      return;
    }

    if (!result.success) {
      _back(result.errorMessage ?? 'Payment cancelled.');
      return;
    }

    if (result.orderId != null && result.paymentId != null && result.signature != null) {
      try {
        final r = await BookingApi.confirm(
          orderId: result.orderId!,
          paymentId: result.paymentId!,
          signature: result.signature!,
        );
        if (r.booked) {
          _done(_View.paid);
          return;
        }
      } catch (_) {}
    }
    // Paid — wait for the server (webhook / retry) to record it.
    final intentId = _intentId;
    if (intentId != null) {
      for (var i = 0; i < 6; i++) {
        try {
          if ((await BookingApi.status(intentId)).booked) {
            _done(_View.paid);
            return;
          }
        } catch (_) {}
        await Future.delayed(const Duration(seconds: 2));
      }
    }
    if (!mounted) return;
    setState(() {
      _view = _View.paid;
      _error = 'Payment received. It may take a minute to show as paid — you won\'t be charged twice.';
    });
  }

  // ── Pay at delivery ──
  Future<void> _payAtDelivery() async {
    setState(() {
      _view = _View.savingCod;
      _error = null;
    });
    try {
      await BookingApi.addonCod(_ids);
    } catch (e) {
      _back(e is BookingApiException ? e.message : 'Couldn\'t save that. Please try again.');
      return;
    }
    _done(_View.cod);
  }

  void _done(_View view) {
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _view = view;
      _error = null;
    });
  }

  void _back(String message) {
    if (!mounted) return;
    setState(() {
      _view = _View.review;
      _error = message;
    });
  }

  // ── Reject (one add-on at a time) ──
  Future<void> _reject({required bool thenCall}) async {
    final typed = _reason.text.trim();
    if (!thenCall && typed.isEmpty) {
      setState(() => _error = 'Tell the $_who why, or choose "Reject & call".');
      return;
    }
    setState(() {
      _view = _View.rejecting;
      _error = null;
    });
    try {
      await Supabase.instance.client.rpc('customer_reject_addon', params: {
        'p_id': a['id'].toString(),
        'p_reason': typed.isNotEmpty ? typed : 'Customer wants to discuss on a call',
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _view = _View.reject;
        _error = 'Couldn\'t send that. Please try again.';
      });
      return;
    }
    if (!mounted) return;
    setState(() => _view = _View.rejected);
    if (thenCall) _call();
  }

  Future<void> _call() async {
    final uri = Uri.parse('tel:${AddonReviewDialog.kSupportPhone}');
    try {
      if (!await launchUrl(uri)) throw 'no dialer';
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Call us on ${AddonReviewDialog.kSupportPhone}')),
      );
    }
  }

  // ── UI ──
  @override
  Widget build(BuildContext context) {
    final busy = _view == _View.paying || _view == _View.savingCod || _view == _View.rejecting;
    return PopScope(
      canPop: !busy,
      child: Dialog(
        backgroundColor: AppColors.surfaceRaised,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _content(busy),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(bool busy) {
    switch (_view) {
      case _View.paid:
        return _result(
          icon: Icons.check_circle_rounded,
          color: _kGreen,
          title: 'Approved & paid',
          body: _error ??
              'Thanks! $_what ${_single ? 'is' : 'are'} added to your booking. The $_who has been told to go ahead.',
        );
      case _View.cod:
        return _result(
          icon: Icons.verified_rounded,
          color: _kGreen,
          title: 'Approved · pay at delivery',
          body: 'The $_who has been told to go ahead. Pay $_totalText by cash or UPI when your vehicle is returned.',
        );
      case _View.rejected:
        return _result(
          icon: Icons.info_rounded,
          color: AppColors.mut,
          title: 'Add-on rejected',
          body: 'We\'ve told the $_who. Nothing was charged.',
        );
      default:
        break;
    }

    return [
      // Header
      Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: _kBlue, borderRadius: BorderRadius.circular(20)),
            child: Text(
              _single ? 'ADD-ON' : '${_list.length} ADD-ONS',
              style: const TextStyle(color: _kYellow, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 0.8),
            ),
          ),
          const Spacer(),
          if (!busy)
            IconButton(
              tooltip: 'Close',
              visualDensity: VisualDensity.compact,
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.close_rounded, color: AppColors.mut),
            ),
        ],
      ),
      const SizedBox(height: 10),
      if (_single) ..._singleDetails() else ..._bundleDetails(),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(_error!, style: const TextStyle(color: _kRed, fontSize: 13, height: 1.35)),
      ],
      const SizedBox(height: 16),
      if (_view == _View.reject || _view == _View.rejecting) ..._rejectForm() else ..._payButtons(),
    ];
  }

  List<Widget> _singleDetails() {
    return [
      if ((a['image_path'] ?? '').toString().isNotEmpty) ...[
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: _imageUrl == null
                ? Container(
                    color: AppColors.photoPlaceholder,
                    alignment: Alignment.center,
                    child: const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : Image.network(
                    _imageUrl!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      color: AppColors.photoPlaceholder,
                      alignment: Alignment.center,
                      child: Icon(Icons.broken_image_outlined, color: AppColors.mut),
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 14),
      ],
      Text(
        (a['package_name'] ?? 'Extra work').toString(),
        style: TextStyle(color: AppColors.txt, fontSize: 18, fontWeight: FontWeight.w800, height: 1.25),
      ),
      if ((a['description'] ?? '').toString().trim().isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          a['description'].toString(),
          style: TextStyle(color: AppColors.txt.withOpacity(0.8), fontSize: 14, height: 1.4),
        ),
      ],
      const SizedBox(height: 14),
      _priceBox('Price set by the $_who', _price(a)),
    ];
  }

  List<Widget> _bundleDetails() {
    return [
      Text(
        'Approve all ${_list.length} add-ons',
        style: TextStyle(color: AppColors.txt, fontSize: 18, fontWeight: FontWeight.w800, height: 1.25),
      ),
      const SizedBox(height: 12),
      for (final x in _list)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(Icons.check_rounded, size: 16, color: AppColors.mut),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  (x['package_name'] ?? 'Add-on').toString(),
                  style: TextStyle(color: AppColors.txt, fontSize: 14, fontWeight: FontWeight.w700, height: 1.3),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _price(x),
                style: TextStyle(color: AppColors.txt, fontSize: 14, fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
      const SizedBox(height: 4),
      _priceBox('Total', _rupees(_total)),
    ];
  }

  Widget _priceBox(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: AppColors.mut, fontSize: 13))),
          const SizedBox(width: 8),
          Text(value, style: const TextStyle(color: _kGold, fontSize: 20, fontWeight: FontWeight.w900)),
        ],
      ),
    );
  }

  List<Widget> _payButtons() {
    final paying = _view == _View.paying;
    final savingCod = _view == _View.savingCod;
    final busy = paying || savingCod;
    return [
      Text(
        'How would you like to pay?',
        style: TextStyle(color: AppColors.txt, fontSize: 14.5, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 10),
      SizedBox(
        height: 52,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: _kGreen,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: busy ? null : _payOnline,
          icon: paying
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
              : const Icon(Icons.credit_card_rounded, size: 20),
          label: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'PAY ONLINE NOW · $_totalText',
              maxLines: 1,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 0.3),
            ),
          ),
        ),
      ),
      if (widget.allowCod) ...[
        const SizedBox(height: 10),
        SizedBox(
          height: 52,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.txt,
              side: BorderSide(color: AppColors.txt.withOpacity(0.55), width: 1.4),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: busy ? null : _payAtDelivery,
            icon: savingCod
                ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.txt))
                : const Icon(Icons.payments_outlined, size: 20),
            label: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'PAY AT DELIVERY · CASH OR UPI',
                maxLines: 1,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 0.3),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Pay at delivery approves the work now. You pay when your vehicle is returned.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.mut, fontSize: 12, height: 1.35),
        ),
      ],
      if (_single) ...[
        const SizedBox(height: 6),
        TextButton(
          onPressed: busy
              ? null
              : () => setState(() {
                    _view = _View.reject;
                    _error = null;
                  }),
          style: TextButton.styleFrom(foregroundColor: _kRed),
          child: const Text('Reject this add-on', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    ];
  }

  List<Widget> _rejectForm() {
    final sending = _view == _View.rejecting;
    return [
      Text('Why don\'t you want this?', style: TextStyle(color: AppColors.txt, fontSize: 14, fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      TextField(
        controller: _reason,
        enabled: !sending,
        minLines: 2,
        maxLines: 4,
        maxLength: 300,
        textCapitalization: TextCapitalization.sentences,
        style: TextStyle(color: AppColors.txt, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'e.g. Too expensive, I\'ll get it done later',
          hintStyle: TextStyle(color: AppColors.mut, fontSize: 13.5),
          filled: true,
          fillColor: AppColors.surfaceSunken,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppColors.line)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppColors.line)),
        ),
      ),
      const SizedBox(height: 6),
      SizedBox(
        height: 50,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: _kRed,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: sending ? null : () => _reject(thenCall: false),
          child: sending
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'SEND REJECTION TO ${_who.toUpperCase()}',
                    maxLines: 1,
                    style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.4),
                  ),
                ),
        ),
      ),
      const SizedBox(height: 10),
      SizedBox(
        height: 48,
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: _kGreen,
            side: const BorderSide(color: _kGreen),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: sending ? null : () => _reject(thenCall: true),
          icon: const Icon(Icons.call_rounded, size: 18),
          label: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('REJECT & CALL US', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.4)),
          ),
        ),
      ),
      const SizedBox(height: 4),
      TextButton(
        onPressed: sending
            ? null
            : () => setState(() {
                  _view = _View.review;
                  _error = null;
                }),
        child: Text('Back', style: TextStyle(color: AppColors.mut)),
      ),
    ];
  }

  List<Widget> _result({required IconData icon, required Color color, required String title, required String body}) {
    return [
      const SizedBox(height: 6),
      Icon(icon, color: color, size: 56),
      const SizedBox(height: 12),
      Text(
        title,
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.txt, fontSize: 19, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      Text(
        body,
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.txt.withOpacity(0.8), fontSize: 14, height: 1.4),
      ),
      const SizedBox(height: 18),
      SizedBox(
        height: 48,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: AppColors.onAccentDark,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('DONE', style: TextStyle(fontWeight: FontWeight.w900)),
        ),
      ),
    ];
  }
}
