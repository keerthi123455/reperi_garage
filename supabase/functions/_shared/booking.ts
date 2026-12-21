// Shared server-side booking logic for the `booking-api` and
// `razorpay-webhook` Edge Functions.
//
// The app never decides a price or who gets a booking any more:
//   1. quote   — prices a cart from the `services` table
//   2. create  — snapshots the cart into `payment_intents`, then either
//                opens a Razorpay order (online) or books straight away (COD)
//   3. confirm — after Razorpay checkout, verifies the signature and creates
//                the booking + assignments (the webhook does the same thing
//                as a backup if the phone never comes back)
//
// Everything that writes uses the service-role client, so RLS on the
// booking tables doesn't get in the way and the app can't fake any of it.

import { createClient, type SupabaseClient, type User } from "npm:@supabase/supabase-js@2";

// ── HTTP helpers ───────────────────────────────────────────────────────

export const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

/** An error whose `code` and `message` are safe to show the app. */
export class ApiError extends Error {
  constructor(
    public code: string,
    message: string,
    public status = 400,
    public extra: Record<string, unknown> = {},
  ) {
    super(message);
  }
}

export function errorResponse(err: unknown): Response {
  if (err instanceof ApiError) {
    return json({ error: err.code, message: err.message, ...err.extra }, err.status);
  }
  console.error("Unexpected error:", err);
  return json(
    { error: "unexpected", message: "Something went wrong on our side. Please try again." },
    500,
  );
}

// ── Clients ────────────────────────────────────────────────────────────

export function adminClient(): SupabaseClient {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) throw new Error("SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY not set");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

/** The signed-in customer, or null for anon / fleet callers. */
export async function getUser(req: Request, db: SupabaseClient): Promise<User | null> {
  const header = req.headers.get("Authorization") ?? "";
  const token = header.replace(/^Bearer\s+/i, "").trim();
  if (!token) return null;
  const { data, error } = await db.auth.getUser(token);
  if (error || !data?.user) return null; // the anon key itself isn't a user
  return data.user;
}

// ── Types ──────────────────────────────────────────────────────────────

export type BookingTable =
  | "bookings"
  | "pollution_booking"
  | "inspection_booking"
  | "claim_table"
  | "monthlywash_table"
  | "offer_bookings"; // apartment offer washes — same columns as bookings

type PickupMode = "optional" | "none" | "included" | "locked";

export interface ServiceRow {
  key: string;
  name: string;
  booking_name: string | null;
  screens: string[];
  price: number | null;
  active: boolean;
  is_addon: boolean;
  bookable: boolean;
  booking_table: BookingTable | null;
  vehicle_required: boolean;
  pickup_mode: PickupMode;
  allow_cod: boolean;
  admin_pool: string | null;
  delivery_pool: string | null;
  washer_pool: string | null;
  details: Record<string, unknown>;
}

const SERVICE_COLUMNS =
  "key,name,booking_name,screens,price,active,is_addon,bookable,booking_table," +
  "vehicle_required,pickup_mode,allow_cod,admin_pool,delivery_pool,washer_pool,details";

export interface Settings {
  pickupDropFee: number;
  reviewOverrideEnabled: boolean;
  serviceArea: { lat: number; lng: number; radius_km: number } | null;
}

export interface QuoteLine {
  key: string | null;
  name: string;
  amount: number;
}

export interface Quote {
  kind: "service" | "fleet";
  lines: QuoteLine[];
  subtotal: number;
  pickupMode: PickupMode;
  pickupFee: number; // the fee if pickup applies
  pickupDrop: boolean; // effective (after mode rules)
  pickupFeeCharged: number;
  total: number;
  allowCod: boolean;
  vehicleRequired: boolean;
  /** Booked at an apartment from the `apartments` table (offer washes), not the customer's saved address. */
  apartmentBased?: boolean;
  bookingTable: BookingTable | null;
  bookingName: string;
  services: ServiceRow[];
  primary: ServiceRow | null;
  fleetRequestId: string | null;
  /** Applied coupon (null = none). `discount` comes off the services subtotal. */
  couponCode: string | null;
  discount: number;
}

export interface QuoteInput {
  items?: unknown;
  pickup_drop?: unknown;
  fleet_request_id?: unknown;
  /** Coupon code typed by the customer, e.g. "REPERIFIRST10". */
  coupon?: unknown;
}

// ── Coupons ────────────────────────────────────────────────────────────
// Codes live in the `coupons` table (add / remove rows in Supabase).
//   discount_type 'percent' → discount_value % off the services subtotal
//                 'flat'    → ₹discount_value off
// Optional: max_discount (₹ cap for percent), min_order, valid_from /
// valid_until, max_uses (all customers), per_user_limit, active.
// Also (supabase/migrations/20261121000000_one_wash_coupon.sql):
//   user_id      → personal code, only that customer can use it
//   service_keys → only those services are discounted, e.g. {wash_express}
//   fixed_price  → those services cost exactly this (the ₹1 wash = 1)
// The pickup & drop fee is never discounted, and at least ₹1 is always
// charged (Razorpay's minimum).

interface CouponRow {
  code: string;
  discount_type: "percent" | "flat";
  discount_value: number | string;
  max_discount: number | null;
  min_order: number | null;
  active: boolean;
  valid_from: string | null;
  valid_until: string | null;
  max_uses: number | null;
  per_user_limit: number | null;
  user_id?: string | null;
  service_keys?: string[] | null;
  fixed_price?: number | string | null;
}

const COUPON_RE = /^[A-Z0-9_-]{3,30}$/;

export function normalizeCoupon(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const code = raw.trim().toUpperCase().replace(/\s+/g, "");
  return code ? code : null;
}

/** "Express Wash (car) or Quick Wash (bike)" — for the "works only on" message. */
async function couponServiceNames(db: SupabaseClient, keys: string[]): Promise<string> {
  const { data } = await db.from("services").select("key,name,vehicle_type").in("key", keys);
  const names = ((data ?? []) as Array<{ name?: string; vehicle_type?: string }>)
    .map((s) => `${s.name ?? ""}${s.vehicle_type === "car" || s.vehicle_type === "bike" ? ` (${s.vehicle_type})` : ""}`)
    .filter((n) => n.trim());
  if (names.length <= 1) return names[0] ?? "";
  return `${names.slice(0, -1).join(", ")} or ${names[names.length - 1]}`;
}

async function applyCoupon(
  db: SupabaseClient,
  code: string,
  lines: QuoteLine[],
  subtotal: number,
  userId: string | null,
): Promise<number> {
  const invalid = () => new ApiError("invalid_coupon", "That coupon code isn't valid.");
  if (!COUPON_RE.test(code)) throw invalid();

  const { data, error } = await db.from("coupons").select("*").eq("code", code).maybeSingle();
  if (error) throw error;
  const c = data as CouponRow | null;
  if (!c || !c.active) throw invalid();

  // Personal code (e.g. the ₹1 first-wash code): only its owner can use it.
  // Anyone else gets the same answer as a code that doesn't exist.
  if (c.user_id) {
    if (!userId) throw new ApiError("coupon_sign_in", "Please sign in to use this coupon.");
    if (String(c.user_id) !== userId) throw invalid();
  }

  const now = Date.now();
  if (c.valid_from && Date.parse(c.valid_from) > now) {
    throw new ApiError("coupon_not_started", "This coupon isn't active yet.");
  }
  if (c.valid_until && Date.parse(c.valid_until) < now) {
    throw new ApiError("coupon_expired", "This coupon has expired.");
  }

  // Limited to some services: only those lines are discounted.
  const onlyKeys = Array.isArray(c.service_keys) ? c.service_keys.filter((k) => typeof k === "string" && k) : [];
  const eligible = onlyKeys.length ? lines.filter((l) => l.key !== null && onlyKeys.includes(l.key)) : lines;
  if (onlyKeys.length && eligible.length === 0) {
    const names = await couponServiceNames(db, onlyKeys);
    throw new ApiError(
      "coupon_not_applicable",
      names ? `This coupon works only on ${names}.` : "This coupon can't be used on this booking.",
    );
  }
  const base = eligible.reduce((sum, l) => sum + l.amount, 0);

  if (c.min_order && subtotal < c.min_order) {
    throw new ApiError("coupon_min_order", `This coupon needs a booking of at least ${rupees(c.min_order)}.`);
  }
  if (c.max_uses) {
    const { count, error: e } = await db
      .from("coupon_redemptions").select("id", { count: "exact", head: true }).eq("code", code);
    if (e) throw e;
    if ((count ?? 0) >= c.max_uses) throw new ApiError("coupon_used_up", "This coupon has been fully used.");
  }
  if (c.per_user_limit && userId) {
    const { count, error: e } = await db
      .from("coupon_redemptions").select("id", { count: "exact", head: true }).eq("code", code).eq("user_id", userId);
    if (e) throw e;
    if ((count ?? 0) >= c.per_user_limit) {
      throw new ApiError("coupon_already_used", "You've already used this coupon.");
    }
  }

  let discount: number;
  const fixed = c.fixed_price === null || c.fixed_price === undefined ? NaN : Number(c.fixed_price);
  if (Number.isFinite(fixed) && fixed >= 0) {
    // "This wash costs ₹1": take off everything above the fixed price.
    discount = base - Math.round(fixed);
  } else {
    const value = Number(c.discount_value);
    if (!Number.isFinite(value) || value <= 0) throw invalid();
    discount = c.discount_type === "flat" ? Math.round(value) : Math.floor((base * value) / 100);
    if (c.max_discount && c.max_discount > 0) discount = Math.min(discount, c.max_discount);
  }
  discount = Math.max(0, Math.min(discount, base, subtotal - 1)); // always charge at least ₹1
  return discount;
}

// ── Settings ───────────────────────────────────────────────────────────

