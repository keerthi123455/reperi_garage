import 'package:supabase_flutter/supabase_flutter.dart';

/// Client for the `booking-api` Edge Function — the server prices every
/// booking from the `services` table, creates the Razorpay order for that
/// exact amount, and after payment creates the booking and assigns the
/// garage / delivery partner / washer. The app never sends a price.
class BookingApi {
  BookingApi._();

  static Future<Map<String, dynamic>> _call(Map<String, dynamic> body) async {
    try {
      final res = await Supabase.instance.client.functions
          .invoke('booking-api', body: body)
          .timeout(const Duration(seconds: 30));
      final data = res.data;
      if (data is Map) return Map<String, dynamic>.from(data);
      throw const BookingApiException('unexpected', 'Unexpected response from the server.');
    } on FunctionException catch (e) {
      final details = e.details;
      if (details is Map) {
        throw BookingApiException(
          (details['error'] ?? 'error').toString(),
          (details['message'] ?? 'Something went wrong. Please try again.').toString(),
          status: e.status,
          intentId: details['intent_id']?.toString(),
          paymentId: details['payment_id']?.toString(),
        );
      }
      throw BookingApiException('error', 'Something went wrong. Please try again.', status: e.status);
    }
  }

  /// Price breakdown for [items] (service keys) — what the payment screen shows.
  ///
  /// [coupon]: a code typed by the customer. An invalid one throws a
  /// [BookingApiException] whose [BookingApiException.isCouponError] is true.
  static Future<BookingQuote> quote({
    required List<String> items,
    bool pickupDrop = false,
    String? fleetRequestId,
    String? coupon,
  }) async {
    final data = await _call({
      'action': 'quote',
      if (fleetRequestId != null) 'fleet_request_id': fleetRequestId else 'items': items,
      'pickup_drop': pickupDrop,
      if (coupon != null && coupon.isNotEmpty) 'coupon': coupon,
    });
    return BookingQuote.fromJson(data);
  }

  /// Starts a checkout. Online: returns the Razorpay order to open.
  /// Cash: the booking is created immediately ([CreateResult.booked]).
  static Future<CreateResult> create({
    required List<String> items,
    required bool cash,
    bool pickupDrop = false,
    String vehicleId = '',
    Map<String, dynamic> options = const {},
    String? fleetRequestId,
    String? coupon,
  }) async {
    final data = await _call({
      'action': 'create',
      if (fleetRequestId != null) 'fleet_request_id': fleetRequestId else 'items': items,
      'pickup_drop': pickupDrop,
      if (coupon != null && coupon.isNotEmpty) 'coupon': coupon,
      'payment_method': cash ? 'cod' : 'online',
      if (vehicleId.isNotEmpty) 'vehicle_id': vehicleId,
      'options': options,
    });
    return CreateResult.fromJson(data);
  }

  /// After Razorpay checkout succeeds: verifies the payment and creates the
  /// booking. Safe to call again with the same values if it fails — the
  /// customer is never charged twice.
  static Future<BookingResult> confirm({
    required String orderId,
    required String paymentId,
    required String signature,
  }) async {
    final data = await _call({
      'action': 'confirm',
      'razorpay_order_id': orderId,
      'razorpay_payment_id': paymentId,
      'razorpay_signature': signature,
    });
    return BookingResult.fromJson(data);
  }

  /// Approves one or more add-ons of a booking and returns ONE Razorpay
  /// order for their total (the server reads each price the garage / washer
  /// set from `addon_services`; the app never sends a price).
  static Future<CreateResult> addonCreate(List<String> addonIds) async {
    final data = await _call({
      'action': 'addon_create',
      'addon_ids': addonIds,
      'addon_id': addonIds.first, // read by an older server
    });
    return CreateResult.fromJson(data);
  }

  /// Approves add-ons as "pay at delivery": the team goes ahead, and the
  /// customer pays by cash / UPI when the vehicle is returned.
  static Future<void> addonCod(List<String> addonIds) async {
    await _call({'action': 'addon_cod', 'addon_ids': addonIds});
  }

