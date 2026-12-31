# Implementation Backlog

Features the `/consultancy` page now describes as available. The page should not go live until these ship.

## 1. Scheduled maintenance automation

Recurring maintenance tasks generate automatically and notify the assigned team. No recurring or scheduled maintenance capability exists yet.

- Page references: `client/pages/ConsultancyLandingPage.tsx` (Day-to-day operations service area, Set up and train step)

## 2. Automated notifications across task flows

Notifications for assignments, evidence requirements, completions, and overdue items. Notification creation exists only in part today (for example, complaints in `TasksPage.tsx`).

- Page references: `client/pages/ConsultancyLandingPage.tsx` (Day-to-day operations service area, Set up and train step)

## 3. Live, team-level insights on `/management`

Replace hard-coded sample metrics on `/management` with live data from tasks, reviews, and records, and add team-level performance views.

- Page references: `client/pages/ConsultancyLandingPage.tsx` (approach paragraph, Performance column, Measured with care section)

## 4. Free trial

The `/consultancy` hero button reads "Start free trial" and links to `/register`.

Implemented:

- Trial record created when a guest, manager, or external vendor profile is saved (`supabase/migrations/20261215100000_account_free_trials.sql`). Internal staff get no trial.
- Countdown banner in the last 3 days, plus read-only and archived notices (`client/components/layout/FreeTrialBanner.tsx`).
- 15-minute Firebase sweep (`functions/src/accountFreeTrials.ts`, `accountFreeTrialsSweep`) that marks expired trials read-only, archives read-only accounts 30 days later, and sends the 3-day reminder and ended email through Brevo. Each notice moves `pending → sending → sent` on its trial row. A claim older than 10 minutes returns to `pending` for retry, so a crash can delay a notice but not lose it. A duplicate is still possible if Brevo accepts a send and the final `sent` write keeps failing. Each notice gets three attempts; a permanent Brevo rejection (4xx other than 429) marks it `failed` immediately. A profile without an email is skipped and retried on later sweeps. An email change in Supabase Auth syncs to `user_profiles` (`supabase/migrations/20261215120000_sync_user_profile_email.sql`), which resets that user's `failed` notices to `pending`. After fixing a systemic cause (sender config, API key, template), raise `TRIAL_EMAIL_RESET_VERSION` in the functions env and redeploy; the next sweep requeues every `failed` reminder and ended notice once, and `trial_email_reset_state.applied_version` records that the version was applied.
- Postgres fallback (`supabase/migrations/20261215110000_account_free_trials_schedule.sql`) runs every 15 minutes through pg_cron and only changes status for trials or read-only accounts Firebase has missed for 30 minutes. It sends no email, so ended notices wait for Firebase to recover.

Still missing:

- `client/pages/BillingPlansPage.tsx` still shows placeholder upgrade alerts. No plan purchase or card capture exists yet.
- Read-only status only shows a banner. Writes are not blocked at the data layer.
- Existing accounts created before this change have no trial record and are not affected.
- Deployment needs the Firebase secrets `SUPABASE_SERVICE_ROLE_KEY` and `BREVO_API_KEY`, the env values `SUPABASE_URL`, `BREVO_SENDER_EMAIL`, `BREVO_SENDER_NAME`, and `PUBLIC_APP_URL`, and creates one Cloud Scheduler job for `accountFreeTrialsSweep`. Google gives 3 free Cloud Scheduler jobs per billing account.
- `PUBLIC_APP_URL` is the origin users open in the browser for the live web app (for example `https://yourdomain.com`), with no trailing slash or path. It is separate from `SUPABASE_URL` (database API) and `VITE_SUPABASE_URL` (frontend backend address). Earlier Firebase functions did not read it, so a working earlier deployment does not prove it is set. Find it from the live site's address bar or the custom domain in the hosting dashboard. The Vercel address in `client/lib/authRedirect.spec.ts` is a test fixture and is not confirmed as production. Set it in `functions/.env.<firebase-project-id>` and redeploy. The reminder and ended emails link to `${PUBLIC_APP_URL}/billing/plans`, which is still a placeholder.

