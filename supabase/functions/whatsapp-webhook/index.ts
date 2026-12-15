// supabase/functions/whatsapp-webhook/index.ts
// Receives WhatsApp Cloud API webhooks: verification handshake (GET)
// and message/status events (POST). Deploy with --no-verify-jwt because
// Meta does not send a Supabase JWT.

const VERIFY_TOKEN = Deno.env.get("WHATSAPP_VERIFY_TOKEN") ?? "";
const APP_SECRET = Deno.env.get("WHATSAPP_APP_SECRET") ?? "";

async function verifySignature(body: string, header: string | null): Promise<boolean> {
  // Meta signs each POST body with your App Secret: "sha256=<hex>"
  if (!APP_SECRET || !header?.startsWith("sha256=")) return false;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(APP_SECRET),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(body));
  const expected = [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, "0")).join("");
  const received = header.slice("sha256=".length);
  if (expected.length !== received.length) return false;
  let diff = 0;
  for (let i = 0; i < expected.length; i++) diff |= expected.charCodeAt(i) ^ received.charCodeAt(i);
  return diff === 0;
}

Deno.serve(async (req) => {
  const url = new URL(req.url);

  // 1. Verification handshake (run once when you click "Verify and save")
  if (req.method === "GET") {
    const mode = url.searchParams.get("hub.mode");
    const token = url.searchParams.get("hub.verify_token");
    const challenge = url.searchParams.get("hub.challenge");
    if (mode === "subscribe" && VERIFY_TOKEN && token === VERIFY_TOKEN) {
      return new Response(challenge ?? "", { status: 200 });
    }
    return new Response("Forbidden", { status: 403 });
  }

  // 2. Incoming messages and delivery/read status updates
  if (req.method === "POST") {
    const raw = await req.text();

    if (!(await verifySignature(raw, req.headers.get("x-hub-signature-256")))) {
      return new Response("Invalid signature", { status: 401 });
    }

    let payload: any;
    try {
      payload = JSON.parse(raw);
    } catch {
      return new Response("Bad JSON", { status: 400 });
    }

    for (const entry of payload.entry ?? []) {
      for (const change of entry.changes ?? []) {
        const value = change.value ?? {};

        // Delivery status: sent / delivered / read / failed
        for (const status of value.statuses ?? []) {
          console.log("wa_status", JSON.stringify({
            id: status.id,
            status: status.status,
            recipient: status.recipient_id,
            errors: status.errors ?? null,
          }));
        }

        // Customer replies (e.g. STOP to unsubscribe)
        for (const msg of value.messages ?? []) {
          console.log("wa_inbound", JSON.stringify({
            from: msg.from,
            type: msg.type,
            text: msg.text?.body ?? null,
          }));
        }
      }
    }

    // Always return 200 quickly, or Meta will retry and may disable the webhook
    return new Response("EVENT_RECEIVED", { status: 200 });
  }

  return new Response("Method not allowed", { status: 405 });
});