  /// Renews a monthly wash plan (last 2 days / last day): returns the
  /// Razorpay order for today's price of the same plan.
  static Future<CreateResult> renewCreate(String subscriptionId) async {
    final data = await _call({'action': 'renew_create', 'subscription_id': subscriptionId});
    return CreateResult.fromJson(data);
  }

  /// Where a checkout stands (and retries a failed save server-side).
  /// Fleet "REQUEST PICKUP": the server creates the request and assigns the
  /// garage and the delivery partner (CRM → Assignment rules).
  static Future<String> fleetPickupCreate({
    required Object? fleetUserId,
    String? companyName,
    String? username,
    required String vehicleModel,
    required String carNumber,
    required String vehiclePhotoPath,
  }) async {
    final j = await _call({
      'action': 'fleet_pickup_create',
      'fleet_user_id': fleetUserId,
      'company_name': companyName,
      'username': username,
      'vehicle_model': vehicleModel,
      'car_number': carNumber,
      'vehicle_photo_url': vehiclePhotoPath,
    });
    return (j['id'] ?? '').toString();
  }

  // ── Yellow Board: Request Quotation ──
  // 1 photo + description required; brand/model optional.
  static Future<String> fleetQuotationCreate({
    required Object? fleetUserId,
    String? companyName,
    String? username,
    String? vehicleBrand,
    String? vehicleModel,
    required String photoPath,
    required String description,
  }) async {
    final j = await _call({
      'action': 'fleet_quotation_create',
      'fleet_user_id': fleetUserId,
      'company_name': companyName,
      'username': username,
      'vehicle_brand': vehicleBrand,
      'vehicle_model': vehicleModel,
      'photo_path': photoPath,
      'description': description,
    });
    return (j['id'] ?? '').toString();
  }

  /// Fleet taps Accept on a priced quotation. CRM then assigns a garage.
  static Future<void> fleetQuotationAccept({
    required String id,
    required Object? fleetUserId,
  }) async {
    await _call({
      'action': 'fleet_quotation_accept',
      'id': id,
      'fleet_user_id': fleetUserId,
    });
  }

  // ── Yellow Board: Request Washing ──
  static Future<String> fleetWashingCreate({
    required Object? fleetUserId,
    String? companyName,
    String? username,
    String? vehicleBrand,
    required String vehicleModel,
    required String carNumber,
    String? vehiclePhotoPath,
  }) async {
    final j = await _call({
      'action': 'fleet_washing_create',
      'fleet_user_id': fleetUserId,
      'company_name': companyName,
      'username': username,
      'vehicle_brand': vehicleBrand,
      'vehicle_model': vehicleModel,
      'car_number': carNumber,
      'vehicle_photo_url': vehiclePhotoPath,
    });
    return (j['id'] ?? '').toString();
  }

  /// Fleet taps "Pay now" → the server opens a Razorpay order.
  static Future<CreateResult> fleetWashingPayStart({
    required String id,
    required Object? fleetUserId,
  }) async {
    final j = await _call({
      'action': 'fleet_washing_pay_start',
      'id': id,
      'fleet_user_id': fleetUserId,
    });
    return CreateResult(
      intentId: '',
      orderId: j['order_id']?.toString(),
      keyId: j['key_id']?.toString(),
      amountPaise: j['amount_paise'] is int
          ? j['amount_paise'] as int
          : int.tryParse('${j['amount_paise']}') ?? 0,
    );
  }

  /// Fleet chooses Cash on Delivery for an add-on bill — the row is
  /// marked `payment_method='cash'`, the status stays 'awaiting_payment'
  /// until the garage/delivery partner records collection in the CRM.
  static Future<void> fleetChooseCod({
    required String id,
    required Object? fleetUserId,
  }) async {
    await _call({
      'action': 'fleet_choose_cod',
      'id': id,
      'fleet_user_id': fleetUserId,
    });
  }

  /// After Razorpay checkout: verify + flip the wash's payment_status to paid.
  static Future<void> fleetWashingPayConfirm({
    required String orderId,
    required String paymentId,
    required String signature,
  }) async {
    await _call({
      'action': 'fleet_washing_pay_confirm',
      'razorpay_order_id': orderId,
      'razorpay_payment_id': paymentId,
      'razorpay_signature': signature,
    });
  }