export async function loadSettings(db: SupabaseClient): Promise<Settings> {
  const { data, error } = await db.from("app_settings").select("key,value");
  if (error) throw error;
  const map = new Map<string, unknown>((data ?? []).map((r) => [r.key as string, r.value]));
  const fee = Number(map.get("pickup_drop_fee") ?? 100);
  const area = map.get("service_area") as Settings["serviceArea"] | undefined;
  return {
    pickupDropFee: Number.isFinite(fee) && fee >= 0 ? Math.round(fee) : 100,
    reviewOverrideEnabled: map.get("review_override_enabled") === true,
    serviceArea:
      area && typeof area.lat === "number" && typeof area.lng === "number" &&
        typeof area.radius_km === "number"
        ? area
        : null,
  };
}

// ── Formatting ─────────────────────────────────────────────────────────

/** ₹1,23,456 — Indian digit grouping, same as the app shows. */
export function rupees(amount: number): string {
  const s = Math.round(amount).toString();
  if (s.length <= 3) return `₹${s}`;
  const last3 = s.slice(-3);
  const rest = s.slice(0, -3).replace(/\B(?=(\d{2})+(?!\d))/g, ",");
  return `₹${rest},${last3}`;
}

// ── Quote ──────────────────────────────────────────────────────────────

function parseItems(raw: unknown): string[] {
  if (!Array.isArray(raw) || raw.length === 0) {
    throw new ApiError("invalid_items", "Pick a package to continue.");
  }
  if (raw.length > 10) throw new ApiError("invalid_items", "Too many items in one booking.");
  const keys = raw.map((k) => (typeof k === "string" ? k.trim() : ""));
  if (keys.some((k) => !/^[a-z0-9_]{1,64}$/.test(k))) {
    throw new ApiError("invalid_items", "That package isn't available.");
  }
  return [...new Set(keys)];
}

/** fleet_pickup_requests.id — accepts an integer id or a uuid. */
function parseFleetRequestId(raw: unknown): string | null {
  if (raw === undefined || raw === null || raw === "") return null;
  const id = String(raw).trim();
  if (!/^\d{1,18}$/.test(id) && !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) {
    throw new ApiError("invalid_request", "Invalid fleet request.");
  }
  return id;
}

export async function loadServicesByKeys(
  db: SupabaseClient,
  keys: string[],
): Promise<ServiceRow[]> {
  const { data, error } = await db.from("services").select(SERVICE_COLUMNS).in("key", keys);
  if (error) throw error;
  const byKey = new Map(((data ?? []) as unknown as ServiceRow[]).map((r) => [r.key, r]));
  return keys.map((k) => byKey.get(k)).filter((r): r is ServiceRow => !!r);
}

export async function buildQuote(
  db: SupabaseClient,
  input: QuoteInput,
  settings: Settings,
  userId: string | null = null,
): Promise<Quote> {
  const fleetRequestId = parseFleetRequestId(input.fleet_request_id);
  if (fleetRequestId !== null) return await buildFleetQuote(db, fleetRequestId);

  const keys = parseItems(input.items);
  const services = await loadServicesByKeys(db, keys);
  if (services.length !== keys.length) {
    throw new ApiError("service_unavailable", "This package is no longer available. Please go back and pick again.");
  }
  for (const s of services) {
    if (!s.active || !s.bookable || !s.booking_table) {
      throw new ApiError("service_unavailable", `${s.name} can't be booked online right now.`);
    }
    if (s.price === null) {
      throw new ApiError("not_payable", `${s.name} is priced after inspection — please contact us.`);
    }
  }

  const mains = services.filter((s) => !s.is_addon);
  const addons = services.filter((s) => s.is_addon);
  if (mains.length > 1) {
    throw new ApiError("one_package_only", "Please book one package at a time.");
  }
  const primary = mains[0] ?? null;
  if (primary) {
    for (const a of addons) {
      if (!a.screens.some((sc) => primary.screens.includes(sc))) {
        throw new ApiError("invalid_addon", `${a.name} can't be added to ${primary.name}.`);
      }
    }
  }
  const tables = new Set(services.map((s) => s.booking_table));
  if (tables.size !== 1) throw new ApiError("invalid_items", "These packages can't be booked together.");

  const route = primary ?? addons[0];
  const pickupMode = route.pickup_mode;
  const wantsPickup = input.pickup_drop === true;
  const pickupDrop =
    pickupMode === "included" || pickupMode === "locked" ? true : pickupMode === "optional" ? wantsPickup : false;
  const pickupFeeCharged =
    (pickupMode === "optional" && pickupDrop) || pickupMode === "locked" ? settings.pickupDropFee : 0;

  const lines: QuoteLine[] = services.map((s) => ({ key: s.key, name: s.name, amount: s.price as number }));
  const subtotal = lines.reduce((sum, l) => sum + l.amount, 0);

  let bookingName = primary
    ? primary.booking_name || primary.name
    : (addons[0].details?.["addons_only_booking_name"] as string | undefined) ?? addons[0].name;
  for (const a of addons) {
    const suffix = a.details?.["booking_suffix"];
    if (primary && typeof suffix === "string") bookingName += suffix;
  }

  const couponCode = normalizeCoupon(input.coupon);
  const discount = couponCode ? await applyCoupon(db, couponCode, lines, subtotal, userId) : 0;

  return {
    kind: "service",
    lines,
    subtotal,
    pickupMode,
    pickupFee: settings.pickupDropFee,
    pickupDrop,
    pickupFeeCharged,
    total: subtotal - discount + pickupFeeCharged,
    allowCod: services.every((s) => s.allow_cod),
    vehicleRequired: services.some((s) => s.vehicle_required),
    apartmentBased: services.some((s) => s.details?.["apartment_based"] === true),
    bookingTable: route.booking_table,
    bookingName,
    services,
    primary,
    fleetRequestId: null,
    couponCode: couponCode && discount > 0 ? couponCode : null,
    discount,
  };
}

async function buildFleetQuote(db: SupabaseClient, requestId: string): Promise<Quote> {
  const { data: req, error } = await db
    .from("fleet_pickup_requests")
    .select("id,company_name,total_amount,bill_items,payment_status")
    .eq("id", requestId)
    .maybeSingle();
  if (error) throw error;
  if (!req) throw new ApiError("not_found", "Fleet request not found.", 404);
  if (req.payment_status === "paid") throw new ApiError("already_paid", "This request is already paid.", 409);
  const total = Math.round(Number(req.total_amount ?? 0));
  if (!Number.isFinite(total) || total <= 0) {
    throw new ApiError("not_payable", "The garage hasn't added charges to this request yet.");
  }
  const items = Array.isArray(req.bill_items) ? req.bill_items as Array<Record<string, unknown>> : [];
  const lines: QuoteLine[] = items.length
    ? items.map((i) => ({ key: null, name: String(i["name"] ?? ""), amount: Math.round(Number(i["price"] ?? 0)) }))
    : [{ key: null, name: "Fleet service", amount: total }];
  return {
    kind: "fleet",
    lines,
    subtotal: total,
    pickupMode: "none",
    pickupFee: 0,
    pickupDrop: false,
    pickupFeeCharged: 0,
    total,
    allowCod: false,
    vehicleRequired: false,
    bookingTable: null,
    bookingName: `Fleet Service — ${req.company_name ?? ""}`.trim(),
    services: [],
    primary: null,
    fleetRequestId: requestId,
    couponCode: null, // coupons don't apply to fleet bills
    discount: 0,
  };
}

/** What the app gets back for a quote. */
export function publicQuote(q: Quote) {
  return {
    kind: q.kind,
    lines: q.lines.map((l) => ({ key: l.key, name: l.name, amount: l.amount, display: rupees(l.amount) })),
    subtotal: q.subtotal,
    pickup_mode: q.pickupMode,
    pickup_fee: q.pickupFee,
    pickup_drop: q.pickupDrop,
    pickup_fee_charged: q.pickupFeeCharged,
    coupon_code: q.couponCode,
    discount: q.discount,
    discount_display: q.discount ? `-${rupees(q.discount)}` : null,
    total: q.total,
    total_display: rupees(q.total),
    allow_cod: q.allowCod,
    vehicle_required: q.vehicleRequired,
    booking_name: q.bookingName,
  };
}

// ── Create (snapshot the cart) ─────────────────────────────────────────

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

interface Address {
  address: string | null;
  latitude: number | null;
  longitude: number | null;
  name: string | null;
}

/** Roadside: where the vehicle is RIGHT NOW, sent by the app as
 *  options.location — a saved place (re-read from the customer's own
 *  addresses) or the phone's current GPS position. null = not sent (the
 *  default address is used, as before). */
async function liveLocation(db: SupabaseClient, userId: string, raw: unknown): Promise<Address | null> {
  if (!raw || typeof raw !== "object") return null;
  const loc = raw as Record<string, unknown>;
  const landmark = typeof loc.landmark === "string" ? loc.landmark.replace(/\s+/g, " ").trim().slice(0, 120) : "";
  const withLandmark = (a: string) => (landmark ? `${a} (Landmark: ${landmark})` : a);

  if (loc.source === "saved") {
    const id = String(loc.address_id ?? "").trim();
    if (!id) throw new ApiError("invalid_location", "Pick where your vehicle is.");
    const { data, error } = await db
      .from("user_addresses")
      .select("id,name,address,latitude,longitude")
      .eq("id", id)
      .eq("user_id", userId)
      .maybeSingle();
    if (error) throw error;
    if (!data) throw new ApiError("invalid_location", "That saved place couldn't be found. Please pick it again.");
    return {
      name: data.name ?? null,
      address: withLandmark(String(data.address ?? "")),
      latitude: data.latitude === null || data.latitude === undefined ? null : Number(data.latitude),
      longitude: data.longitude === null || data.longitude === undefined ? null : Number(data.longitude),
    };
  }
  if (loc.source === "gps") {
    const lat = Number(loc.latitude);
    const lng = Number(loc.longitude);
    // Must be a real point in India.
    if (!Number.isFinite(lat) || !Number.isFinite(lng) || lat < 6 || lat > 37.5 || lng < 68 || lng > 97.5) {
      throw new ApiError("invalid_location", "We couldn't read your location. Please try again.");
    }
    const text = typeof loc.address === "string" ? loc.address.replace(/\s+/g, " ").trim().slice(0, 300) : "";
    return {
      name: "Current location",
      address: withLandmark(text || `Near ${lat.toFixed(5)}, ${lng.toFixed(5)}`),
      latitude: lat,
      longitude: lng,
    };
  }
  return null;
}

