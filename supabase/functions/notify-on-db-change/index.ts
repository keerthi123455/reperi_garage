// Fires on Supabase Database Webhooks for:
//   bookings            (INSERT, UPDATE — wash completed)
//   booking_updates     (INSERT)
//   addon_services      (INSERT, UPDATE — add-on requested / rejected / paid)
//   booking_chats       (INSERT)
//   fleet_pickup_requests (INSERT, UPDATE)
//   fleet_chat_messages (INSERT)
//   inspection_visit    (from the inspection_visit_notify DB trigger)
//   inspection_booking_new (from the inspection_booking_new_notify trigger)
//   resolve_requests    (INSERT, UPDATE)
//
// Resolves who should be notified for each event and sends a push via
// OneSignal's REST API, targeting the same external-id scheme used by
// the Flutter app's PushNotificationService:
//   customer -> 'customer_<supabase_auth_user_id>'
//   fleet    -> 'fleet_<fleet_users.id>'
//   garage   -> 'admin_<admin.id>'  (each garage logs in as itself)
// Anything with no garage yet (and CRM-only jobs) goes to the ops number
// on WhatsApp instead — see alertOps().

import { createClient } from "jsr:@supabase/supabase-js@2";

const ONESIGNAL_APP_ID = "6bc39a67-c05a-4ba4-b950-9ccfc8e9b9b6";
const ONESIGNAL_REST_API_KEY = Deno.env.get("ONESIGNAL_REST_API_KEY") ?? "";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY =
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const supabaseAdmin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

interface WebhookPayload {
  type: "INSERT" | "UPDATE" | "DELETE";
  table: string;
  record: Record<string, unknown>;
  old_record?: Record<string, unknown> | null;
}

async function sendPush(
  externalId: string,
  title: string,
  body: string,
  data?: Record<string, unknown>,
) {
  if (!ONESIGNAL_REST_API_KEY) {
    console.error("ONESIGNAL_REST_API_KEY is not set — skipping send");
    return;
  }

  const res = await fetch("https://api.onesignal.com/notifications", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Authorization": `Key ${ONESIGNAL_REST_API_KEY}`,
    },
    body: JSON.stringify({
      app_id: ONESIGNAL_APP_ID,
      include_aliases: { external_id: [externalId] },
      target_channel: "push",
      headings: { en: title },
      contents: { en: body },
      data: data ?? {},
    }),
  });

  const json = await res.json().catch(() => null);

  if (!res.ok || !json?.id) {
    // Not fatal for the webhook — a missing recipient (e.g. that user
    // has never opened the app / granted permission) is expected and
    // shouldn't be treated as an error, just logged for visibility.
    console.error("OneSignal send did not create a message", {
      externalId,
      status: res.status,
      response: json,
    });
  }
}

// ── WhatsApp alerts to the ops number (jobs nobody is assigned to yet) ──
// Uses the approved utility template `ops_alert` (see supabase/ops_alerts.sql
// for the exact template text to create in WhatsApp Manager):
//   "Reperi alert: {{1}}  Details: {{2}}  Please open the Reperi CRM and assign this."
// Secrets: WHATSAPP_TOKEN, WHATSAPP_PHONE_NUMBER_ID (required),
// WHATSAPP_OPS_TEMPLATE (default ops_alert), WHATSAPP_OPS_TEMPLATE_LANG
// (default en). The number alerts go to is set in the CRM → Contact numbers
// (app_settings.ops_alert_whatsapp); OPS_WHATSAPP_TO is only the fallback.
const WHATSAPP_TOKEN = Deno.env.get("WHATSAPP_TOKEN") ?? "";
const WHATSAPP_PHONE_NUMBER_ID = Deno.env.get("WHATSAPP_PHONE_NUMBER_ID") ?? "";
const OPS_WHATSAPP_TO = (Deno.env.get("OPS_WHATSAPP_TO") ?? "919353094672").replace(/\D/g, "");
const OPS_TEMPLATE = Deno.env.get("WHATSAPP_OPS_TEMPLATE") ?? "ops_alert";
const OPS_TEMPLATE_LANG = Deno.env.get("WHATSAPP_OPS_TEMPLATE_LANG") ?? "en";

