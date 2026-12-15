import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

// Tables that store a customer's data keyed directly by `user_id`, with no
// files in Storage to clean up alongside them.
const USER_ID_TABLES = [
  "pollution_booking",
  "inspection_booking",
  "monthlywash_table",
  "detailing_bookings",
  "user_addresses",
  "battery_enquiries",
  "AIReport",
];

// How many full cleanup passes to try before giving up. A step that fails
// only because another row still points at it (a foreign key) succeeds on
// the next pass once that other row is gone.
const MAX_PASSES = 3;

// Pulls the object path out of a Supabase Storage public URL, e.g.
// ".../storage/v1/object/public/vehicle-photos/abc123.jpg" -> "abc123.jpg".
// Returns null for anything that isn't a public URL in that bucket (empty,
// already null, or unrelated).
function storagePath(url: unknown, bucket: string): string | null {
  if (typeof url !== "string" || !url) return null;
  const marker = `/storage/v1/object/public/${bucket}/`;
  const idx = url.indexOf(marker);
  if (idx === -1) return null;
  return url.slice(idx + marker.length);
}

// Every cleanup step's failure gets pushed here instead of being dropped —
// see the check right before auth.admin.deleteUser() below, which is what
// actually enforces "don't report success on a partial delete."
type StepError = { step: string; message: string };

async function removeStorageFiles(
  adminClient: ReturnType<typeof createClient>,
  bucket: string,
  paths: (string | null)[],
  errors: StepError[],
  step: string,
) {
  const clean = paths.filter((p): p is string => !!p);
  if (clean.length === 0) return;
  const { error } = await adminClient.storage.from(bucket).remove(clean);
  if (error) errors.push({ step, message: error.message });
}