async function defaultAddress(db: SupabaseClient, userId: string): Promise<Address | null> {
  const { data, error } = await db
    .from("user_addresses")
    .select("name,address,latitude,longitude,is_default,created_at")
    .eq("user_id", userId)
    .order("is_default", { ascending: false })
    .order("created_at", { ascending: true })
    .limit(1);
  if (error) throw error;
  const a = data?.[0];
  if (!a) return null;
  return {
    address: a.address ?? null,
    latitude: a.latitude === null || a.latitude === undefined ? null : Number(a.latitude),
    longitude: a.longitude === null || a.longitude === undefined ? null : Number(a.longitude),
    name: a.name ?? null,
  };
}

function distanceKm(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const rad = (d: number) => (d * Math.PI) / 180;
  const dLat = rad(lat2 - lat1);
  const dLng = rad(lng2 - lng1);
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(rad(lat1)) * Math.cos(rad(lat2)) * Math.sin(dLng / 2) ** 2;
  return 6371 * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

function cleanText(raw: unknown, max: number): string | null {
  if (typeof raw !== "string") return null;
  // deno-lint-ignore no-control-regex -- stripping control characters is the point
  const t = raw.replace(/[\u0000-\u001f\u007f]/g, " ").trim();
  return t ? t.slice(0, max) : null;
}

const CLAIM_DOC_RE: Record<string, RegExp> = {
  rc: /^rc-copies\/claim-[A-Za-z0-9_-]{6,80}-rc\.pdf$/,
  license: /^driving-licenses\/claim-[A-Za-z0-9_-]{6,80}-license\.pdf$/,
  aadhaar: /^aadhaar\/claim-[A-Za-z0-9_-]{6,80}-aadhaar\.pdf$/,
  pan: /^pan\/claim-[A-Za-z0-9_-]{6,80}-pan\.pdf$/,
  insurance: /^insurance-copies\/claim-[A-Za-z0-9_-]{6,80}-insurance\.pdf$/,
  photo: /^damage-photos\/claim-[A-Za-z0-9_-]{6,80}-damage\.jpg$/,
};

// ── Time slots ─────────────────────────────────────────────────────────
// Same rules as the app (lib/widgets/slot_picker.dart), in IST:
//   pickup / doorstep visit: 9–11, 11–1, 1–3, 3–5, 5–7
//   garage drop-off (customer brings the car, no pickup): 12–1 … 4–5
// Same day allowed from 3 hours after now (30 min grace here for slow
// checkouts), up to 8 days ahead. Optional, so older app versions that
// don't send a slot still book fine.
type SlotMode = "pickup" | "garage_drop" | "doorstep";
const SLOT_WINDOWS: Record<SlotMode, Array<[number, number]>> = {
  pickup: [[9, 11], [11, 13], [13, 15], [15, 17], [17, 19]],
  doorstep: [[9, 11], [11, 13], [13, 15], [15, 17], [17, 19]],
  garage_drop: [[12, 13], [13, 14], [14, 15], [15, 16], [16, 17]],
};
const SLOT_TABLES = new Set(["bookings", "offer_bookings", "pollution_booking", "claim_table", "inspection_booking"]);
const IST_MS = 5.5 * 3600 * 1000;

function hourLabel(h: number): string {
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${String(h12).padStart(2, "0")}:00 ${h < 12 ? "AM" : "PM"}`;
}

/** Which kind of slot this booking takes — decided here, not by the app. */
function slotModeFor(quote: Quote): SlotMode {
  if (quote.apartmentBased || quote.pickupMode === "none") return "doorstep";
  if (quote.bookingTable === "inspection_booking") return "doorstep";
  return quote.pickupDrop ? "pickup" : "garage_drop";
}

export interface BookingSlot {
  date: string; // IST YYYY-MM-DD
  label: string; // "11:00 AM – 01:00 PM"
  start: string; // ISO UTC
  end: string;
  mode: SlotMode;
}

function parseSlot(quote: Quote, raw: unknown): BookingSlot | null {
  if (!raw || typeof raw !== "object") return null;
  const r = raw as Record<string, unknown>;
  const startMs = typeof r["start"] === "string" ? Date.parse(r["start"] as string) : NaN;
  if (!Number.isFinite(startMs)) throw new ApiError("invalid_slot", "Please pick a time slot again.");
  const mode = slotModeFor(quote);
  const ist = new Date(startMs + IST_MS);
  const h = ist.getUTCHours();
  const win = SLOT_WINDOWS[mode].find(([a]) => a === h);
  if (!win || ist.getUTCMinutes() !== 0) {
    throw new ApiError("invalid_slot", "That time slot isn't available — please pick another.");
  }
  const now = Date.now();
  if (startMs < now + 2.5 * 3600 * 1000) {
    throw new ApiError("invalid_slot", "That time slot is too soon — same-day slots open 3 hours from now.");
  }
  if (startMs > now + 8 * 24 * 3600 * 1000) {
    throw new ApiError("invalid_slot", "Please pick a time within the next 7 days.");
  }
  const endMs = startMs + (win[1] - win[0]) * 3600 * 1000;
  return {
    date: ist.toISOString().slice(0, 10),
    label: `${hourLabel(win[0])} – ${hourLabel(win[1])}`,
    start: new Date(startMs).toISOString(),
    end: new Date(endMs).toISOString(),
    mode,
  };
}

/** Slot columns for the booking row (empty when no slot was picked). */
function slotCols(options: Record<string, unknown>): Record<string, unknown> {
  const s = options["slot"] as BookingSlot | undefined;
  if (!s) return {};
  return { slot_date: s.date, slot_time: s.label, slot_start: s.start, slot_end: s.end, slot_mode: s.mode };
}

/** Validates the per-table extra fields the booking needs. */
function validateOptions(quote: Quote, raw: unknown): Record<string, unknown> {
  const o = (raw && typeof raw === "object" ? raw : {}) as Record<string, unknown>;
  const out: Record<string, unknown> = {};

  const label = cleanText(o["label"], 80);
  if (label) out.label = label;

  if (quote.bookingTable && SLOT_TABLES.has(quote.bookingTable)) {
    const slot = parseSlot(quote, o["slot"]);
    if (slot) out.slot = slot;
  }

  if (quote.bookingTable === "inspection_booking") {
    const insp = (o["inspection"] ?? {}) as Record<string, unknown>;
    const condition = cleanText(insp["condition"], 60);
    const slotDate = cleanText(insp["slot_date"], 10);
    const slotTime = cleanText(insp["slot_time"], 40);
    if (!condition || !slotDate || !slotTime || !/^\d{4}-\d{2}-\d{2}$/.test(slotDate)) {
      throw new ApiError("invalid_options", "Please pick the vehicle condition and a pickup slot.");
    }
    const today = new Date(Date.now() + 5.5 * 3600 * 1000).toISOString().slice(0, 10); // IST date
    if (slotDate < today) throw new ApiError("invalid_options", "That pickup slot is in the past.");
    out.inspection = { condition, slot_date: slotDate, slot_time: slotTime };
  }

  if (quote.bookingTable === "claim_table") {
    const c = (o["claim"] ?? {}) as Record<string, unknown>;
    const description = cleanText(c["description"], 2000);
    if (!description) throw new ApiError("invalid_options", "Please describe the damage.");
    const docs: Record<string, string> = {};
    for (const [field, re] of Object.entries(CLAIM_DOC_RE)) {
      const v = typeof c[field] === "string" ? (c[field] as string) : "";
      if (!re.test(v)) throw new ApiError("invalid_options", "Some claim documents are missing — please upload them again.");
      docs[field] = v;
    }
    out.claim = { description, ...docs };
  }
  return out;
}

export interface CreateInput extends QuoteInput {
  vehicle_id?: unknown;
  payment_method?: unknown;
  options?: unknown;
}

export interface Intent {
  id: string;
  kind: "service" | "fleet" | "addon" | "renewal";
  user_id: string | null;
  customer_email: string | null;
  vehicle_id: string | null;
  items: Array<{ key: string; name: string; price: number }>;
  options: Record<string, unknown>;
  pickup_drop: boolean;
  pickup_fee: number;
  subtotal: number;
  amount: number;
  payment_method: "online" | "cod";
  status: "created" | "processing" | "booked" | "failed";
  razorpay_order_id: string | null;
  razorpay_payment_id: string | null;
  booking_table: string | null;
  booking_id: string | null;
}

export async function createIntent(
  db: SupabaseClient,
  user: User | null,
  input: CreateInput,
  settings: Settings,
): Promise<{ intent: Intent; quote: Quote }> {
  const quote = await buildQuote(db, input, settings, user?.id ?? null);
  const method = input.payment_method === "cod" ? "cod" : "online";
  if (method === "cod" && !quote.allowCod) {
    throw new ApiError("cod_not_allowed", "This booking can only be paid online.");
  }

  const options: Record<string, unknown> = validateOptions(quote, input.options);
  let vehicleId: string | null = null;

  if (quote.kind === "service") {
    if (!user) throw new ApiError("sign_in_required", "Please sign in again to book.", 401);

    const rawVehicle = typeof input.vehicle_id === "string" ? input.vehicle_id.trim() : "";
    if (rawVehicle) {
      if (!UUID_RE.test(rawVehicle)) throw new ApiError("invalid_vehicle", "That vehicle couldn't be found.");
      const { data: v, error } = await db
        .from("vehicles")
        .select("id,vehicle_type")
        .eq("id", rawVehicle)
        .eq("user_id", user.id)
        .maybeSingle();
      if (error) throw error;
      if (!v) throw new ApiError("invalid_vehicle", "That vehicle couldn't be found on your account.");
      vehicleId = v.id;
      options.vehicle_type = v.vehicle_type ?? null;
    } else if (quote.vehicleRequired) {
      throw new ApiError("vehicle_required", "Add a vehicle to book this service.");
    }

    if (quote.apartmentBased) {
      // Offer washes are done at a partner apartment the customer picks
      // from the `apartments` table — that becomes the service address.
      const rawOpts = (input.options && typeof input.options === "object" ? input.options : {}) as Record<string, unknown>;
      const aptId = Number(rawOpts["apartment_id"]);
      if (!Number.isInteger(aptId) || aptId <= 0) {
        throw new ApiError("apartment_required", "Please choose your apartment.");
      }
      const { data: apt, error: aptErr } = await db
        .from("apartments")
        .select("id,name,address,latitude,longitude,active")
        .eq("id", aptId)
        .maybeSingle();
      if (aptErr) throw aptErr;
      if (!apt || apt.active === false) {
        throw new ApiError("apartment_unavailable", "That apartment isn't available right now. Please pick another.");
      }
      options.apartment = { id: apt.id, name: apt.name };
      options.address = {
        address: apt.address ? `${apt.name}, ${apt.address}` : apt.name,
        latitude: apt.latitude === null || apt.latitude === undefined ? null : Number(apt.latitude),
        longitude: apt.longitude === null || apt.longitude === undefined ? null : Number(apt.longitude),
        name: apt.name,
      };
    } else {
      // Roadside help goes to where the vehicle is now (picked in the app),
      // not the saved home address.
      const rawOpts = (input.options && typeof input.options === "object" ? input.options : {}) as Record<string, unknown>;
      const isRoadside = quote.services.some((s) => s.key === "roadside_assistance");
      const live = isRoadside ? await liveLocation(db, user.id, rawOpts["location"]) : null;
      const address = live ?? await defaultAddress(db, user.id);
      if (!address || !address.address || address.latitude === null || address.longitude === null) {
        throw new ApiError("address_required", "Add a pickup address to continue.");
      }
      if (settings.serviceArea) {
        const km = distanceKm(settings.serviceArea.lat, settings.serviceArea.lng, address.latitude, address.longitude);
        if (km > settings.serviceArea.radius_km) {
          throw new ApiError("out_of_service_area", "We are not operational in your area yet! Try a different pickup address.");
        }
      }
      options.address = address;
    }

    // Snapshot who the customer is, so the webhook can book without them.
    const { data: profile } = await db.from("profiles").select("*").eq("id", user.id).maybeSingle();
    const meta = (user.user_metadata ?? {}) as Record<string, unknown>;
    options.customer = {
      name: (profile?.full_name ?? profile?.name ?? meta["full_name"] ?? meta["name"] ?? "Unknown") as string,
      phone: (profile?.phone || user.phone || meta["phone"] || null) as string | null,
    };
  } else {
    options.fleet_request_id = quote.fleetRequestId;
  }
  if (quote.couponCode && quote.discount > 0) {
    options.coupon = { code: quote.couponCode, discount: quote.discount };
  }

  const row = {
    kind: quote.kind,
    user_id: user?.id ?? null,
    customer_email: user?.email?.trim().toLowerCase() ?? null,
    vehicle_id: vehicleId,
    items: quote.kind === "service"
      ? quote.services.map((s) => ({ key: s.key, name: s.name, price: s.price as number }))
      : quote.lines.map((l) => ({ key: "fleet", name: l.name, price: l.amount })),
    options: { ...options, booking_name: quote.bookingName },
    pickup_drop: quote.pickupDrop,
    pickup_fee: quote.pickupFeeCharged,
    subtotal: quote.subtotal,
    amount: quote.total,
    payment_method: method,
    booking_table: quote.kind === "fleet" ? "fleet_pickup_requests" : quote.bookingTable,
  };
  const { data, error } = await db.from("payment_intents").insert(row).select("*").single();
  if (error) throw error;
  return { intent: data as Intent, quote };
}

// ── Add-on services ────────────────────────────────────────────────────
// The garage / washer asks for extra work on a booking (addon_services row,
// status Requested). The customer approves one add-on or all of the open
// ones on a booking, and either
//  • pays online now  → createAddonIntent: one checkout for the total of the
//    prices the team set (read from the DB, never from the app), or
//  • pays at delivery → chooseAddonCod: status Approved + payment_method
//    'cod'; collected with the booking (see supabase/addon_cod.sql).

type AddonRow = Record<string, unknown>;

/** The customer's open add-ons for [raw] (one id or a list of ids), all on
 *  the same booking, in the order they were sent. */
async function openAddons(db: SupabaseClient, user: User, raw: unknown): Promise<AddonRow[]> {
  const sent = (Array.isArray(raw) ? raw : [raw]).map((v) => (typeof v === "string" ? v.trim() : ""));
  const ids = [...new Set(sent)];
  if (!ids.length || ids.length > 20 || ids.some((id) => !UUID_RE.test(id))) {
    throw new ApiError("invalid_request", "That add-on couldn't be found.");
  }

  const { data, error } = await db
    .from("addon_services")
    .select("*")
    .in("id", ids)
    .eq("user_id", user.id);
  if (error) throw error;
  const rows = (data ?? []) as AddonRow[];
  if (rows.length !== ids.length) throw new ApiError("not_found", "That add-on couldn't be found.", 404);

  for (const a of rows) {
    const name = String(a.package_name ?? "This add-on");
    if (a.status === "Paid") throw new ApiError("addon_paid", `${name} is already paid.`);
    if (a.status !== "Requested" && a.status !== "Approved") {
      throw new ApiError("addon_closed", `${name} is no longer open.`);
    }
    const price = Number(a.price);
    if (!Number.isInteger(price) || price <= 0) throw new ApiError("addon_closed", `${name} has no valid price.`);
  }
  if (new Set(rows.map((a) => String(a.booking_id))).size > 1) {
    throw new ApiError("invalid_request", "Add-ons from different bookings have to be paid separately.");
  }
  return ids.map((id) => rows.find((r) => String(r.id) === id) as AddonRow);
}

/** Is a payment on this Razorpay order still going through (UPI waiting,
 *  card authorised) or already taken? null = couldn't ask Razorpay. */
async function razorpayOrderBusy(orderId: string): Promise<boolean | null> {
  const keyId = Deno.env.get("RAZORPAY_KEY_ID");
  const secret = Deno.env.get("RAZORPAY_KEY_SECRET");
  if (!keyId || !secret) return null;
  try {
    const res = await fetch(`https://api.razorpay.com/v1/orders/${encodeURIComponent(orderId)}/payments`, {
      headers: { Authorization: `Basic ${btoa(`${keyId}:${secret}`)}` },
    });
    if (!res.ok) return null;
    const body = await res.json().catch(() => null);
    const items = (body?.items ?? []) as Array<{ status?: string }>;
    return items.some((p) => p.status === "created" || p.status === "authorized" || p.status === "captured");
  } catch {
    return null;
  }
}