/** WhatsApp template parameters can't hold new lines, tabs or 4+ spaces. */
function waParam(text: string, max: number): string {
  const t = text.replace(/[\r\n\t]+/g, " · ").replace(/ {4,}/g, "   ").trim();
  return (t.length > max ? `${t.slice(0, max - 1)}…` : t) || "-";
}

// The alert number from the CRM, cached for a minute per warm instance.
let opsToCache: { value: string; at: number } | null = null;
async function opsWhatsAppTo(): Promise<string> {
  if (opsToCache && Date.now() - opsToCache.at < 60_000) return opsToCache.value;
  let value = OPS_WHATSAPP_TO;
  try {
    const { data } = await supabaseAdmin.from("app_settings")
      .select("value").eq("key", "ops_alert_whatsapp").maybeSingle();
    let d = String((data as { value?: unknown } | null)?.value ?? "").replace(/\D/g, "");
    if (d.length === 10) d = "91" + d;
    if (d.length >= 11) value = d;
  } catch (e) {
    console.error("ops_alert_whatsapp lookup failed — using fallback", e);
  }
  opsToCache = { value, at: Date.now() };
  return value;
}

async function alertOps(title: string, details: string): Promise<void> {
  const to = await opsWhatsAppTo();
  if (!WHATSAPP_TOKEN || !WHATSAPP_PHONE_NUMBER_ID || !to) {
    console.error("WhatsApp ops alert skipped — WHATSAPP_TOKEN / WHATSAPP_PHONE_NUMBER_ID not set", { title });
    return;
  }
  try {
    const res = await fetch(`https://graph.facebook.com/v25.0/${WHATSAPP_PHONE_NUMBER_ID}/messages`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${WHATSAPP_TOKEN}` },
      body: JSON.stringify({
        messaging_product: "whatsapp",
        to,
        type: "template",
        template: {
          name: OPS_TEMPLATE,
          language: { code: OPS_TEMPLATE_LANG },
          components: [{
            type: "body",
            parameters: [
              { type: "text", text: waParam(title, 120) },
              { type: "text", text: waParam(details, 600) },
            ],
          }],
        },
      }),
    });
    if (!res.ok) console.error("WhatsApp ops alert failed", res.status, await res.text());
  } catch (e) {
    // Never let an alert problem break the customer's notifications.
    console.error("WhatsApp ops alert error", e);
  }
}

/** "Keerthi · 98xxxxxx · HSR Layout · Wed 22 Oct, 11 AM – 1 PM" for the ops alert. */
function bookingDetails(record: Record<string, unknown>): string {
  const when = slotText(record).replace(/^ for /, "");
  return [
    record.customer_name,
    record.customer_phone,
    record.pickup_address,
    when,
    record.package_price,
  ].map((v) => (v == null ? "" : String(v).trim()))
    .filter((v) => v && v !== "Unknown" && v !== "Not specified")
    .join(" · ") || `Booking ${String(record.id ?? "")}`;
}

/** The garage (admin id) a row is assigned to, or null. */
async function garageOf(table: string, id: unknown): Promise<string | null> {
  if (id == null || id === "") return null;
  const { data } = await supabaseAdmin
    .from(table)
    .select("assigned_to_admin_id")
    .eq("id", String(id))
    .maybeSingle();
  const v = (data as { assigned_to_admin_id?: unknown } | null)?.assigned_to_admin_id;
  return v == null || v === "" ? null : String(v);
}

/** Push the assigned garage; if there's none yet, WhatsApp the ops number. */
async function toGarageOrOps(
  adminId: string | null,
  title: string,
  body: string,
  data: Record<string, unknown>,
): Promise<void> {
  if (adminId) return sendPush(`admin_${adminId}`, title, body, data);
  return alertOps(title, body);
}

/** " for Wed 22 Oct, 11:00 AM – 01:00 PM" — empty when no slot was picked. */
function slotText(record: Record<string, unknown>): string {
  const date = record.slot_date ? String(record.slot_date).slice(0, 10) : "";
  const time = record.slot_time ? String(record.slot_time) : "";
  if (!date) return "";
  const d = new Date(`${date}T00:00:00Z`);
  const day = Number.isNaN(d.getTime())
    ? date
    : d.toLocaleDateString("en-IN", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" });
  return ` for ${day}${time ? `, ${time}` : ""}`;
}

/** What the slot means for the customer, by kind. */
function slotHint(record: Record<string, unknown>): string {
  switch (String(record.slot_mode ?? "")) {
    case "pickup": return " We'll pick up your car then.";
    case "garage_drop": return " Please drop your car at the garage in that window.";
    case "doorstep": return " We'll come to you then.";
    default: return "";
  }
}

Deno.serve(async (req) => {
  try {
    const payload = (await req.json()) as WebhookPayload;
    const { type, table, record, old_record } = payload;

    switch (table) {
      // ── New booking: notify admin + confirm to the customer ──
      case "bookings": {
        if (type === "INSERT") {
          const packageName = String(record.package_name ?? "your service");
          const when = slotText(record);
          // Garage assigned → push to that garage (admin_<id>).
          // Nobody assigned (doorstep inspection, unknown roadside issue, empty
          // pool) → WhatsApp the ops number so someone assigns it in the CRM.
          const garageJob = record.assigned_to_admin_id
            ? sendPush(
                `admin_${record.assigned_to_admin_id}`,
                "New booking",
                `${packageName}${when} — a new booking just came in.`,
                { type: "booking", bookingId: record.id },
              )
            : alertOps(
                `New ${packageName} booking needs assigning`,
                bookingDetails(record),
              );
          await Promise.all([
            garageJob,
            record.user_id
              ? sendPush(
                  `customer_${record.user_id}`,
                  "Booking confirmed",
                  `Your booking for ${packageName}${when} was placed successfully.${slotHint(record)}`,
                  { type: "booking", bookingId: record.id },
                )
              : Promise.resolve(),
          ]);
        } else if (type === "UPDATE") {
          // Doorstep wash marked done from the washer dashboard.
          const nowDone =
            record.washer_id &&
            String(record.booking_status ?? "") === "Completed" &&
            String(old_record?.booking_status ?? "") !== "Completed";
          if (nowDone && record.user_id) {
            await sendPush(
              `customer_${record.user_id}`,
              "Wash complete!",
              `Your ${String(record.package_name ?? "wash")} is done. Thanks for choosing Reperi!`,
              { type: "booking", bookingId: record.id },
            );
          }
        }
        break;
      }

      // ── Apartment offer washes (₹1 / ₹199 / ₹999) ──
      // New: notify admin, confirm to the customer, alert the assigned washer.
      // Marked Completed by the washer: tell the customer it's done.
      case "offer_bookings": {
        const packageName = String(record.package_name ?? "your wash");
        const apartment = String(record.pickup_address_name ?? "the apartment");
        const data = { type: "offer_booking", bookingId: record.id };
        const when = slotText(record);

        if (type === "INSERT") {
          // Garage → push it. No garage and no washer → WhatsApp ops to assign.
          // (A washer-only wash is already handled by the washer push below.)
          const garageJob = record.assigned_to_admin_id
            ? sendPush(
                `admin_${record.assigned_to_admin_id}`,
                "New offer booking",
                `${packageName} at ${apartment}${when} — a new offer booking just came in.`,
                data,
              )
            : !record.washer_id
              ? alertOps(`New ${packageName} at ${apartment} needs a washer`, bookingDetails(record))
              : Promise.resolve();
          await Promise.all([
            garageJob,
            record.user_id
              ? sendPush(
                  `customer_${record.user_id}`,
                  "Booking confirmed",
                  `Your ${packageName} at ${apartment} is booked${when}.`,
                  data,
                )
              : Promise.resolve(),
            record.washer_id
              ? sendPush(
                  `washer_${record.washer_id}`,
                  "New wash assigned",
                  `${packageName} at ${apartment}${when}. Open your dashboard for details.`,
                  data,
                )
              : Promise.resolve(),
          ]);
        } else if (type === "UPDATE") {
          const nowDone =
            String(record.booking_status ?? "") === "Completed" &&
            String(old_record?.booking_status ?? "") !== "Completed";
          if (nowDone && record.user_id) {
            await sendPush(
              `customer_${record.user_id}`,
              "Wash complete!",
              `Your ${packageName} at ${apartment} is done. Thanks for choosing Reperi!`,
              data,
            );
          }
        }
        break;
      }

      // ── Add-on services ──
      // Garage asks for extra work → customer. Customer rejects / pays → garage.
      case "addon_services": {
        const title = String(record.package_name ?? "Add-on");
        const price = String(record.package_price ?? (record.price ? `₹${record.price}` : ""));
        const data = { type: "addon", addonId: record.id, bookingId: record.booking_id };
        const status = String(record.status ?? "");
        const was = String(old_record?.status ?? "");
        // Garage add-on, or one a washer added to a doorstep wash.
        const washerId = record.washer_id ? String(record.washer_id) : "";
        const who = washerId ? "washer" : "garage";
        // Washer add-on → that washer. Garage add-on → the booking's garage
        // (or the ops WhatsApp if the booking has no garage).
        const tellTeam = async (title: string, body: string) =>
          washerId
            ? sendPush(`washer_${washerId}`, title, body, data)
            : toGarageOrOps(await garageOf("bookings", record.booking_id), title, body, data);

        if (type === "INSERT" && record.user_id && status === "Free") {
          // ₹0 extra — nothing to approve or pay.
          await sendPush(
            `customer_${record.user_id}`,
            `Free extra from your ${who}`,
            `Your ${who} is doing ${title} for free. It'll show as FREE on your bill.`,
            data,
          );
        } else if (type === "INSERT" && record.user_id) {
          await sendPush(
            `customer_${record.user_id}`,
            "Add-on requested",
            `Your ${who} suggests: ${title}${price ? ` (${price})` : ""}. Open your vehicle dashboard to approve or reject.`,
            data,
          );
        } else if (type === "UPDATE") {
          const customer = String(record.customer_name ?? "The customer");
          // Pay at delivery (supabase/addon_cod.sql): payment_method 'cod'.
          const cod = String(record.payment_method ?? "") === "cod";
          const becameCod = cod && String(old_record?.payment_method ?? "") !== "cod";
          if (status !== was && status === "Rejected") {
            const reason = String(record.reject_reason ?? "").trim();
            await tellTeam(
              "Add-on rejected",
              `${customer} rejected "${title}"${reason ? `: ${reason}` : "."}`,
            );
          } else if (status !== was && status === "Paid" && cod && record.collected_via && record.user_id) {
            // Collected by cash / UPI when the vehicle was handed back.
            await sendPush(
              `customer_${record.user_id}`,
              "Add-on paid",
              `Payment received for "${title}"${price ? ` (${price})` : ""}. It's on your bill. Thank you!`,
              data,
            );
          } else if (status !== was && status === "Paid") {
            await tellTeam(
              "Add-on approved & paid",
              `${customer} approved and paid ${price || "for"} "${title}". Go ahead with the work.`,
            );
          } else if (status === "Approved" && becameCod) {
            await tellTeam(
              "Add-on approved · pay at delivery",
              `${customer} approved "${title}"${price ? ` (${price})` : ""} and will pay at delivery. Go ahead with the work and collect it when the vehicle is handed back.`,
            );
          }
        }
        break;
      }

      // ── Admin posts a progress update on a booking: notify the customer ──
      case "booking_updates": {
        if (type === "INSERT") {
          const { data: booking } = await supabaseAdmin
            .from("bookings")
            .select("user_id, package_name")
            .eq("id", record.booking_id as string)
            .single();

          if (booking?.user_id) {
            const stage = String(record.stage ?? "");
            const isDone = stage === "Delivered";
            const isVideo = /\.(mp4|mov|m4v|webm|3gp)$/i.test(String(record.image_url ?? ""));
            await sendPush(
              `customer_${booking.user_id}`,
              isDone ? "Booking complete!" : isVideo ? "New video from your garage 🎥" : "Booking update",
              isDone
                ? `Your ${booking.package_name} service is complete and ready.`
                : `${stage}: ${booking.package_name}`,
              { type: "booking", bookingId: record.booking_id },
            );
          }
        }
        break;
      }

      // ── Consumer <-> Admin chat: notify whichever side didn't send it ──
      case "booking_chats": {
        if (type === "INSERT") {
          const message = String(record.message ?? "");
          if (record.sender === "consumer") {
            await toGarageOrOps(
              await garageOf("bookings", record.booking_id),
              "New message from a customer",
              message,
              { type: "booking_chat", bookingId: record.booking_id },
            );
          } else if (record.sender === "admin") {
            const { data: booking } = await supabaseAdmin
              .from("bookings")
              .select("user_id")
              .eq("id", record.booking_id as string)
              .single();

            if (booking?.user_id) {
              await sendPush(
                `customer_${booking.user_id}`,
                "New message from garage",
                message,
                { type: "booking_chat", bookingId: record.booking_id },
              );
            }
          }
        }
        break;
      }

      // ── New fleet pickup request: notify admin; status change: notify fleet ──
      case "fleet_pickup_requests": {
        if (type === "INSERT") {
          const companyName = String(
            record.company_name ?? "A fleet operator",
          );
          const model = [record.vehicle_model, record.car_number].filter(Boolean).join(" ");
          await toGarageOrOps(
            record.assigned_to_admin_id == null ? null : String(record.assigned_to_admin_id),
            "New fleet pickup request",
            `${companyName} submitted a new pickup request${model ? ` for ${model}` : ""}.`,
            { type: "fleet_request", requestId: record.id },
          );
        } else if (type === "UPDATE") {
          const statusChanged =
            old_record && record.status !== old_record.status;

          if (statusChanged && record.fleet_user_id) {
            await sendPush(
              `fleet_${record.fleet_user_id}`,
              "Request update",
              `Your pickup request is now: ${record.status}.`,
              { type: "fleet_request", requestId: record.id },
            );
          }
        }
        break;
      }

      // ── Fleet <-> Admin chat: notify whichever side didn't send it ──
      case "fleet_chat_messages": {
        if (type === "INSERT") {
          const message = String(record.message ?? "");
          if (record.sender_type === "fleet") {
            await toGarageOrOps(
              await garageOf("fleet_pickup_requests", record.request_id),
              "New fleet message",
              message,
              { type: "fleet_chat", requestId: record.request_id },
            );
          } else if (record.sender_type === "admin") {
            const { data: reqRow } = await supabaseAdmin
              .from("fleet_pickup_requests")
              .select("fleet_user_id")
              .eq("id", record.request_id as string)
              .single();

            if (reqRow?.fleet_user_id) {
              await sendPush(
                `fleet_${reqRow.fleet_user_id}`,
                "New message from garage",
                message,
                { type: "fleet_chat", requestId: record.request_id },
              );
            }
          }
        }
        break;
      }

      // ── ReperiResolve: problem photos/video → your team sends a price ──
      // New request → admin. Price typed in → customer. Price accepted → admin.
      case "resolve_requests": {
        const car = String(record.vehicle_label ?? "a car");
        const cats = Array.isArray(record.categories) ? (record.categories as string[]).join(", ") : "";
        const what = cats || String(record.description ?? "").slice(0, 80) || "photos / video";
        const data = { type: "resolve_request", requestId: record.id };

        if (type === "INSERT") {
          await Promise.all([
            // Priced by your team in the CRM → WhatsApp the ops number.
            alertOps(
              "New ReperiResolve request",
              `${car}: ${what}. ${[record.customer_name, record.customer_phone].filter(Boolean).join(" · ")} Send them a price in the CRM.`,
            ),
            record.user_id
              ? sendPush(
                  `customer_${record.user_id}`,
                  "Request received",
                  "We're looking at your problem and will send you a fixed price soon.",
                  data,
                )
              : Promise.resolve(),
          ]);
        } else if (type === "UPDATE") {
          // New price, or the price note / photo changed.
          const priced =
            record.quoted_price != null &&
            (String(record.quoted_price) !== String(old_record?.quoted_price ?? "") ||
              String(record.quote_note ?? "") !== String(old_record?.quote_note ?? "") ||
              String(record.quote_image_path ?? "") !== String(old_record?.quote_image_path ?? ""));
          const accepted =
            record.status === "Accepted" && old_record?.status !== "Accepted";
          if (priced && record.user_id) {
            await sendPush(
              `customer_${record.user_id}`,
              "Your price is ready",
              `₹${Number(record.quoted_price) + Number(record.pickup_fee ?? 0)} to fix ${what.toLowerCase()} on your ${car}, pickup & drop included. Tap to accept.`,
              data,
            );
          }
          if (accepted) {
            const who = [record.customer_name, record.customer_phone].filter(Boolean).join(" · ");
            await alertOps(
              "ReperiResolve price accepted",
              `${who || "Customer"} accepted ₹${Number(record.quoted_price) + Number(record.pickup_fee ?? 0)} for ${car}. Arrange the pickup in the CRM.`,
            );
          }
        }
        break;
      }

      // ── Inspection visits (Doorstep Car Inspection / Vehicle Health Check) ──
      // Sent by the inspection_visit_notify DB trigger (inspection_visits.sql)
      // on every expert assignment and step change. Customer always; the
      // newly assigned delivery partner too.
      // ── New Vehicle Health Check (inspection_booking INSERT) ──
      // Sent by the inspection_booking_new_notify trigger (ops_alerts.sql).
      // Nobody is auto-assigned, so the ops number gets a WhatsApp to assign
      // an expert in the CRM. (Doorstep Car Inspection lives in `bookings`
      // and is covered by the bookings INSERT case above.)
      case "inspection_booking_new": {
        const kind = record.vehicle_type ? ` (${String(record.vehicle_type)})` : "";
        await alertOps(`New Vehicle Health Check${kind} needs an expert`, bookingDetails(record));
        break;
      }

      case "inspection_visit": {
        const stage = String(record.inspection_stage ?? "");
        const partner = record.delivery_partner_id == null ? "" : String(record.delivery_partner_id);
        const oldPartner = old_record?.delivery_partner_id == null ? "" : String(old_record.delivery_partner_id);
        const isHealthCheck = String((payload as unknown as Record<string, unknown>).source_table ?? "") === "inspection_booking";
        const name = isHealthCheck
          ? `Vehicle Health Check${record.vehicle_type ? ` (${record.vehicle_type})` : ""}`
          : String(record.package_name ?? "Car inspection")
            .toLowerCase().replace(/\b\w/g, (c) => c.toUpperCase());
        const data = { type: "inspection", bookingId: record.id, table: isHealthCheck ? "inspection_booking" : "bookings" };

        const customerMsg: Record<string, [string, string]> = {
          assigning: ["Finding your expert", `We're assigning an expert for your ${name}. We'll tell you who's coming.`],
          assigned: ["Expert assigned", `An expert has been assigned for your ${name}.`],
          on_the_way: ["Expert on the way", `Your expert is on the way for your ${name}.`],
          analyzing: ["Inspection started", "Your expert has started analyzing your car."],
          completed: ["Inspection complete", `Your ${name} is done. Tap to see the photos from your expert.`],
        };
        const msg = customerMsg[stage];
        const jobs: Promise<unknown>[] = [];
        if (msg && record.user_id) {
          jobs.push(sendPush(`customer_${record.user_id}`, msg[0], msg[1], data));
        }
        // New expert on this job → tell them.
        if (partner && partner !== oldPartner) {
          jobs.push(sendPush(
            `delivery_${partner}`,
            "New inspection visit",
            `${name} — open your dashboard for the address and time.`,
            data,
          ));
        }
        await Promise.all(jobs);
        break;
      }

      // ── PUC certificate uploaded (pollution_booking UPDATE) ──
      // The delivery partner uploads it on the delivery dashboard
      // (delivery_puc_certificate in supabase/puc_certificate.sql). Other
      // pollution_booking changes send nothing here, same as before.
      case "pollution_booking": {
        const path = String(record.certificate_path ?? "");
        const oldPath = String(old_record?.certificate_path ?? "");
        if (type === "UPDATE" && path && path !== oldPath && record.user_id) {
          const tillRaw = String(record.certificate_valid_till ?? "");
          const till = /^\d{4}-\d{2}-\d{2}/.test(tillRaw)
            ? new Date(`${tillRaw.slice(0, 10)}T00:00:00Z`).toLocaleDateString("en-IN", {
              day: "numeric",
              month: "short",
              year: "numeric",
              timeZone: "UTC",
            })
            : "";
          await sendPush(
            `customer_${record.user_id}`,
            oldPath ? "Your PUC certificate was updated" : "Your PUC certificate is ready",
            `Open My bookings to view or download it.${till ? ` Valid till ${till}.` : ""}`,
            { type: "puc_certificate", bookingId: record.id, table: "pollution_booking" },
          );
        }
        break;
      }

      default:
        console.log("Unhandled table in webhook payload:", table);
    }

    return new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  } catch (err) {
    console.error("notify-on-db-change error:", err);
    return new Response(
      JSON.stringify({ ok: false, error: String(err) }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }
});