// One full pass over everything the customer owns. Order matters: rows
// that point at other rows are deleted first (children before parents),
// so a foreign key never blocks a delete. Returns the steps that failed.
async function cleanupUserData(
  adminClient: ReturnType<typeof createClient>,
  userId: string,
): Promise<StepError[]> {
  const errors: StepError[] = [];

  // ── Unlink the profile from its active vehicle ──
  // profiles.active_vehicle_id points at a vehicle, and the profile itself
  // is only deleted at the very end — without this, deleting the vehicles
  // below is blocked by the profile still pointing at one of them.
  const { error: unlinkError } = await adminClient
    .from("profiles")
    .update({ active_vehicle_id: null })
    .eq("id", userId);
  if (unlinkError) {
    // Not fatal on its own — the profile delete at the end covers it —
    // just logged so it's visible if something else fails later.
    console.warn("unlink active_vehicle_id:", unlinkError.message);
  }

  // ── Vehicles + everything hanging off their bookings ──
  const { data: vehicles, error: vehiclesSelectError } = await adminClient
    .from("vehicles")
    .select("id, photo_url")
    .eq("user_id", userId);
  if (vehiclesSelectError) {
    errors.push({ step: "select vehicles", message: vehiclesSelectError.message });
  }

  const { data: bookings, error: bookingsSelectError } = await adminClient
    .from("bookings")
    .select("id")
    .eq("user_id", userId);
  if (bookingsSelectError) {
    errors.push({ step: "select bookings", message: bookingsSelectError.message });
  }

  const bookingIds = (bookings ?? []).map((b: { id: string }) => b.id);

  if (bookingIds.length > 0) {
    // Pickup/delivery condition-inspection reports and their photos.
    const { data: carInspections, error: carInspectionsSelectError } = await adminClient
      .from("car_inspections")
      .select("id")
      .in("booking_id", bookingIds);
    if (carInspectionsSelectError) {
      errors.push({ step: "select car_inspections", message: carInspectionsSelectError.message });
    }
    const carInspectionIds = (carInspections ?? []).map((c: { id: string }) => c.id);

    if (carInspectionIds.length > 0) {
      const { data: inspectionPhotos, error: inspectionPhotosSelectError } = await adminClient
        .from("inspection_photos")
        .select("photo_url")
        .in("inspection_id", carInspectionIds);
      if (inspectionPhotosSelectError) {
        errors.push({ step: "select inspection_photos", message: inspectionPhotosSelectError.message });
      }

      await removeStorageFiles(
        adminClient,
        "inspection-images",
        (inspectionPhotos ?? []).map((p: { photo_url: string }) =>
          storagePath(p.photo_url, "inspection-images")
        ),
        errors,
        "remove inspection-images files",
      );

      const { error: inspectionPhotosDeleteError } = await adminClient
        .from("inspection_photos")
        .delete()
        .in("inspection_id", carInspectionIds);
      if (inspectionPhotosDeleteError) {
        errors.push({ step: "delete inspection_photos", message: inspectionPhotosDeleteError.message });
      }
    }

    const { error: carInspectionsDeleteError } = await adminClient
      .from("car_inspections")
      .delete()
      .in("booking_id", bookingIds);
    if (carInspectionsDeleteError) {
      errors.push({ step: "delete car_inspections", message: carInspectionsDeleteError.message });
    }

    // Garage-uploaded stage photos on the booking timeline (from the
    // "MARK AS DONE" / stage-update flow).
    const { data: bookingUpdates, error: bookingUpdatesSelectError } = await adminClient
      .from("booking_updates")
      .select("photo_url")
      .in("booking_id", bookingIds);
    if (bookingUpdatesSelectError) {
      errors.push({ step: "select booking_updates", message: bookingUpdatesSelectError.message });
    }

    await removeStorageFiles(
      adminClient,
      "booking-images",
      (bookingUpdates ?? []).map((u: { photo_url: string }) =>
        storagePath(u.photo_url, "booking-images")
      ),
      errors,
      "remove booking-images files",
    );

    const { error: bookingUpdatesDeleteError } = await adminClient
      .from("booking_updates")
      .delete()
      .in("booking_id", bookingIds);
    if (bookingUpdatesDeleteError) {
      errors.push({ step: "delete booking_updates", message: bookingUpdatesDeleteError.message });
    }

    // Chat history and moderation records tied to these bookings.
    const { error: bookingChatsDeleteError } = await adminClient
      .from("booking_chats")
      .delete()
      .in("booking_id", bookingIds);
    if (bookingChatsDeleteError) {
      errors.push({ step: "delete booking_chats", message: bookingChatsDeleteError.message });
    }

    const { error: blockedChatsDeleteError } = await adminClient
      .from("blocked_chats")
      .delete()
      .in("booking_id", bookingIds);
    if (blockedChatsDeleteError) {
      errors.push({ step: "delete blocked_chats", message: blockedChatsDeleteError.message });
    }

    const { error: chatReportsDeleteError } = await adminClient
      .from("chat_reports")
      .delete()
      .in("booking_id", bookingIds);
    if (chatReportsDeleteError) {
      errors.push({ step: "delete chat_reports", message: chatReportsDeleteError.message });
    }
  }

  const { error: bookingsDeleteError } = await adminClient
    .from("bookings")
    .delete()
    .eq("user_id", userId);
  if (bookingsDeleteError) {
    errors.push({ step: "delete bookings", message: bookingsDeleteError.message });
  }

  // Cancellation records are keyed by user_id directly, independent of
  // the booking rows above.
  const { error: cancellationsDeleteError } = await adminClient
    .from("booking_cancellations")
    .delete()
    .eq("user_id", userId);
  if (cancellationsDeleteError) {
    errors.push({ step: "delete booking_cancellations", message: cancellationsDeleteError.message });
  }

  // Claim documents (6 separate uploads per claim), then the claim rows —
  // BEFORE vehicles, since a claim points at the vehicle it's filed for.
  const { data: claims, error: claimsSelectError } = await adminClient
    .from("claim_table")
    .select(
      "rc_copy_url, driving_license_url, owner_aadhaar_url, owner_pan_url, insurance_copy_url, damage_photo_url"
    )
    .eq("user_id", userId);
  if (claimsSelectError) {
    errors.push({ step: "select claim_table", message: claimsSelectError.message });
  }

  const claimDocPaths = (claims ?? []).flatMap(
    (c: Record<string, string | null>) => [
      storagePath(c.rc_copy_url, "insurance-documents"),
      storagePath(c.driving_license_url, "insurance-documents"),
      storagePath(c.owner_aadhaar_url, "insurance-documents"),
      storagePath(c.owner_pan_url, "insurance-documents"),
      storagePath(c.insurance_copy_url, "insurance-documents"),
      storagePath(c.damage_photo_url, "insurance-documents"),
    ],
  );
  await removeStorageFiles(
    adminClient,
    "insurance-documents",
    claimDocPaths,
    errors,
    "remove insurance-documents files",
  );
  const { error: claimsDeleteError } = await adminClient
    .from("claim_table")
    .delete()
    .eq("user_id", userId);
  if (claimsDeleteError) {
    errors.push({ step: "delete claim_table", message: claimsDeleteError.message });
  }

  // Everything else keyed directly by user_id — also BEFORE vehicles,
  // since pollution / inspection / monthly wash / detailing bookings each
  // point at a vehicle.
  for (const table of USER_ID_TABLES) {
    const { error: tableDeleteError } = await adminClient
      .from(table)
      .delete()
      .eq("user_id", userId);
    if (tableDeleteError) {
      errors.push({ step: `delete ${table}`, message: tableDeleteError.message });
    }
  }

  // Vehicle photos, then the vehicles themselves — now that nothing above
  // still points at them.
  await removeStorageFiles(
    adminClient,
    "vehicle-photos",
    (vehicles ?? []).map((v: { photo_url: string | null }) =>
      storagePath(v.photo_url, "vehicle-photos")
    ),
    errors,
    "remove vehicle-photos files",
  );
  const { error: vehiclesDeleteError } = await adminClient
    .from("vehicles")
    .delete()
    .eq("user_id", userId);
  if (vehiclesDeleteError) {
    errors.push({ step: "delete vehicles", message: vehiclesDeleteError.message });
  }

  const { error: profileDeleteError } = await adminClient
    .from("profiles")
    .delete()
    .eq("id", userId);
  if (profileDeleteError) {
    errors.push({ step: "delete profiles", message: profileDeleteError.message });
  }

  return errors;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return new Response(
        JSON.stringify({ error: "Missing Authorization header" }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const userClient = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
      global: { headers: { Authorization: authHeader } },
    });

    const { data: userData, error: userError } = await userClient.auth.getUser();

    if (userError || !userData?.user) {
      return new Response(
        JSON.stringify({ error: "Invalid or expired session" }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const userId = userData.user.id;
    const adminClient = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

    // Run the cleanup, and if any step failed, run it again — each pass
    // clears more of the rows that were blocking the others. Deleting the
    // auth user at the end is still gated on a pass finishing with zero
    // errors — a customer told "your account is deleted" while rows/files
    // are still sitting in the database is exactly the failure mode
    // Apple's account-deletion requirement (5.1.1(v)) is about.
    let errors: StepError[] = [];
    for (let pass = 1; pass <= MAX_PASSES; pass++) {
      errors = await cleanupUserData(adminClient, userId);
      if (errors.length === 0) break;
      // Shows up in Edge Functions → delete-account → Logs.
      console.error(
        `delete-account pass ${pass}/${MAX_PASSES} for ${userId} failed:`,
        JSON.stringify(errors),
      );
      if (pass < MAX_PASSES) {
        await new Promise((resolve) => setTimeout(resolve, 400 * pass));
      }
    }

    if (errors.length > 0) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "Some of your data could not be deleted. Your account has not been removed — please try again.",
          details: errors,
        }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const { error: deleteAuthError } = await adminClient.auth.admin.deleteUser(userId);

    if (deleteAuthError) {
      console.error(`delete-account auth delete for ${userId} failed:`, deleteAuthError.message);
      return new Response(
        JSON.stringify({ error: "Failed to delete auth user", details: deleteAuthError.message }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    return new Response(
      JSON.stringify({ success: true }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  } catch (err) {
    console.error("delete-account unexpected error:", String(err));
    return new Response(
      JSON.stringify({ error: "Unexpected error", details: String(err) }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  }
});