/** Stops a second online payment for an add-on while an earlier one for it
 *  may still land (e.g. "Pay" on one, then "Pay all" while UPI is pending)
 *  — otherwise both go through and the customer pays twice. */
async function refuseIfAddonPaymentPending(db: SupabaseClient, user: User, addons: AddonRow[]): Promise<void> {
  const ids = new Set(addons.map((a) => String(a.id)));
  const since = new Date(Date.now() - 30 * 60 * 1000).toISOString();
  const { data, error } = await db
    .from("payment_intents")
    .select("id,options,razorpay_order_id,created_at,status")
    .eq("user_id", user.id)
    .eq("kind", "addon")
    .in("status", ["created", "processing"])
    .gte("created_at", since);
  if (error) throw error;

  for (const intent of (data ?? []) as Array<Record<string, unknown>>) {
    const opts = (intent.options ?? {}) as Record<string, unknown>;
    const listed = Array.isArray(opts["addon_ids"]) ? (opts["addon_ids"] as unknown[]) : [opts["addon_id"]];
    const overlap = addons.filter((a) => listed.map(String).includes(String(a.id)) && ids.has(String(a.id)));
    if (!overlap.length) continue;

    const orderId = intent.razorpay_order_id ? String(intent.razorpay_order_id) : "";
    if (intent.status === "processing") {
      throw new ApiError("addon_payment_pending", pendingMessage(overlap), 409);
    }
    if (!orderId) continue; // checkout never opened
    const busy = await razorpayOrderBusy(orderId);
    // Couldn't reach Razorpay: play safe for 10 minutes after that checkout.
    const recent = Date.now() - new Date(String(intent.created_at)).getTime() < 10 * 60 * 1000;
    if (busy === true || (busy === null && recent)) {
      throw new ApiError("addon_payment_pending", pendingMessage(overlap), 409);
    }
  }
}

function pendingMessage(addons: AddonRow[]): string {
  const what = addons.length === 1 ? String(addons[0].package_name ?? "this add-on") : "these add-ons";
  return `Your payment for ${what} is still being confirmed. It usually shows as paid within a minute — please check again shortly. You won't be charged twice.`;
}

