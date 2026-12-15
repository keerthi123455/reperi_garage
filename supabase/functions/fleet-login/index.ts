// Verifies a fleet-manager login against the `fleet_users` table's
// bcrypt-hashed password column — the same fix as admin-login, applied to
// the fleet dashboard. The Flutter client used to run
// `.ilike('username', username).eq('password', password)` directly
// against the table, which only worked because the password was stored
// in plain text.

import { createClient } from "jsr:@supabase/supabase-js@2";
import bcrypt from "npm:bcryptjs@2.4.3";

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
    const { username, password } = await req.json();

    if (!username || !password) {
      return new Response(
        JSON.stringify({ error: "username and password are required" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const { data: fleetUser, error } = await supabaseAdmin
      .from("fleet_users")
      .select("id, company_name, username, password")
      .ilike("username", username)
      .maybeSingle();

    // Same generic message whether the username doesn't exist or the
    // password is wrong — don't let a caller enumerate valid usernames.
    const invalidResponse = () =>
      new Response(
        JSON.stringify({ success: false, error: "Invalid username or password" }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );

    if (error || !fleetUser || !fleetUser.password) {
      return invalidResponse();
    }

    const matches = bcrypt.compareSync(password, fleetUser.password);
    if (!matches) {
      return invalidResponse();
    }

    return new Response(
      JSON.stringify({
        success: true,
        fleetUser: {
          id: fleetUser.id,
          company_name: fleetUser.company_name,
          username: fleetUser.username,
        },
      }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ error: String(err) }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});
