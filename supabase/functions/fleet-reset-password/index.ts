// Step 2 of the fleet "forgot password" flow — mirrors
// admin-reset-password, but against `fleet_users`. Requires the JWT from
// a Supabase Auth email-OTP session the client already verified for this
// email (see fleet_login_sheet.dart), re-derives the email from that JWT
// itself (never trusts client-supplied email), then hashes and writes the
// new password with bcrypt.

import { createClient } from "jsr:@supabase/supabase-js@2";
import bcrypt from "npm:bcryptjs@2.4.3";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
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
    const authHeader = req.headers.get("Authorization") ?? "";
    const jwt = authHeader.replace(/^Bearer /i, "");

    if (!jwt) {
      return new Response(
        JSON.stringify({ error: "Missing verified session — complete the email code step first" }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const supabaseAsCaller = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
      global: { headers: { Authorization: `Bearer ${jwt}` } },
    });
    const { data: userData, error: userError } = await supabaseAsCaller.auth.getUser(jwt);

    if (userError || !userData?.user?.email) {
      return new Response(
        JSON.stringify({ error: "Could not verify the email-code session — please retry" }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const verifiedEmail = userData.user.email;
    const { username, newPassword } = await req.json();

    if (!username || !newPassword || newPassword.length < 6) {
      return new Response(
        JSON.stringify({ error: "username and a newPassword of at least 6 characters are required" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const { data: fleetUser, error: lookupError } = await supabaseAdmin
      .from("fleet_users")
      .select("id")
      .eq("email", verifiedEmail)
      .eq("username", username)
      .maybeSingle();

    if (lookupError || !fleetUser) {
      return new Response(
        JSON.stringify({ error: "Email and username do not match a fleet account" }),
        { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const hashed = bcrypt.hashSync(newPassword, 10);

    await supabaseAdmin
      .from("fleet_users")
      .update({ password: hashed })
      .eq("id", fleetUser.id);

    return new Response(
      JSON.stringify({ success: true }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ error: String(err) }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});