/** Pay online now: one Razorpay checkout for one or more add-ons. */
export async function createAddonIntent(
  db: SupabaseClient,
  user: User | null,
  rawAddonIds: unknown,
): Promise<Intent> {
  if (!user) throw new ApiError("sign_in_required", "Please sign in again to pay.", 401);
  const addons = await openAddons(db, user, rawAddonIds);
  const ids = addons.map((a) => String(a.id));
  await refuseIfAddonPaymentPending(db, user, addons);

  // Paying online takes the add-on off "pay at delivery" straight away, so
  // the garage / partner no longer sees COLLECT for money being paid online.
  // If the customer closes the checkout, it's back to waiting in the app and
  // they can pay again or pick "pay at delivery" again.
  const now = new Date().toISOString();
  for (const a of addons) {
    const { error } = await db
      .from("addon_services")
      .update({ status: "Approved", approved_at: a.approved_at ?? now, payment_method: null })
      .eq("id", a.id)
      .in("status", ["Requested", "Approved"]);
    if (error) throw error;
  }

  const items = addons.map((a) => ({ key: "addon", name: String(a.package_name ?? "Add-on"), price: Number(a.price) }));
  const total = items.reduce((sum, i) => sum + i.price, 0);
  const first = addons[0];
  const row = {
    kind: "addon",
    user_id: user.id,
    customer_email: user.email?.trim().toLowerCase() ?? null,
    vehicle_id: first.vehicle_id ?? null,
    items,
    options: {
      addon_id: ids[0], // older code reads this one
      addon_ids: ids,
      booking_id: String(first.booking_id),
      booking_name: addons.length === 1 ? first.package_name : `${addons.length} add-ons`,
    },
    pickup_drop: false,
    pickup_fee: 0,
    subtotal: total,
    amount: total,
    payment_method: "online",
    booking_table: "addon_services",
  };
  const { data, error: insErr } = await db.from("payment_intents").insert(row).select("*").single();
  if (insErr) throw insErr;
  return data as Intent;
}

/** Pay at delivery: approves the add-ons now; cash / UPI is collected with
 *  the booking. Needs the payment_method column (supabase/addon_cod.sql). */
export async function chooseAddonCod(
  db: SupabaseClient,
  user: User | null,
  rawAddonIds: unknown,
): Promise<{ addon_ids: string[]; amount: number }> {
  if (!user) throw new ApiError("sign_in_required", "Please sign in again to continue.", 401);
  const addons = await openAddons(db, user, rawAddonIds);

  const now = new Date().toISOString();
  for (const a of addons) {
    const { error } = await db
      .from("addon_services")
      .update({ status: "Approved", approved_at: a.approved_at ?? now, payment_method: "cod" })
      .eq("id", a.id)
      .in("status", ["Requested", "Approved"]);
    if (error) throw error;
  }
  return {
    addon_ids: addons.map((a) => String(a.id)),
    amount: addons.reduce((sum, a) => sum + Number(a.price), 0),
  };
}

// ── Monthly wash renewal ───────────────────────────────────────────────
// From 2 days before the plan's last day (IST) the customer can renew & pay
// in the app. Price = today's catalog price for the same plan type (falls
// back to what they paid last time). Paying adds a new plan row that starts
// when the old one ends — see renew_monthly_wash_paid() in
// supabase/monthly_wash_app_renewal.sql.

const IST_OFFSET_MS = 330 * 60 * 1000;
/** Whole days from today to [iso], both as IST calendar dates (0 = today). */
export function istDaysUntil(iso: string): number {
  const day = (t: number) => Math.floor((t + IST_OFFSET_MS) / 86_400_000);
  return day(new Date(iso).getTime()) - day(Date.now());
}
export const RENEW_WINDOW_DAYS = 2;

export async function createRenewalIntent(
  db: SupabaseClient,
  user: User | null,
  rawId: unknown,
): Promise<Intent> {
  if (!user) throw new ApiError("sign_in_required", "Please sign in again to pay.", 401);
  const subId = typeof rawId === "string" || typeof rawId === "number" ? String(rawId).trim() : "";
  if (!subId || subId.length > 64) throw new ApiError("invalid_request", "That plan couldn't be found.");

  const { data: sub, error } = await db
    .from("monthlywash_table")
    .select("*")
    .eq("id", subId)
    .eq("user_id", user.id)
    .maybeSingle();
  if (error) throw error;
  if (!sub) throw new ApiError("not_found", "That plan couldn't be found.", 404);

  const { data: already, error: aErr } = await db
    .from("monthlywash_table").select("id").eq("renewed_from_id", String(sub.id)).limit(1);
  if (aErr) throw aErr;
  if (sub.status === "renewed" || (already ?? []).length) {
    throw new ApiError("already_renewed", "This plan is already renewed.");
  }
  if (!sub.end_date) throw new ApiError("not_renewable", "This plan can't be renewed from the app.");
  if (istDaysUntil(sub.end_date) > RENEW_WINDOW_DAYS) {
    throw new ApiError("too_early", "You can renew from 2 days before your plan ends.");
  }

  // Today's price for the same plan type.
  const { data: services, error: sErr } = await db
    .from("services").select(SERVICE_COLUMNS)
    .eq("booking_table", "monthlywash_table").eq("active", true);
  if (sErr) throw sErr;
  const svc = ((services ?? []) as ServiceRow[]).find((x) => x.details?.["plan_type"] === sub.plan_type);
  const price = Math.round(Number(svc?.price ?? sub.price));
  if (!Number.isFinite(price) || price <= 0) throw new ApiError("not_renewable", "This plan has no valid price.");
  const name = svc?.booking_name ?? svc?.name ?? (sub.plan_title as string) ?? "Monthly Wash Plan";

  const row = {
    kind: "renewal",
    user_id: user.id,
    customer_email: user.email?.trim().toLowerCase() ?? null,
    vehicle_id: sub.vehicle_id ? String(sub.vehicle_id) : null,
    items: [{ key: svc?.key ?? "monthly_renewal", name: `${name} (renewal)`, price }],
    options: { renew_of: String(sub.id), booking_name: name },
    pickup_drop: false,
    pickup_fee: 0,
    subtotal: price,
    amount: price,
    payment_method: "online",
    booking_table: "monthlywash_table",
  };
  const { data, error: insErr } = await db.from("payment_intents").insert(row).select("*").single();
  if (insErr) throw insErr;
  return data as Intent;
}

// ── Razorpay ───────────────────────────────────────────────────────────

export async function createRazorpayOrder(intent: Intent): Promise<{ orderId: string; keyId: string }> {
  const keyId = Deno.env.get("RAZORPAY_KEY_ID");
  const secret = Deno.env.get("RAZORPAY_KEY_SECRET");
  if (!keyId || !secret) throw new Error("RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET not set");
  const res = await fetch("https://api.razorpay.com/v1/orders", {
    method: "POST",
    headers: {
      Authorization: `Basic ${btoa(`${keyId}:${secret}`)}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      amount: intent.amount * 100, // paise
      currency: "INR",
      receipt: `int_${intent.id.replace(/-/g, "").slice(0, 32)}`,
      notes: { intent_id: intent.id, kind: intent.kind },
    }),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok || !body?.id) {
    console.error("Razorpay order failed", res.status, body);
    throw new ApiError("payment_unavailable", "Couldn't start the payment. Please try again.", 502);
  }
  return { orderId: body.id as string, keyId };
}

async function hmacHex(secret: string, message: string): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, [
    "sign",
  ]);
  const sig = await crypto.subtle.sign("HMAC", key, enc.encode(message));
  return Array.from(new Uint8Array(sig)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/** Razorpay checkout signature: HMAC_SHA256(order_id + "|" + payment_id, key_secret). */
export async function verifyCheckoutSignature(orderId: string, paymentId: string, signature: string): Promise<boolean> {
  const secret = Deno.env.get("RAZORPAY_KEY_SECRET");
  if (!secret) throw new Error("RAZORPAY_KEY_SECRET not set");
  return safeEqual(await hmacHex(secret, `${orderId}|${paymentId}`), signature);
}

/** Razorpay webhook signature: HMAC_SHA256(raw body, webhook secret). */
export async function verifyWebhookSignature(rawBody: string, signature: string): Promise<boolean> {
  const secret = Deno.env.get("RAZORPAY_WEBHOOK_SECRET");
  if (!secret) throw new Error("RAZORPAY_WEBHOOK_SECRET not set");
  return safeEqual(await hmacHex(secret, rawBody), signature);
}

// ── Assignment ─────────────────────────────────────────────────────────

/** 'garage_{vehicle}' → garage_four_wheeler / garage_two_wheeler / garage_any. */
function resolvePool(pool: string, vehicleType: unknown): string {
  if (!pool.includes("{vehicle}")) return pool;
  const vt = vehicleType === "two_wheeler" || vehicleType === "four_wheeler" ? vehicleType : "any";
  return pool.replace("{vehicle}", vt);
}

async function assign(
  db: SupabaseClient,
  role: "admin" | "delivery" | "washer",
  pool: string,
  intent: Intent,
  settings: Settings,
): Promise<string | null> {
  // App Store review account → its fixed demo partner, but only for roles
  // this service actually uses (same as the app's old override).
  if (settings.reviewOverrideEnabled && intent.customer_email) {
    const { data, error } = await db
      .from("review_overrides")
      .select("member_ref")
      .eq("customer_email", intent.customer_email)
      .eq("role", role)
      .maybeSingle();
    if (error) throw error;
    if (data?.member_ref) return data.member_ref as string;
  }

  const resolved = resolvePool(pool, intent.options["vehicle_type"]);
  const { data, error } = await db.rpc("next_pool_member", { p_pool: resolved });
  if (error) throw error;
  if (data) return data as string;

  // A vehicle-type garage pool with nobody in it falls back to all
  // garages rather than leaving the booking invisible to every admin.
  if (role === "admin" && resolved !== "garage_any" && pool.includes("{vehicle}")) {
    const { data: fallback, error: e2 } = await db.rpc("next_pool_member", { p_pool: "garage_any" });
    if (e2) throw e2;
    return (fallback as string | null) ?? null;
  }
  return null;
}

// ── Fleet pickup request (fleet app → REQUEST PICKUP) ──────────────────
// Garage: the fleet company's own garage (fleet_garage_rules), else the
// default fleet garage (app_settings 'fleet_default_admin_id'); the Apple
// review fleet goes to the review garage. Delivery partner: pool
// 'delivery_fleet' in turn (the active delivery partners). Both are set in
// the CRM → Assignment rules. See supabase/assignments.sql and
// supabase/fleet_inspection.sql.

async function fleetGarage(db: SupabaseClient, fleetUserId: string, username: string): Promise<string | null> {
  if (username.toLowerCase() === "appreview@gmail.com") {
    const { data } = await db.from("admin").select("id").eq("username", "appreview@gmail.com").maybeSingle();
    if (data?.id) return String(data.id);
  }
  if (fleetUserId) {
    const { data } = await db.from("fleet_garage_rules").select("admin_id").eq("fleet_user_id", fleetUserId).maybeSingle();
    if (data?.admin_id) return String(data.admin_id);
  }
  const { data } = await db.from("app_settings").select("value").eq("key", "fleet_default_admin_id").maybeSingle();
  const v = data?.value == null ? "" : String(data.value).replace(/"/g, "");
  return v || null;
}

async function fleetDeliveryPartner(db: SupabaseClient, username: string, settings: Settings): Promise<string | null> {
  if (settings.reviewOverrideEnabled && username) {
    const { data } = await db.from("review_overrides").select("member_ref")
      .eq("customer_email", username.toLowerCase()).eq("role", "delivery").maybeSingle();
    if (data?.member_ref) return String(data.member_ref);
  }
  const { data, error } = await db.rpc("next_pool_member", { p_pool: "delivery_fleet" });
  if (error) throw error;
  return (data as string | null) ?? null;
}

async function pushTo(externalId: string, title: string, message: string, data: Record<string, unknown>) {
  const key = Deno.env.get("ONESIGNAL_REST_API_KEY") ?? "";
  if (!key) return;
  try {
    await fetch("https://api.onesignal.com/notifications", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Key ${key}` },
      body: JSON.stringify({
        app_id: "6bc39a67-c05a-4ba4-b950-9ccfc8e9b9b6",
        include_aliases: { external_id: [externalId] },
        target_channel: "push",
        headings: { en: title },
        contents: { en: message },
        data,
      }),
    });
  } catch (e) {
    console.error("fleet push failed", e);
  }
}

