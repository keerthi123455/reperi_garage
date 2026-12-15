// Checks whether an email belongs to a real, currently-registered customer
// account before the Flutter client triggers a password-reset email — the
// same "verify first, then send" shape admin-verify-identity already uses
// for the garage/admin forgot-password flow. Needed because
// auth.resetPasswordForEmail() always resolves successfully from the
// client regardless of whether the email is registered (Supabase's
// deliberate anti-enumeration behavior) — which meant a customer who
// deleted their account (delete-account/index.ts actually removes the
// auth.users row via admin.deleteUser) still saw "check your email for
// the reset link" for that same address, with no email ever arriving and
// no way to tell the two cases apart.
//
// Uses the service-role client's admin.generateLink with type "recovery",
// which Supabase only succeeds on for an email with an existing auth.users
// row — it's the documented way to check existence without a plain
// user-lookup endpoint. The generated link/token itself is discarded; on
// a "registered" response the client still calls the normal (anon-key)
// resetPasswordForEmail so the actual email goes out through Supabase's
// own configured mail delivery, not reinvented here.

import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const supabaseAdmin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const { email } = await req.json();

    if (!email || typeof email !== "string") {
      return new Response(
        JSON.stringify({ error: "email is required" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const { error } = await supabaseAdmin.auth.admin.generateLink({
      type: "recovery",
      email,
    });

    return new Response(
      JSON.stringify({ registered: !error }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ error: String(err) }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});
