// Step 2 of the garage/admin "forgot password" flow. The Flutter client
// gets here only after it has proven the requester actually owns the
// admin's registered email address, by completing a Supabase Auth
// email-OTP challenge for that address (see login_screen.dart). That OTP
// verification hands back a short-lived Supabase session — this function
// requires that session's JWT in the Authorization header, re-derives the
// email from the JWT itself (never trusts an email the client just
// types), and only then looks up the admin row and updates its password.
//
// The new password is hashed with bcrypt before it's written — the
// `admin` table used to store plain text, which is what this whole flow
// (plus admin-login and admin-verify-identity) replaces.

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

    // Verifying the caller's own OTP-issued JWT only needs the anon key.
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

    const { data: admin, error: lookupError } = await supabaseAdmin
      .from("admin")
      .select("id")
      .eq("email", verifiedEmail)
      .eq("username", username)
      .maybeSingle();

    if (lookupError || !admin) {
      return new Response(
        JSON.stringify({ error: "Email and username do not match a garage account" }),
        { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const hashed = bcrypt.hashSync(newPassword, 10);

    await supabaseAdmin
      .from("admin")
      .update({ password: hashed })
      .eq("id", admin.id);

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
