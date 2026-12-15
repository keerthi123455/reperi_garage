# Supabase folder — what's here and how to deploy (15 Dec 2026)

## What's in this folder
All 22 live Edge Functions + every shared file they use. All 22 build cleanly,
and each has its verify_jwt setting in config.toml.

    functions/_shared/booking.ts           (booking-api, razorpay-webhook, fleet-inspection,
                                            invoice-api, subscription-reminders)
    functions/_shared/invoice.ts           (crm-api, invoice-api)
    functions/_shared/invoice_pdf.ts       (used by invoice.ts)
    functions/_shared/invoice_fonts.ts     (used by invoice_pdf.ts, fleet_inspection.ts)
    functions/_shared/fleet_inspection.ts  (fleet-inspection)

smooth-responder starts from generate-otp.ts (not index.ts) — set in config.toml.

Taken from the live project (exact copies, 15 Dec): admin-login,
admin-reset-password, admin-verify-identity, customer-verify-email,
delete-account, fleet-login, fleet-reset-password, fleet-verify-identity,
whatsapp-webhook, smooth-responder, crm-api (live was newer than GitHub —
admin code email via Resend SMTP), fleet-inspection, and the 4 invoice /
fleet shared files.

New changes (not live until you deploy): _shared/booking.ts (add-ons: pay one /
pay all / pay at delivery), booking-api, notify-on-db-change (PUC certificate +
COD add-on alerts), obd-report/analyse.ts (OBD fix for newer AI models).

## Step 1 — SQL first (SQL editor, once, in this order; add-only, safe to re-run)
1. `puc_certificate.sql`
2. `addon_cod.sql`
booking-api's "pay at delivery" needs the column from addon_cod.sql.

## Step 2 — Back up what's live and compare (from the repo folder in VS Code)
    npx supabase login
    mkdir ../reperi_live
    npx supabase functions download --use-api --remote=rmvxqjyoqfinbrpubsvp --workdir ../reperi_live
    git diff --no-index --stat ../reperi_live/supabase/functions supabase/functions

../reperi_live is now a backup of every live function. In the diff list, these
are EXPECTED (they're the new changes): _shared/*, booking-api,
notify-on-db-change, obd-report/analyse.ts. If any OTHER function shows up,
live has something GitHub doesn't — stop and copy that file from
../reperi_live into this folder first (or send it to Claude).

## Step 3 — Deploy all 22 at once
    npx supabase functions deploy --use-api --remote=rmvxqjyoqfinbrpubsvp --jobs 4

It asks "Deploy 22 Functions … ?" → type y.
NEVER add --prune (it deletes live functions that aren't in this folder).

Deploy just one:
    npx supabase functions deploy booking-api --use-api --remote=rmvxqjyoqfinbrpubsvp

## From now on
Edit functions here in VS Code → deploy → commit and push. Don't edit in the
Supabase dashboard any more, or GitHub falls behind again (that's what happened
with crm-api and obd-report).