export async function createFleetPickup(
  db: SupabaseClient,
  body: Record<string, unknown>,
  settings: Settings,
): Promise<{ id: string; delivery_partner_id: number | null; garage_id: string | null }> {
  const rawFleetId = body.fleet_user_id;
  const fleetUserId = rawFleetId === null || rawFleetId === undefined ? "" : String(rawFleetId).trim();
  const username = String(body.username ?? "").trim();
  const company = String(body.company_name ?? "").trim().slice(0, 120);
  const model = String(body.vehicle_model ?? "").trim().slice(0, 80);
  const number = String(body.car_number ?? "").trim().toUpperCase().replace(/\s+/g, " ").slice(0, 20);
  const photo = String(body.vehicle_photo_url ?? "").trim();
  if (!fleetUserId) throw new ApiError("sign_in_required", "Please log in to your fleet account again.", 401);
  if (!model) throw new ApiError("invalid_request", "Enter the vehicle model.");
  if (!number) throw new ApiError("invalid_request", "Enter the vehicle number.");
  if (!photo.startsWith("fleet/") || photo.includes("..")) throw new ApiError("invalid_request", "Add a photo of the vehicle.");

  const garage = await fleetGarage(db, fleetUserId, username);
  const partner = await fleetDeliveryPartner(db, username, settings);
  const now = new Date().toISOString();
  const partnerId = partner === null ? null : (Number.isInteger(Number(partner)) ? Number(partner) : null);

  const { data, error } = await db.from("fleet_pickup_requests").insert({
    fleet_user_id: rawFleetId,
    company_name: company || null,
    username: username || null,
    vehicle_model: model,
    car_number: number,
    vehicle_photo_url: photo,
    status: "Pending",
    ...(garage ? { assigned_to_admin_id: garage, assigned_at: now } : {}),
    ...(partnerId !== null ? { delivery_partner_id: partnerId, delivery_stage: "assigned", stage_assigned_at: now } : {}),
  }).select("id").single();
  if (error) throw error;
  const id = String(data.id);

  if (partnerId !== null) {
    await pushTo(
      `delivery_${partnerId}`,
      "New fleet pickup 🚚",
      `${company || "A fleet"} — ${model} (${number}). Take the 21 inspection photos at pickup.`,
      { type: "fleet_pickup", id },
    );
  }
  return { id, delivery_partner_id: partnerId, garage_id: garage };
}

const toInt = (v: string | null) => (v === null ? null : Number.isInteger(Number(v)) ? Number(v) : null);

// ── Yellow Board: Request Quotation ───────────────────────────────────
// (fleet_services.sql — fleet_quotation_requests)
//
// Fleet sends: photo + description + optional brand/model → the CRM.
// CRM sets a price (crm-api → quotation_price). Fleet taps Accept here;
// CRM then picks a garage, which creates the fleet_pickup_requests row.

export async function createFleetQuotation(
  db: SupabaseClient,
  body: Record<string, unknown>,
): Promise<{ id: string }> {
  const rawFleetId = body.fleet_user_id;
  const fleetUserId = rawFleetId === null || rawFleetId === undefined ? "" : String(rawFleetId).trim();
  const username = String(body.username ?? "").trim();
  const company = String(body.company_name ?? "").trim().slice(0, 120);
  const brand = String(body.vehicle_brand ?? "").trim().slice(0, 60);
  const model = String(body.vehicle_model ?? "").trim().slice(0, 80);
  const photo = String(body.photo_path ?? "").trim();
  const description = String(body.description ?? "").trim().slice(0, 2000);
  if (!fleetUserId) throw new ApiError("sign_in_required", "Please log in to your fleet account again.", 401);
  if (!photo || photo.includes("..") || !photo.startsWith(`${fleetUserId}/`)) {
    throw new ApiError("invalid_request", "Add a photo of the vehicle.");
  }
  if (!description) throw new ApiError("invalid_request", "Describe the problem.");

  const { data, error } = await db.from("fleet_quotation_requests").insert({
    fleet_user_id: rawFleetId,
    company_name: company || null,
    username: username || null,
    vehicle_brand: brand || null,
    vehicle_model: model || null,
    photo_path: photo,
    description,
    status: "pending",
    latest_update_type: "NEW QUOTATION",
    has_unread_update: false,                         // the fleet already saw it (they just made it)
  }).select("id").single();
  if (error) throw error;
  return { id: String(data.id) };
}

/** Fleet taps Accept on a priced quotation. CRM then assigns a garage. */
export async function acceptFleetQuotation(
  db: SupabaseClient,
  body: Record<string, unknown>,
): Promise<{ ok: true }> {
  const id = String(body.id ?? "").trim();
  const rawFleetId = body.fleet_user_id;
  const fleetUserId = rawFleetId === null || rawFleetId === undefined ? "" : String(rawFleetId).trim();
  if (!id || !fleetUserId) throw new ApiError("invalid_request", "Missing quotation.");
  const { data: q, error } = await db.from("fleet_quotation_requests")
    .select("id,status,fleet_user_id").eq("id", id).maybeSingle();
  if (error) throw error;
  if (!q || String(q.fleet_user_id ?? "") !== fleetUserId) {
    throw new ApiError("not_found", "Quotation not found.", 404);
  }
  if (q.status !== "priced") throw new ApiError("not_ready", "This quotation is not ready to accept.", 409);
  const { error: uErr } = await db.from("fleet_quotation_requests").update({
    status: "accepted",
    accepted_at: new Date().toISOString(),
    has_unread_update: true,
    latest_update_type: "ACCEPTED",
  }).eq("id", id);
  if (uErr) throw uErr;
  return { ok: true };
}

// ── Yellow Board: Request Washing ─────────────────────────────────────
// (fleet_services.sql — fleet_washing_requests)
//
// Fleet sends a short form at ₹699 default; CRM can bump the price and
// assigns a washer. Fleet taps Pay now → Razorpay order → confirm
// → payment_status = 'paid', the wash shows in the washer's dashboard.

export async function createFleetWashing(
  db: SupabaseClient,
  body: Record<string, unknown>,
): Promise<{ id: string }> {
  const rawFleetId = body.fleet_user_id;
  const fleetUserId = rawFleetId === null || rawFleetId === undefined ? "" : String(rawFleetId).trim();
  const username = String(body.username ?? "").trim();
  const company = String(body.company_name ?? "").trim().slice(0, 120);
  const brand = String(body.vehicle_brand ?? "").trim().slice(0, 60);
  const model = String(body.vehicle_model ?? "").trim().slice(0, 80);
  const number = String(body.car_number ?? "").trim().toUpperCase().replace(/\s+/g, " ").slice(0, 20);
  const photo = String(body.vehicle_photo_url ?? "").trim();
  if (!fleetUserId) throw new ApiError("sign_in_required", "Please log in to your fleet account again.", 401);
  if (!model) throw new ApiError("invalid_request", "Enter the vehicle model.");
  if (!number) throw new ApiError("invalid_request", "Enter the vehicle number.");
  if (photo && (!photo.startsWith("fleet/") || photo.includes(".."))) {
    throw new ApiError("invalid_request", "Photo is invalid.");
  }

  const { data, error } = await db.from("fleet_washing_requests").insert({
    fleet_user_id: rawFleetId,
    company_name: company || null,
    username: username || null,
    vehicle_brand: brand || null,
    vehicle_model: model,
    car_number: number,
    vehicle_photo_path: photo || null,
    amount: 699,                                            // CRM can bump this
    payment_status: "awaiting_payment",
    status: "pending",
    latest_update_type: "NEW WASH",
    has_unread_update: false,
  }).select("id").single();
  if (error) throw error;
  return { id: String(data.id) };
}

