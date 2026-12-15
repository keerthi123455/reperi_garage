// Step 1 of the garage/admin "forgot password" flow. Confirms an
// email+username pair belongs to a real admin row WITHOUT touching or
// exposing the password column. The Flutter client calls this before
// triggering a Supabase Auth email-OTP send, so a caller can't fish for
// which usernames/emails exist by just watching whether an OTP email
// arrives.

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
    const { email, username } = await req.json();

    if (!email || !username) {
      return new Response(
        JSON.stringify({ error: "email and username are required" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const { data: admin } = await supabaseAdmin
      .from("admin")
      .select("id")
      .eq("email", email)
      .eq("username", username)
      .maybeSingle();

    return new Response(
      JSON.stringify({ valid: !!admin }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ error: String(err) }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});