Deferred (not required for the trial sweep to work):

- Cloud Logging alert for sweep failures. Optional and console-only, done once after `firebase deploy --only functions`. Open Logs Explorer at console.cloud.google.com/logs with the Firebase project selected, then run:

  ```
  resource.type="cloud_run_revision"
  resource.labels.service_name="accountfreetrialssweep"
  severity>=ERROR
  SEARCH("Free trial")
  ```

  The query is pasted into Logs Explorer and is not code in the repo. Firebase v2 functions run on Cloud Run, which is why it uses `cloud_run_revision`. The service only appears after `accountFreeTrialsSweep` has been deployed. Confirm the service name in the resource dropdown if the query returns nothing. Create a log-based counter metric named `trial_sweep_failures`, then create a Cloud Monitoring alert policy on it: sum over 1 hour above 5, with email notification, named "Trial Email Failures". Pricing for user-defined metrics and alert policies was not checked against the live billing page.
- Enforce read-only at the data layer for `read_only` trial accounts. Currently only the banner shows.
- Archived account deletion: either implement the 30-day deletion job or change the ended email wording so it no longer promises deletion.
- Build `/billing/plans` to replace the placeholder in `client/pages/BillingPlansPage.tsx`.

Agreed terms:

- 14-day free trial. No card at signup. All features available.
- About 3 days before expiry: a live countdown shows the time remaining, with a prompt such as "Choose a plan that works for you". The user enters card details during plan selection. Send an email at the same time.
- Email before expiry.
- If the trial ends without a paid plan: email that the account is disabled and content is read-only. Deletion is scheduled for 30 days later, and the user can reactivate by choosing a plan to continue their work.
- User-facing copy says data is deleted at the 30-day mark. Stored data is retained as archived in the database or storage.

Existing infrastructure to build on:

- Email: Brevo, used in `functions/src/index.ts`.
- Payments: Flutterwave, used in `server/routes/flutterwave.ts`. Confirm recurring or tokenised card support before design.
- Scheduling: `pg_cron`, used in `supabase/migrations/20261117100000_books_fx_refresh_schedule.sql`.

Account rules:

- Hotel manager accounts (the organization) get the free trial and then paid plans. Hotel tiers include a generous number of staff seats per tier.
- External vendor accounts (plumbers, contractors, suppliers) are separate business accounts with their own tiers. They also get the 14-day free trial and then pay.
- Guest accounts are separate paid accounts with their own tiers. They also get the 14-day free trial and then pay.
- Internal hotel staff (chefs, waiters, and similar) do not pay or get a trial. They operate under their hotel's plan.
- Archived data is kept in Supabase indefinitely, like other data. Retention must match the privacy notice.

Open questions and recommendations:

- Flutterwave card storage: not confirmed. No tokenisation or recurring-charge code exists in the repo (searched `server/routes/flutterwave.ts` and the TypeScript sources). Recommendation: verify with Flutterwave's documentation or support that card tokens or payment plans are available for the account before designing the billing flow. If they are not, plan for the user to re-enter the card or pay manually at each renewal.
- Pre-expiry email timing: recommendation is one pre-expiry email sent at the three-day mark, alongside the countdown and plan prompt. Send a second email when the trial ends to tell the user the account is now read-only and scheduled for deletion in 30 days. Confirm this before building.
- Staff seats and vendor limits: not yet defined. Recommendation: set hotel tiers by staff seat count (for example, a small tier that covers a typical property's management and key staff, with higher tiers adding more seats), and set vendor and guest tiers by the number of active business users or jobs. Set the exact numbers when pricing is decided.

- Page references: `client/pages/ConsultancyLandingPage.tsx` (hero primary button)

## 5. Relabel "Worker" as "Team"

Replace user-visible "Worker" wording with "Team" on `/register` and elsewhere. Decide first whether this is copy-only (keeping the internal `worker` role value and routes) or a full role and schema rename with migration.

- Page references: none on the landing page. Affects `client/pages/RegisterPage.tsx` (role cards around lines 599–623) and other user-facing copy.

## 6. Receipt OCR model maintenance

- Replace the primary receipt model `gemini-3.1-flash-lite` in `RECEIPT_MODELS` (`functions/src/index.ts`) before its earliest shutdown date of May 7, 2027. Google recommends `gemini-3.5-flash-lite` as the replacement. Test extraction on sample receipts before switching, since the newer model's default thinking level differs.
- Remove `temperature: 0` from `extractReceipt` in `functions/src/index.ts`. Gemini 3.8 Flash ignores it, so the setting has no effect. Optional cleanup.

## 7. Books: deferred bookkeeping items

Deferred from the invoice lifecycle work. Sent, paid, and void for manual sales invoices, payment-date posting, and consolidated Payables are in place.

- Partial payments on sales invoices and bills. Today an invoice or bill is paid in full on one date (`update_books_invoice_status` and `record_books_expense_payment`). Adding partial payments needs payment rows and a per-document balance.
- Receivable and payable aging reports. The Books overview shows totals and an overdue count only; there is no bucketed report by days outstanding.
- Bank-import matching. `client/pages/BooksBankImports.tsx` stages imported rows for review but does not match them to invoices or bills.
- Invoices paid before the payment-date change post their payment on the invoice issue date. Decide whether to correct those journal entries, which are immutable, by posting adjusting entries.
- Retiring a tax rate blocks later status changes on invoices that use it. `apply_books_invoice_tax` rechecks the rate on every update, so `update_books_invoice_status` fails for those invoices until the rate or invoice is reviewed.

## 8. Storage and database security hardening

Covers the Backblaze B2 bucket (attachments, receipts, bank imports, event and menu images) and the Supabase Postgres database. Items under "Current state" describe the repo as it stands. Everything else is still to do.

Current state:

- Browser uploads go through the `upload-to-b2` Supabase Edge Function (`client/lib/b2Upload.ts`). The client builds the object key as `<folder>/<Date.now()>-<original file name>` and sends its own `contentType`. That function's source is not in `supabase/functions/` in this repo, so its checks cannot be confirmed here. The same applies to `process-new-video` and `delete-from-b2`.
- The only size and type checks found are client-side. Books receipts accept JPG, PNG, WEBP, and PDF by extension, capped at 5 MB (`client/pages/BooksReceipts.tsx`). Bank CSVs are capped at 5 MB. Generic uploads default to 50 MB (`client/components/FileUploadZone.tsx`). Several inputs accept `image/*`, which includes SVG.
- No magic-byte checks, malware scanning, or quarantine step was found.
- Some attachment views render `b2_url` directly in `<img src>` (`client/components/EvidenceGallery.tsx`, `client/pages/tasks/components/ReportsTab/WorkerReportForm.tsx`), which suggests public read on at least part of the bucket. The download endpoints `createAttachmentDownloadUrl` and `createBooksDocumentDownloadUrl` in `functions/src/index.ts` issue 300-second signed URLs and sanitize the download filename. Confirm the bucket's visibility setting in the B2 console.
- Backblaze keys are held in Firebase function secrets, not in the browser. The function log sanitizer redacts secret values (`functions/src/index.ts`).
- Bank-import file fetches are limited to hosts matching `B2_ENDPOINT` or `B2_PUBLIC_URL` (`readImportFile` in `functions/src/index.ts`).
- Receipt OCR output is requested with a response schema and checked by `receiptProblems`.
- Rate limiting exists only for hotel bookings (`consume_hotel_booking_rate_limit`). Uploads have none.
- App database access goes through supabase-js and RPCs, which use parameterized queries. No SQL built from request data was found. Dynamic SQL appears only in migrations and takes no user input.
- The only `dangerouslySetInnerHTML` in the client is a chart style block in `client/components/ui/chart.tsx`, which contains no user data.

Storage (B2), in priority order:

1. Server-generated object keys. The upload function creates the key itself (a random UUID plus an extension chosen from the validated type) and stores the original filename only in the database. It never trusts the client's filename or `contentType`, and it checks that the caller belongs to the target organization for that folder.
2. Validate content, not names. Check magic bytes on the server and allow only the types each feature needs. Reject SVG, HTML, JavaScript, Windows executables, and macro-enabled Office formats (`.docm`, `.xlsm`, `.pptm`) unless a feature requires them. Enforce size limits on the server by counting streamed bytes, not only the declared length. Images are a risk too. SVG can carry script and event handlers, image decoders have had memory-corruption bugs, a file can be a valid image and also valid HTML (a polyglot), and EXIF or XMP metadata can contain GPS coordinates or unsafe text. For images, re-encode on the server into a new file, which strips metadata and polyglot payloads, and enforce pixel and byte limits before decoding. Archives (zip, tar) can contain zip bombs, path traversal ("zip slip"), and nested archives that hide content from scanners. Reject archives unless a feature needs them; if one is needed, extract with limits on file count, total size, and paths. Office files can carry macros, external links, and embedded objects. PDFs can embed JavaScript and other files. Accept PDFs and Office files only where a feature needs them, scan them like any other upload, and never render them inline on the app's origin.
3. Malware scanning before access. Store new uploads with `scan_status = 'pending'`, or under a quarantine prefix. Mark them `clean` only after scanning, and serve only clean objects. Neither Backblaze B2 nor Supabase Storage provides upload content scanning in its official documentation, so this step must be built in this project. Use B2 Event Notifications (HTTP POST on object creation) to start a scanner worker for each new upload, rather than polling the bucket. Candidate scanners include self-hosted ClamAV (open source, signature-based) or a managed scanning service; confirm availability and pricing first. Re-scan stored objects when signatures update. A signature scan catches only known threats, so keep the other controls in this list. An unofficial third-party audit claims Backblaze scans files for malware; that is not in Backblaze's docs. Ask Backblaze support in writing before relying on it.
4. Private bucket by default. Serve only images that must be public (for example, menu and event images) through a CDN or custom domain. Everything else goes through short-lived signed URLs with an ownership check. Keep attachment disposition for document downloads, as `signDownloadUrl` already does.
5. Safe serving headers. Serve user files with `X-Content-Type-Options: nosniff` and the stored `Content-Type`. Use `Content-Disposition: attachment` for non-image files. Set a Content Security Policy on the app so a malicious file cannot run script in the app's origin.
6. Least-privilege B2 application key. Create a key limited to this one bucket, with only the capabilities the functions need. Do not use a master key. Rotate keys on a schedule and after any suspected leak. Restrict bucket CORS to the app origin.
7. Recovery from ransomware or accidental deletion. Turn on file versioning, and evaluate Object Lock so versions cannot be deleted for a set period. Add lifecycle rules that keep old versions for a defined retention. Make application deletes soft: mark the database row deleted and let the object expire later, so a compromised account cannot erase files in one step. Keep a separate copy of critical data in another bucket or provider with separate credentials.
8. Integrity. Store a SHA-256 hash for each object at upload, and verify it on sensitive reads such as Books invoices and receipts.
9. Quotas and rate limits. Limit uploads per user and per organization per hour, and cap total storage per organization. Reuse the pattern of `consume_hotel_booking_rate_limit`.
10. Tracking code in the B2 web console. Reports say tracking code runs inside the signed-in B2 file browser. If it receives object paths, filenames and folder names reach a third party whenever staff open the console. Limit console access to named staff with MFA, keep sensitive details out of filenames (item 1 already removes client-supplied names), and confirm the claim with Backblaze in writing before relying on it.
11. Supabase Storage bucket limits. The repo does not store files in Supabase Storage (`client/lib/b2Upload.ts` replaces it), so this applies only if a feature moves files there. In that case, set the bucket's allowed MIME types and maximum file size in Supabase as a second layer behind the upload function's checks.

Database (Supabase Postgres), in priority order:

1. RLS on every exposed table. Find tables without RLS with `select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;`. Review each result. Any table the browser can reach needs policies.
2. Pin the search path on every `SECURITY DEFINER` function. Find the ones that lack it with `select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.prosecdef and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%');`.
3. Revoke public execute on server-only functions. Functions such as `consume_hotel_booking_rate_limit` should not be executable by `anon` or `authenticated`.
4. Column-level guards for sensitive fields. Policies work per row, so a trigger is needed to restrict column changes. `special_event_about_creator_only` (`supabase/migrations/20261231140000_special_event_about_creator_only.sql`) and `special_event_currency_precision` show the pattern.
5. Keep secrets out of the browser. Only the anon key belongs in the client bundle. The service role key stays in server and function secrets. Scan the built bundle for `service_role` before each release.
6. Length and format limits. Add length checks to user-entered text fields (for example, `about`, descriptions, and names) so one record cannot store megabytes of text.
7. Backups and access. Confirm the Supabase plan includes daily backups and point-in-time recovery, and test a restore. Require MFA for every dashboard account with production access. Log changes to membership roles and permissions.
8. No antivirus layer is needed in Postgres. Keep file bytes in B2 and store only metadata in the database: object key, SHA-256 hash, size, detected type, and `scan_status`. Binary file content stored in the database would be copied into every backup and would bypass the scanning step above.
9. Supabase Storage "PickBucket" issue. A Supabase Storage issue named "PickBucket" was reported, and its details and fix status are not verified here. The repo does not use Supabase Storage for files, so exposure may be limited, but confirm rather than assume. Check Supabase's official security notices, confirm the hosted project's Storage service is patched, and for any self-hosted Storage deployment confirm the running version includes the fix.

Content poisoning and injection:

1. Treat OCR and document text as untrusted. Values extracted from receipts and bank imports are data only. Check types, ranges, and currency before posting, and keep a human confirmation step for any entry that changes the ledger. Document text must never drive a query, a tool call, or a follow-up instruction to the model (prompt injection).
2. CSV formula injection. Bank descriptions and any CSV export should prefix cells that start with `=`, `+`, `-`, or `@` with a single quote, so spreadsheet apps do not run them as formulas.
3. Output encoding. React escapes text by default. Do not add `dangerouslySetInnerHTML` for user content. If rich text is ever needed, sanitize it with an allowlist sanitizer such as DOMPurify. Escape values inserted into Brevo email templates.
4. Server-side enforcement. Client validation is advisory. Every browser write must pass RLS, and every function must check the caller's organization and role itself.

Operations:

1. Dependency and secret scanning. Run `npm audit` and a secret scanner such as gitleaks in CI.
2. Incident runbook. For suspected ransomware or a leaked key: revoke the B2 key, rotate Supabase and Firebase secrets, stop new uploads, restore from B2 versions or the separate copy, and use point-in-time recovery for database damage. Write the runbook and test it once.
3. External penetration test before launch, covering upload handling, signed URL access, and RLS.

Verify before marking any upload item done: review the deployed `upload-to-b2`, `process-new-video`, and `delete-from-b2` code, since this repo does not contain it.

## 9. Application, API, and platform security

Covers everything outside storage and the database: the Express API in `server/`, the Firebase functions in `functions/`, hosting configuration, the browser client, authentication, payments, and integrations. Storage and database items are in section 8.

Current state (from the repo):

Strengths:

- Secrets stay out of git. `.gitignore` excludes `.env` and `.env.*` and keeps `.env.example`. A scan of tracked files found no Stripe, AWS, Flutterwave, JWT, or private-key patterns. The Books webhook secret is stored in Supabase Vault (`supabase/migrations/202604_books_webhook_secret.sql`).
- Payment webhooks call the provider's verify endpoint before confirming anything (`handleFlutterwaveWebhook` in `server/routes/flutterwave.ts`, `handleSpecialEventWebhook` in `server/routes/specialEvents.ts`). `assertTransactionMatches` checks the provider's transaction against the stored attempt. A forged webhook alone cannot mark a booking paid.
- The hotel booking webhook compares `verif-hash` with `timingSafeEqual` (`server/routes/hotelBookings.ts:527`).
- Ticket tokens combine two `gen_random_uuid()` values (`supabase/migrations/20260922120000_special_event_ticketing.sql:85`). Server secrets use `randomBytes(32)`.
- Platform admin bootstrap requires a confirmed email on an allowlist and can be claimed once (`claim_platform_admin_bootstrap`, `supabase/migrations/20261006100000_platform_hotel_onboarding.sql:40`).
- Post-login redirects pass through `getSafeReturnPath` (`client/lib/authRedirect.ts`), which rejects other origins, protocol-relative paths, and backslashes.
- The client has no `dangerouslySetInnerHTML` outside the chart style block, and no `postMessage` listeners.
- `npm audit --omit=dev` reported zero vulnerabilities during this review. Re-run it in CI, since results change over time.

Gaps:

1. Wildcard CORS on the whole API. `server/index.ts` calls `app.use(cors())` with no origin list, so any website can call every endpoint and read public responses. Auth uses Bearer tokens instead of cookies, which limits CSRF, but the wildcard still lets third-party sites read public data.
2. No security headers in hosting config. `vercel.json`, `netlify.toml`, and `firebase.json` set only a cache header. There is no Content-Security-Policy, Strict-Transport-Security, X-Content-Type-Options, frame protection, Referrer-Policy, or Permissions-Policy. Both Vercel and Netlify are configured, so confirm which one serves production.
3. Booking tokens in localStorage. `client/components/booking/BookingCheckoutModal.tsx:118` and `client/pages/HotelSpaPage.tsx:130` store an `accessToken` there. Any script running on the origin can read it, so one XSS bug exposes every saved booking.
4. Rate limits cover bookings only. `consume_hotel_booking_rate_limit` protects hotel and spa bookings (`server/routes/hotelBookings.ts:265`, `server/routes/hotelSpa.ts:234`). Nothing limits complaints, newsletter signup, consultancy inquiries, availability checks, menu-availability requests, event proposals, menu orders, payment session creation, or the public FX rates endpoint. No CAPTCHA is present. The consultancy form has only a honeypot field (`server/routes/consultancyInquiries.ts`).
5. Spoofable client IP. `server/routes/hotelBookings.ts:245` and `server/routes/hotelSpa.ts:125` use the first value in `X-Forwarded-For`, which the caller controls. Changing that header on each request defeats the per-client limit.
6. Newsletter has no confirmation step. A request with `consent: true` and any email address subscribes that address (`hotelOffersNewsletter` in `functions/src/index.ts`, around line 1046). No confirmation step was found in the function or the migrations searched. Third parties can be added to hotel mailing lists, which harms sender reputation and breaks consent rules.
7. Secret comparisons are not constant-time in some places. `server/routes/specialEvents.ts:407` and `server/routes/flutterwave.ts:497` use `!==` on `verif-hash`. `functions/src/index.ts:53` uses `===` on `x-webhook-secret`.
8. Internal error messages reach clients. Several catch blocks return `error.message` as-is, including `server/routes/hotelBookings.ts:311`, `server/routes/menuOrders.ts:89`, and `server/routes/platformAdminHotels.ts:105`. Configuration messages such as "Supabase server configuration is incomplete" reveal internal setup.
9. Firebase HTTP endpoints rely on one static secret. `importBankCSV`, `processReceipt`, `generateAndSendSpecialEventTickets`, and `generateAndSendInvoicePDF` each call `verifyWebhook` (`functions/src/index.ts:47`). That function accepts the static `x-webhook-secret` header as an alternative to the HMAC signature, so it can be replayed. A leaked value would let someone trigger ticket emails to arbitrary addresses. The newsletter proxy already uses a timestamped HMAC (`functions/src/index.ts:996`).
10. Download endpoints reflect any origin. `createAttachmentDownloadUrl` and `createBooksDocumentDownloadUrl` set `cors: true` (`functions/src/index.ts:365`, `:444`). They require a Bearer token, so the risk is low.
11. Open worker self-binding. `bindWorkerToHotelTenant` (`server/routes/hotelTenant.ts:331`) links any signed-in user to the hotel whose domain they called. The RPC `bind_worker_to_hotel` (`supabase/migrations/20261101180000_bind_worker_menu_access_to_hotel.sql:119`) checks only that the profile has role `worker` and no hotel yet. No invitation or approval step was found.
12. Preview tenant override relies on an environment variable. `server/routes/hotelTenant.ts:85-97` maps hostnames to `VERCEL_PREVIEW_TENANT_ORGANIZATION_ID` when `VERCEL_ENV` is `preview` or `production`. If that variable is set in Production, every domain serves that hotel.
13. Broad service-role access. Many server routes send the service role key, which bypasses RLS. Each query must filter by the caller's organization. The routes reviewed do this, but no systematic check covers all of them.
14. `Math.random` for idempotency keys in `client/pages/BooksPage.tsx:86`. Low risk.
15. Supabase Auth settings are outside the repo and unverified: email confirmation, leaked-password protection, minimum password length, MFA for admins, session lifetime, redirect URL allowlist, CAPTCHA on sign-up and sign-in, and auth rate limits.

Recommendations, in priority order:

1. Limit what an XSS bug can reach. Add a Content-Security-Policy, starting in report-only mode, plus HSTS, `X-Content-Type-Options: nosniff`, frame protection (`frame-ancestors 'none'`), `Referrer-Policy: strict-origin-when-cross-origin`, and a Permissions-Policy in the live host's config. Test the CSP in the browser against every domain the app loads (Supabase, Flutterwave, Brevo, B2, Google sign-in). Move booking tokens out of localStorage or make them short-lived and fetched on demand.
2. Shrink the API surface. Replace `cors()` with an allowlist of app origins. Build one rate-limit helper keyed on the trusted client IP and apply it to every endpoint in gap 4. Add Cloudflare Turnstile or hCaptcha to the newsletter, consultancy, complaint, and sign-up forms. Fix the IP parsing in gap 5.
3. Harden integrations. Move the Firebase handlers in gap 9 to timestamped HMAC or Cloud Run IAM invocation, then rotate the webhook secret. Add double opt-in to the newsletter: send a confirmation link, keep the subscription pending, and add it to Brevo only after confirmation. Use `timingSafeEqual` for every secret check (gap 7).
4. Reduce information leaks. Return fixed client messages from the routes in gap 8 and log the detail server-side. Keep the 4xx messages that users need to act on.
5. Confirm business rules. Decide whether open worker self-binding (gap 11) is intended. If it is not, require an invitation code or manager approval. Confirm the preview variable (gap 12) is set for Preview deployments only.
6. Operations. Run `npm audit` and gitleaks in CI. Turn on Dependabot or Renovate for security updates. Alert on bursts of 401 webhook rejections and failed sign-ins. Keep an audit log for platform admin actions and membership role changes. Once the CSP is in report-only mode, collect violation reports before enforcing it.
7. Authorization tests. For each `/api/*` route, add a test showing that a signed-in user from one hotel cannot read or change another hotel's data. `server/routes/hotelTenant.spec.ts` is the starting point. Include these tests in the external penetration test from section 8.