  static Future<BookingResult> status(String intentId) async {
    final data = await _call({'action': 'status', 'intent_id': intentId});
    return BookingResult.fromJson(data);
  }
}

class BookingApiException implements Exception {
  const BookingApiException(this.code, this.message, {this.status, this.intentId, this.paymentId});

  final String code;
  final String message;
  final int? status;
  final String? intentId;
  final String? paymentId;

  /// The customer has paid but the booking isn't saved yet — retrying is safe.
  bool get paidButNotSaved => code == 'booking_save_failed' && paymentId != null;

  /// The coupon code was rejected (invalid, expired, used up, …).
  bool get isCouponError => code == 'invalid_coupon' || code.startsWith('coupon_');

  @override
  String toString() => message;
}

class QuoteLine {
  const QuoteLine(this.name, this.amount, this.display);
  final String name;
  final int amount;
  final String display;
}

class BookingQuote {
  const BookingQuote({
    required this.lines,
    required this.subtotal,
    required this.pickupMode,
    required this.pickupFee,
    required this.pickupDrop,
    required this.pickupFeeCharged,
    required this.total,
    required this.totalDisplay,
    required this.allowCod,
    required this.bookingName,
    this.couponCode,
    this.discount = 0,
  });

  final List<QuoteLine> lines;
  final int subtotal;
  final String pickupMode; // optional | none | included | locked
  final int pickupFee;
  final bool pickupDrop;
  final int pickupFeeCharged;
  final int total;
  final String totalDisplay;
  final bool allowCod;
  final String bookingName;

  /// Applied coupon (null = none) and the ₹ it takes off [subtotal].
  final String? couponCode;
  final int discount;

  bool get showsPickupCard => pickupMode == 'optional' || pickupMode == 'locked';
  bool get pickupLocked => pickupMode == 'locked';

  static int _int(dynamic v) => v is num ? v.round() : int.tryParse('$v') ?? 0;

  factory BookingQuote.fromJson(Map<String, dynamic> j) => BookingQuote(
        lines: (j['lines'] as List? ?? const [])
            .whereType<Map>()
            .map((l) => QuoteLine(
                  (l['name'] ?? '').toString(),
                  _int(l['amount']),
                  (l['display'] ?? '').toString(),
                ))
            .toList(),
        subtotal: _int(j['subtotal']),
        pickupMode: (j['pickup_mode'] ?? 'none').toString(),
        pickupFee: _int(j['pickup_fee']),
        pickupDrop: j['pickup_drop'] == true,
        pickupFeeCharged: _int(j['pickup_fee_charged']),
        total: _int(j['total']),
        totalDisplay: (j['total_display'] ?? '').toString(),
        allowCod: j['allow_cod'] == true,
        bookingName: (j['booking_name'] ?? '').toString(),
        couponCode: j['coupon_code']?.toString(),
        discount: _int(j['discount']),
      );
}

class CreateResult {
  const CreateResult({
    required this.intentId,
    this.orderId,
    this.keyId,
    this.amountPaise,
    this.booked = false,
    this.bookingTable,
  });

  final String intentId;
  final String? orderId;
  final String? keyId;
  final int? amountPaise;
  final bool booked;
  final String? bookingTable;

  factory CreateResult.fromJson(Map<String, dynamic> j) => CreateResult(
        intentId: (j['intent_id'] ?? '').toString(),
        orderId: j['order_id']?.toString(),
        keyId: j['key_id']?.toString(),
        amountPaise: j['amount_paise'] is num ? (j['amount_paise'] as num).round() : null,
        booked: j['status'] == 'booked',
        bookingTable: j['booking_table']?.toString(),
      );
}

class BookingResult {
  const BookingResult({required this.booked, this.bookingTable, this.bookingId, this.intentId});

  final bool booked; // false = still being finished (webhook / retry)
  final String? bookingTable;
  final String? bookingId;
  final String? intentId;

  factory BookingResult.fromJson(Map<String, dynamic> j) => BookingResult(
        booked: j['status'] == 'booked',
        bookingTable: j['booking_table']?.toString(),
        bookingId: j['booking_id']?.toString(),
        intentId: j['intent_id']?.toString(),
      );
}