/** Fleet taps Pay now → start a Razorpay order for the washing bill. */
export async function startFleetWashingPayment(
  db: SupabaseClient,
  body: Record<string, unknown>,
): Promise<{ order_id: string; key_id: string; amount_paise: number }> {
  const id = String(body.id ?? "").trim();
  const rawFleetId = body.fleet_user_id;
  const fleetUserId = rawFleetId === null || rawFleetId === undefined ? "" : String(rawFleetId).trim();
  if (!id || !fleetUserId) throw new ApiError("invalid_request", "Missing wash.");

  const { data: row, error } = await db.from("fleet_washing_requests")
    .select("id,fleet_user_id,amount,payment_status,razorpay_order_id")
    .eq("id", id).maybeSingle();
  if (error) throw error;
  if (!row || String(row.fleet_user_id ?? "") !== fleetUserId) {
    throw new ApiError("not_found", "Wash not found.", 404);
  }
  if (row.payment_status === "paid") throw new ApiError("already_paid", "This wash is already paid.", 409);
  const amount = Math.round(Number(row.amount));
  if (!Number.isFinite(amount) || amount < 1) throw new ApiError("invalid_request", "Amount isn't set yet.");

  const keyId = Deno.env.get("RAZORPAY_KEY_ID");
  const secret = Deno.env.get("RAZORPAY_KEY_SECRET");
  if (!keyId || !secret) throw new Error("RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET not set");
  const res = await fetch("https://api.razorpay.com/v1/orders", {
    method: "POST",
    headers: { Authorization: `Basic ${btoa(`${keyId}:${secret}`)}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      amount: amount * 100,
      currency: "INR",
      receipt: `fw_${id.replace(/-/g, "").slice(0, 28)}`,
      notes: { fleet_washing_id: id, kind: "fleet_washing" },
    }),
  });
  const resBody = await res.json().catch(() => ({}));
  if (!res.ok || !resBody?.id) {
    console.error("Fleet washing Razorpay order failed", res.status, resBody);
    throw new ApiError("payment_unavailable", "Couldn't start the payment. Please try again.", 502);
  }
  const orderId = String(resBody.id);
  const { error: uErr } = await db.from("fleet_washing_requests")
    .update({ razorpay_order_id: orderId }).eq("id", id);
  if (uErr) throw uErr;

  return { order_id: orderId, key_id: keyId, amount_paise: amount * 100 };
}

/** The fleet picked Cash on Delivery for an add-on bill on their pickup.
 * No payment runs — the row is marked `payment_method: 'cash'`, status
 * stays `awaiting_payment`. The CRM / delivery partner marks collected
 * when the cash is handed over. The quotation ACCEPT itself is not
 * payable — it just agreed to a minimum; actual charges come from
 * add-ons the garage adds and this is where the fleet chooses how to
 * settle those. */
export async function fleetChooseCod(
  db: SupabaseClient,
  body: Record<string, unknown>,
): Promise<{ ok: true }> {
  const id = String(body.id ?? "").trim();
  const rawFleetId = body.fleet_user_id;
  const fleetUserId = rawFleetId === null || rawFleetId === undefined ? "" : String(rawFleetId).trim();
  if (!id || !fleetUserId) throw new ApiError("invalid_request", "Missing bill.");
  const { data: row, error } = await db.from("fleet_pickup_requests")
    .select("id,fleet_user_id,payment_status,total_amount")
    .eq("id", id).maybeSingle();
  if (error) throw error;
  if (!row || String(row.fleet_user_id ?? "") !== fleetUserId) {
    throw new ApiError("not_found", "Bill not found.", 404);
  }
  if (row.payment_status === "paid") throw new ApiError("already_paid", "This bill is already paid.", 409);
  const total = Math.round(Number(row.total_amount ?? 0));
  if (!Number.isFinite(total) || total <= 0) {
    throw new ApiError("not_payable", "The garage hasn't added charges to this bill yet.");
  }
  const { error: uErr } = await db.from("fleet_pickup_requests").update({
    payment_method: "cash",
    has_unread_update: true,
    latest_update_type: "COD CHOSEN",
  }).eq("id", id);
  if (uErr) throw uErr;
  return { ok: true };
}

/** Verify the Razorpay signature, mark the wash paid. */
export async function confirmFleetWashingPayment(
  db: SupabaseClient,
  body: Record<string, unknown>,
): Promise<{ ok: true }> {
  const orderId = String(body.razorpay_order_id ?? "").trim();
  const paymentId = String(body.razorpay_payment_id ?? "").trim();
  const signature = String(body.razorpay_signature ?? "").trim();
  if (!orderId || !paymentId || !signature) throw new ApiError("invalid_payment", "Missing payment details.");
  if (!(await verifyCheckoutSignature(orderId, paymentId, signature))) {
    throw new ApiError("invalid_signature", "We couldn't verify this payment.", 400);
  }
  const { data: row, error } = await db.from("fleet_washing_requests")
    .select("id,washer_id,payment_status").eq("razorpay_order_id", orderId).maybeSingle();
  if (error) throw error;
  if (!row) throw new ApiError("not_found", "Wash not found.", 404);
  if (row.payment_status !== "paid") {
    const { error: uErr } = await db.from("fleet_washing_requests").update({
      payment_status: "paid",
      razorpay_payment_id: paymentId,
      razorpay_signature: signature,
      paid_at: new Date().toISOString(),
      has_unread_update: true,
      latest_update_type: "PAID",
    }).eq("id", row.id);
    if (uErr) throw uErr;
    if (row.washer_id) {
      await pushTo(`washer_${row.washer_id}`,
        "New fleet wash 🫧",
        "A fleet booking just paid — it's on your list.",
        { type: "fleet_washing", id: String(row.id) });
    }
  }
  return { ok: true };
}

// ── Finalize (create the booking) ──────────────────────────────────────

/** Coupon applied to this checkout, if any. */
function couponOf(intent: Intent): { code: string; discount: number } | null {
  const c = intent.options["coupon"] as { code?: string; discount?: number } | undefined;
  if (!c?.code || !c.discount) return null;
  return { code: c.code, discount: Math.round(Number(c.discount)) || 0 };
}

/** Counts a coupon use once the booking exists. Never fails the booking. */
async function recordCouponUse(db: SupabaseClient, intent: Intent, bookingId: string | null): Promise<void> {
  const c = couponOf(intent);
  if (!c) return;
  const { error } = await db.from("coupon_redemptions").upsert({
    code: c.code,
    user_id: intent.user_id,
    intent_id: intent.id,
    booking_table: intent.booking_table,
    booking_id: bookingId,
    discount: c.discount,
  }, { onConflict: "intent_id", ignoreDuplicates: true });
  if (error) console.error(`Coupon use not recorded for intent ${intent.id}:`, error.message);
}

export interface BookingResult {
  status: "booked" | "pending";
  booking_table?: string | null;
  booking_id?: string | null;
}

/**
 * Turns a paid (or COD) intent into exactly one booking row. Safe to call
 * any number of times from confirm, the webhook, and app retries — only
 * one caller ever gets past claim_payment_intent at a time, and an
 * already-booked intent just returns its booking.
 */
export async function finalizeIntent(
  db: SupabaseClient,
  intentId: string,
  paymentId: string | null,
  settings: Settings,
): Promise<BookingResult> {
  const { data: claimed, error: claimErr } = await db.rpc("claim_payment_intent", {
    p_intent: intentId,
    p_payment_id: paymentId,
  });
  if (claimErr) throw claimErr;
  const intent = (claimed as Intent[] | null)?.[0];

  if (!intent) {
    const { data: current, error } = await db
      .from("payment_intents")
      .select("status,booking_table,booking_id")
      .eq("id", intentId)
      .maybeSingle();
    if (error) throw error;
    if (!current) throw new ApiError("not_found", "Booking not found.", 404);
    if (current.status === "booked") {
      return { status: "booked", booking_table: current.booking_table, booking_id: current.booking_id };
    }
    return { status: "pending" };
  }

  try {
    const bookingId = await insertBooking(db, intent, settings);
    const { error } = await db
      .from("payment_intents")
      .update({ status: "booked", booking_id: bookingId, error: null })
      .eq("id", intent.id);
    if (error) throw error;
    await recordCouponUse(db, intent, bookingId);
    return { status: "booked", booking_table: intent.booking_table, booking_id: bookingId };
  } catch (err) {
    const message = err instanceof Error ? err.message : JSON.stringify(err);
    console.error(`Booking save failed for intent ${intent.id}:`, message);
    await db.from("payment_intents").update({ status: "failed", error: message.slice(0, 500) }).eq("id", intent.id);
    throw new ApiError(
      "booking_save_failed",
      intent.payment_method === "online"
        ? "Your payment went through, but we couldn't save your booking yet. Tap retry — you won't be charged again."
        : "We couldn't save your booking. Please try again.",
      500,
      { intent_id: intent.id, payment_id: intent.razorpay_payment_id },
    );
  }
}

async function existingBookingFor(db: SupabaseClient, table: string, paymentId: string): Promise<string | null> {
  const column = table === "monthlywash_table" ? "payment_id" : "razorpay_payment_id";
  const { data, error } = await db.from(table).select("id").eq(column, paymentId).limit(1);
  if (error) throw error;
  return data?.[0]?.id !== undefined ? String(data[0].id) : null;
}

async function insertBooking(db: SupabaseClient, intent: Intent, settings: Settings): Promise<string> {
  const online = intent.payment_method === "online";
  const paymentId = intent.razorpay_payment_id;
  if (online && !paymentId) throw new Error("Missing payment id for an online intent");

  // ── Add-on(s) approved & paid — one payment can cover several ──
  if (intent.kind === "addon") {
    const listed = intent.options["addon_ids"];
    const addonIds = Array.isArray(listed) && listed.length
      ? listed.map((id) => String(id))
      : [String(intent.options["addon_id"])];
    // An add-on already paid another way (cash, or an earlier checkout)
    // keeps its own payment record; this payment is flagged for a refund
    // instead of overwriting it.
    const { data: already, error: readErr } = await db
      .from("addon_services")
      .select("id,package_name,price,razorpay_payment_id,collected_via")
      .in("id", addonIds)
      .eq("status", "Paid");
    if (readErr) throw readErr;
    const paidBefore = ((already ?? []) as AddonRow[]).filter((a) => String(a.razorpay_payment_id ?? "") !== String(paymentId));
    if (paidBefore.length) {
      const refund = paidBefore.reduce((sum, a) => sum + Number(a.price ?? 0), 0);
      console.error(`DUPLICATE add-on payment ${paymentId}: ${paidBefore.length} add-on(s) were already paid — refund ₹${refund}.`);
      await db
        .from("payment_intents")
        .update({
          options: {
            ...intent.options,
            duplicate_paid_addons: paidBefore.map((a) => String(a.id)),
            refund_due: refund,
          },
        })
        .eq("id", intent.id);
    }
    const { error } = await db
      .from("addon_services")
      .update({
        status: "Paid",
        payment_status: "paid",
        payment_method: null,
        razorpay_order_id: intent.razorpay_order_id,
        razorpay_payment_id: paymentId,
        paid_at: new Date().toISOString(),
      })
      .in("id", addonIds)
      .neq("status", "Paid");
    if (error) throw error;
    return addonIds[0];
  }

  // ── Monthly wash renewed & paid → new plan row ──
  if (intent.kind === "renewal") {
    const { data, error } = await db.rpc("renew_monthly_wash_paid", {
      p_id: String(intent.options["renew_of"]),
      p_price: intent.amount,
      p_payment_id: paymentId,
      p_order_id: intent.razorpay_order_id,
    });
    if (error) throw error;
    return String(data);
  }

  // ── Fleet "Pay Now" (Razorpay only — the Cash on Delivery path is
  // fleetChooseCod() and never gets here, since COD doesn't open a
  // payment intent at all for fleet bills).
  if (intent.kind === "fleet") {
    const requestId = String(intent.options["fleet_request_id"]);
    const { error } = await db
      .from("fleet_pickup_requests")
      .update({
        payment_status: "paid",
        payment_method: "razorpay",
        razorpay_order_id: intent.razorpay_order_id,
        razorpay_payment_id: paymentId,
      })
      .eq("id", requestId);
    if (error) throw error;
    return requestId;
  }

  const table = intent.booking_table as BookingTable;
  // A crash between inserting and marking the intent booked must not
  // produce a second booking on retry.
  if (online && paymentId) {
    const existing = await existingBookingFor(db, table, paymentId);
    if (existing) return existing;
  }

  const keys = intent.items.map((i) => i.key);
  const services = await loadServicesByKeys(db, keys); // routing as configured now
  const route = services.find((s) => !s.is_addon) ?? services[0];
  if (!route) throw new Error("Services for this booking no longer exist");

  // Expert visits (Doorstep Car Inspection, Vehicle Health Check): nobody is
  // assigned here — the CRM picks the expert (a delivery partner), and the
  // booking starts at "Expert being assigned". See inspection_visits.sql.
  const inspectionVisit = route.details?.["inspection_visit"] === true;
  const visitCols = inspectionVisit ? { inspection_stage: "assigning" } : {};

  // For Roadside Assistance (`roadside_assistance`), the subtype the
  // customer picked (Flat Tyre / Dead Battery / etc.) lives in
  // options.label. Each subtype has its own assignment pool via the
  // emergency_type_routing table — look it up and override admin_pool.
  //
  // If the lookup returns NULL (customer didn't pick a subtype, or picked
  // something that isn't routed yet), we leave the row UNASSIGNED on
  // purpose — the CRM shows it in the "needs a garage" queue so staff
  // can route it manually to the right person.
  let adminPoolForThis = route.admin_pool;
  if (route.key === "roadside_assistance") {
    const emLabel = typeof intent.options["label"] === "string" ? intent.options["label"] as string : "";
    const { data: emPool } = await db.rpc("emergency_pool_for", { p_label: emLabel });
    // Known subtype → that pool. Unknown / empty → null = no auto-assign.
    adminPoolForThis = typeof emPool === "string" && emPool ? emPool : null;
  }
  const adminRef = adminPoolForThis && !inspectionVisit
    ? await assign(db, "admin", adminPoolForThis, intent, settings)
    : null;
  const deliveryRef = intent.pickup_drop && route.delivery_pool && !inspectionVisit
    ? await assign(db, "delivery", route.delivery_pool, intent, settings)
    : null;
  const washerRef = route.washer_pool && !inspectionVisit
    ? await assign(db, "washer", route.washer_pool, intent, settings)
    : null;

  const addr = (intent.options["address"] ?? {}) as Address;
  const customer = (intent.options["customer"] ?? {}) as { name?: string; phone?: string | null };
  const label = intent.options["label"] as string | undefined;
  const fmt = route.details?.["booking_label_format"];
  const bookingName = label && typeof fmt === "string"
    ? fmt.replace("{label}", label)
    : (intent.options["booking_name"] as string) ?? route.name;
  // With a coupon, the booking shows (and cash collects) the discounted price.
  const coupon = couponOf(intent);
  const netSubtotal = intent.subtotal - (coupon?.discount ?? 0);
  const price = rupees(netSubtotal);
  const couponCols = coupon ? { coupon_code: coupon.code, coupon_discount: coupon.discount } : {};
  const vehicle = intent.vehicle_id ? { vehicle_id: intent.vehicle_id } : {};
  const pickupDropAddress = {
    pickup_address: addr.address ?? "Not specified",
    pickup_latitude: addr.latitude ?? null,
    pickup_longitude: addr.longitude ?? null,
    pickup_address_name: addr.name ?? null,
    dropoff_address: addr.address ?? "Not specified",
    dropoff_latitude: addr.latitude ?? null,
    dropoff_longitude: addr.longitude ?? null,
    dropoff_address_name: addr.name ?? null,
  };
  const customerCols = { customer_name: customer.name ?? "Unknown", customer_phone: customer.phone ?? null };
  const rzpIds = online
    ? { razorpay_order_id: intent.razorpay_order_id, razorpay_payment_id: paymentId }
    : {};
  const rzpIdsOrCod = online
    ? { razorpay_order_id: intent.razorpay_order_id, razorpay_payment_id: paymentId }
    : { razorpay_order_id: "COD", razorpay_payment_id: "COD" };

  let row: Record<string, unknown>;
  switch (table) {
    case "bookings":
    case "offer_bookings": {
      row = {
        user_id: intent.user_id,
        ...vehicle,
        package_name: bookingName,
        package_price: price,
        ...(route.pickup_mode === "none" ? {} : { pickupdrop: intent.pickup_drop ? "yes" : "no" }),
        ...(deliveryRef ? { delivery_partner_id: toInt(deliveryRef) } : {}),
        ...(washerRef ? { washer_id: toInt(washerRef) } : {}),
        ...rzpIds,
        payment_status: online ? "paid" : "cod",
        ...pickupDropAddress,
        ...customerCols,
        ...slotCols(intent.options),
        ...couponCols,
        assigned_to_admin_id: adminRef,
        ...visitCols,
      };
      break;
    }
    case "pollution_booking": {
      row = {
        user_id: intent.user_id,
        ...vehicle,
        price,
        ...rzpIdsOrCod,
        ...pickupDropAddress,
        delivery_partner_id: toInt(deliveryRef),
        pickupdrop: "yes",
        status: "booked",
        ...customerCols,
        ...slotCols(intent.options),
        ...couponCols,
      };
      break;
    }
    case "inspection_booking": {
      const insp = (intent.options["inspection"] ?? {}) as Record<string, string>;
      row = {
        user_id: intent.user_id,
        ...vehicle,
        ...rzpIdsOrCod,
        ...pickupDropAddress,
        delivery_partner_id: toInt(deliveryRef),
        // An expert visit at the customer's location — no pickup.
        pickupdrop: inspectionVisit ? "no" : "yes",
        status: "booked",
        ...visitCols,
        vehicle_condition: insp.condition ?? null,
        vehicle_type: (route.details?.["vehicle_type_label"] as string) ?? null,
        package_price: price,
        slot_date: insp.slot_date ?? null,
        slot_time: insp.slot_time ?? null,
        ...slotCols(intent.options),
        ...couponCols,
        ...customerCols,
      };
      break;
    }
    case "claim_table": {
      const c = (intent.options["claim"] ?? {}) as Record<string, string>;
      row = {
        user_id: intent.user_id,
        ...vehicle,
        assigned_to_admin_id: adminRef,
        claim_status: "submitted",
        damage_description: c.description,
        rc_copy_url: c.rc,
        driving_license_url: c.license,
        owner_aadhaar_url: c.aadhaar,
        owner_pan_url: c.pan,
        insurance_copy_url: c.insurance,
        damage_photo_url: c.photo,
        has_unread_update: true,
        created_at: new Date().toISOString(),
        delivery_partner_id: toInt(deliveryRef),
        pickupdrop: "yes",
        ...pickupDropAddress,
        package_price: price,
        payment_status: online ? "paid" : "cod",
        ...rzpIds,
        ...customerCols,
        ...slotCols(intent.options),
        ...couponCols,
      };
      break;
    }
    case "monthlywash_table": {
      const days = Number(route.details?.["duration_days"] ?? 30);
      const start = new Date();
      const end = new Date(start.getTime() + days * 24 * 3600 * 1000);
      row = {
        user_id: intent.user_id,
        ...vehicle,
        plan_type: (route.details?.["plan_type"] as string) ?? null,
        plan_title: bookingName,
        price: netSubtotal,
        status: "active",
        start_date: start.toISOString(),
        end_date: end.toISOString(),
        payment_id: online ? paymentId : "COD",
        order_id: online ? intent.razorpay_order_id : "COD",
        pickup_address: addr.address ?? null,
        pickup_latitude: addr.latitude ?? null,
        pickup_longitude: addr.longitude ?? null,
        pickup_address_name: addr.name ?? null,
        ...(washerRef ? { washer_id: toInt(washerRef) } : {}),
        ...couponCols,
      };
      break;
    }
    default:
      throw new Error(`Unknown booking table: ${table}`);
  }

  const { data, error } = await db.from(table).insert(row).select("id").single();
  if (error) throw error;
  return String(data.id);
}
