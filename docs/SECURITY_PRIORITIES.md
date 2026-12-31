# Security Priorities

Every security item from `docs/IMPLEMENTATION_BACKLOG.md` (sections 8 and 9), ordered highest priority first. The tag after each title shows where the item came from (for example, Gap 4 or Storage 2), so cross-references in the text still resolve. The source backlog is unchanged.

Ranking: exposure of data or tenant access first, then malicious files and browser attacks, then abuse and integrity, then conditional or lower-impact items.

## Tier 1: Data exposure and tenant access

**1. Preview tenant override depends on an environment variable** [Gap 12, Rec 5]

Preview tenant override relies on an environment variable. `server/routes/hotelTenant.ts:85-97` maps hostnames to `VERCEL_PREVIEW_TENANT_ORGANIZATION_ID` when `VERCEL_ENV` is `preview` or `production`. If that variable is set in Production, every domain serves that hotel.

Action: Confirm the preview variable is set for Preview deployments only.

**2. RLS on every exposed table** [Database 1]

Find tables without RLS with `select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;`. Review each result. Any table the browser can reach needs policies.

**3. Revoke public execute on server-only functions** [Database 3]

Functions such as `consume_hotel_booking_rate_limit` should not be executable by `anon` or `authenticated`.

**4. Pin the search path on every `SECURITY DEFINER` function** [Database 2]

Find the ones that lack it with `select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.prosecdef and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%');`.

**5. Private bucket by default** [Storage 4]

Serve only images that must be public (for example, menu and event images) through a CDN or custom domain. Everything else goes through short-lived signed URLs with an ownership check. Keep attachment disposition for document downloads, as `signDownloadUrl` already does.

**6. Open worker self-binding** [Gap 11, Rec 5]

`bindWorkerToHotelTenant` (`server/routes/hotelTenant.ts:331`) links any signed-in user to the hotel whose domain they called. The RPC `bind_worker_to_hotel` (`supabase/migrations/20261101180000_bind_worker_menu_access_to_hotel.sql:119`) checks only that the profile has role `worker` and no hotel yet. No invitation or approval step was found.

Action: Decide whether open worker self-binding is intended. If it is not, require an invitation code or manager approval.

**7. Authorization tests and service-role access** [Gap 13, Rec 7]

Many server routes send the service role key, which bypasses RLS. Each query must filter by the caller's organization. The routes reviewed do this, but no systematic check covers all of them.

Action: For each `/api/*` route, add a test showing that a signed-in user from one hotel cannot read or change another hotel's data. `server/routes/hotelTenant.spec.ts` is the starting point. Include these tests in the external penetration test from section 8.

**8. Server-side enforcement** [Content 4]

Client validation is advisory. Every browser write must pass RLS, and every function must check the caller's organization and role itself.

**9. Firebase HTTP endpoints rely on one static secret** [Gap 9, Rec 3]

`importBankCSV`, `processReceipt`, `generateAndSendSpecialEventTickets`, and `generateAndSendInvoicePDF` each call `verifyWebhook` (`functions/src/index.ts:47`). That function accepts the static `x-webhook-secret` header as an alternative to the HMAC signature, so it can be replayed. A leaked value would let someone trigger ticket emails to arbitrary addresses. The newsletter proxy already uses a timestamped HMAC (`functions/src/index.ts:996`).

Action: Move the Firebase handlers to timestamped HMAC or Cloud Run IAM invocation, then rotate the webhook secret.

**10. Keep secrets out of the browser** [Database 5]

Only the anon key belongs in the client bundle. The service role key stays in server and function secrets. Scan the built bundle for `service_role` before each release.

**11. Least-privilege B2 application key** [Storage 6]

Create a key limited to this one bucket, with only the capabilities the functions need. Do not use a master key. Rotate keys on a schedule and after any suspected leak. Restrict bucket CORS to the app origin.

## Tier 2: Malicious files and browser attacks

**12. Validate content, not names** [Storage 2]

Check magic bytes on the server and allow only the types each feature needs. Reject SVG, HTML, JavaScript, Windows executables, and macro-enabled Office formats (`.docm`, `.xlsm`, `.pptm`) unless a feature requires them. Enforce size limits on the server by counting streamed bytes, not only the declared length. Images are a risk too. SVG can carry script and event handlers, image decoders have had memory-corruption bugs, a file can be a valid image and also valid HTML (a polyglot), and EXIF or XMP metadata can contain GPS coordinates or unsafe text. For images, re-encode on the server into a new file, which strips metadata and polyglot payloads, and enforce pixel and byte limits before decoding. Archives (zip, tar) can contain zip bombs, path traversal ("zip slip"), and nested archives that hide content from scanners. Reject archives unless a feature needs them; if one is needed, extract with limits on file count, total size, and paths. Office files can carry macros, external links, and embedded objects. PDFs can embed JavaScript and other files. Accept PDFs and Office files only where a feature needs them, scan them like any other upload, and never render them inline on the app's origin.

**13. Server-generated object keys** [Storage 1]

The upload function creates the key itself (a random UUID plus an extension chosen from the validated type) and stores the original filename only in the database. It never trusts the client's filename or `contentType`, and it checks that the caller belongs to the target organization for that folder.

**14. Malware scanning before access** [Storage 3]

Store new uploads with `scan_status = 'pending'`, or under a quarantine prefix. Mark them `clean` only after scanning, and serve only clean objects. Neither Backblaze B2 nor Supabase Storage provides upload content scanning in its official documentation, so this step must be built in this project. Use B2 Event Notifications (HTTP POST on object creation) to start a scanner worker for each new upload, rather than polling the bucket. Candidate scanners include self-hosted ClamAV (open source, signature-based) or a managed scanning service; confirm availability and pricing first. Re-scan stored objects when signatures update. A signature scan catches only known threats, so keep the other controls in this list. An unofficial third-party audit claims Backblaze scans files for malware; that is not in Backblaze's docs. Ask Backblaze support in writing before relying on it.

**15. Safe serving headers** [Storage 5]

Serve user files with `X-Content-Type-Options: nosniff` and the stored `Content-Type`. Use `Content-Disposition: attachment` for non-image files. Set a Content Security Policy on the app so a malicious file cannot run script in the app's origin.

**16. Limit what an XSS bug can reach** [Gap 2, Rec 1]

`vercel.json`, `netlify.toml`, and `firebase.json` set only a cache header. There is no Content-Security-Policy, Strict-Transport-Security, X-Content-Type-Options, frame protection, Referrer-Policy, or Permissions-Policy. Both Vercel and Netlify are configured, so confirm which one serves production.

Action: Add a Content-Security-Policy, starting in report-only mode, plus HSTS, `X-Content-Type-Options: nosniff`, frame protection (`frame-ancestors 'none'`), `Referrer-Policy: strict-origin-when-cross-origin`, and a Permissions-Policy in the live host's config. Test the CSP in the browser against every domain the app loads (Supabase, Flutterwave, Brevo, B2, Google sign-in).

**17. Booking tokens in localStorage** [Gap 3, Rec 1]

`client/components/booking/BookingCheckoutModal.tsx:118` and `client/pages/HotelSpaPage.tsx:130` store an `accessToken` there. Any script running on the origin can read it, so one XSS bug exposes every saved booking.

Action: Move booking tokens out of localStorage or make them short-lived and fetched on demand.

**18. Recovery from ransomware or accidental deletion** [Storage 7]

Turn on file versioning, and evaluate Object Lock so versions cannot be deleted for a set period. Add lifecycle rules that keep old versions for a defined retention. Make application deletes soft: mark the database row deleted and let the object expire later, so a compromised account cannot erase files in one step. Keep a separate copy of critical data in another bucket or provider with separate credentials.

**19. Backups and access** [Database 7]

Confirm the Supabase plan includes daily backups and point-in-time recovery, and test a restore. Require MFA for every dashboard account with production access. Log changes to membership roles and permissions.

**20. Supabase Auth settings** [Gap 15]

Supabase Auth settings are outside the repo and unverified: email confirmation, leaked-password protection, minimum password length, MFA for admins, session lifetime, redirect URL allowlist, CAPTCHA on sign-up and sign-in, and auth rate limits.

**21. Incident runbook** [Operations 2]

For suspected ransomware or a leaked key: revoke the B2 key, rotate Supabase and Firebase secrets, stop new uploads, restore from B2 versions or the separate copy, and use point-in-time recovery for database damage. Write the runbook and test it once.

## Tier 3: Abuse, integrity, and verification

**22. Rate limits cover bookings only** [Gap 4, Rec 2]

`consume_hotel_booking_rate_limit` protects hotel and spa bookings (`server/routes/hotelBookings.ts:265`, `server/routes/hotelSpa.ts:234`). Nothing limits complaints, newsletter signup, consultancy inquiries, availability checks, menu-availability requests, event proposals, menu orders, payment session creation, or the public FX rates endpoint. No CAPTCHA is present. The consultancy form has only a honeypot field (`server/routes/consultancyInquiries.ts`).

Action: Build one rate-limit helper keyed on the trusted client IP and apply it to every endpoint listed above. Add Cloudflare Turnstile or hCaptcha to the newsletter, consultancy, complaint, and sign-up forms.

**23. Spoofable client IP** [Gap 5]

`server/routes/hotelBookings.ts:245` and `server/routes/hotelSpa.ts:125` use the first value in `X-Forwarded-For`, which the caller controls. Changing that header on each request defeats the per-client limit.

**24. Wildcard CORS on the whole API** [Gap 1, Rec 2]

`server/index.ts` calls `app.use(cors())` with no origin list, so any website can call every endpoint and read public responses. Auth uses Bearer tokens instead of cookies, which limits CSRF, but the wildcard still lets third-party sites read public data.

Action: Replace `cors()` with an allowlist of app origins.

**25. Upload quotas and rate limits** [Storage 9]

Limit uploads per user and per organization per hour, and cap total storage per organization. Reuse the pattern of `consume_hotel_booking_rate_limit`.

**26. Integrity** [Storage 8]

Store a SHA-256 hash for each object at upload, and verify it on sensitive reads such as Books invoices and receipts.

**27. Newsletter has no confirmation step** [Gap 6, Rec 3]

A request with `consent: true` and any email address subscribes that address (`hotelOffersNewsletter` in `functions/src/index.ts`, around line 1046). No confirmation step was found in the function or the migrations searched. Third parties can be added to hotel mailing lists, which harms sender reputation and breaks consent rules.

Action: Add double opt-in to the newsletter: send a confirmation link, keep the subscription pending, and add it to Brevo only after confirmation.

**28. Tracking code in the B2 web console** [Storage 10]

Reports say tracking code runs inside the signed-in B2 file browser. If it receives object paths, filenames and folder names reach a third party whenever staff open the console. Limit console access to named staff with MFA, keep sensitive details out of filenames (item 13 already removes client-supplied names), and confirm the claim with Backblaze in writing before relying on it.

**29. Supabase Storage "PickBucket" issue** [Database 9]

A Supabase Storage issue named "PickBucket" was reported, and its details and fix status are not verified here. The repo does not use Supabase Storage for files, so exposure may be limited, but confirm rather than assume. Check Supabase's official security notices, confirm the hosted project's Storage service is patched, and for any self-hosted Storage deployment confirm the running version includes the fix.

**30. Column-level guards for sensitive fields** [Database 4]

Policies work per row, so a trigger is needed to restrict column changes. `special_event_about_creator_only` (`supabase/migrations/20261231140000_special_event_about_creator_only.sql`) and `special_event_currency_precision` show the pattern.

**31. Treat OCR and document text as untrusted** [Content 1]

Values extracted from receipts and bank imports are data only. Check types, ranges, and currency before posting, and keep a human confirmation step for any entry that changes the ledger. Document text must never drive a query, a tool call, or a follow-up instruction to the model (prompt injection).

**32. Output encoding** [Content 3]

React escapes text by default. Do not add `dangerouslySetInnerHTML` for user content. If rich text is ever needed, sanitize it with an allowlist sanitizer such as DOMPurify. Escape values inserted into Brevo email templates.

**33. Secret comparisons are not constant-time** [Gap 7, Rec 3]

`server/routes/specialEvents.ts:407` and `server/routes/flutterwave.ts:497` use `!==` on `verif-hash`. `functions/src/index.ts:53` uses `===` on `x-webhook-secret`.

Action: Use `timingSafeEqual` for every secret check.

**34. Dependency and secret scanning** [Operations 1, Rec 6]

Run `npm audit` and a secret scanner such as gitleaks in CI.

Action: Turn on Dependabot or Renovate for security updates.

**35. Alerts and audit log** [Rec 6]

Alert on bursts of 401 webhook rejections and failed sign-ins. Keep an audit log for platform admin actions and membership role changes.

**36. Internal error messages reach clients** [Gap 8, Rec 4]

Several catch blocks return `error.message` as-is, including `server/routes/hotelBookings.ts:311`, `server/routes/menuOrders.ts:89`, and `server/routes/platformAdminHotels.ts:105`. Configuration messages such as "Supabase server configuration is incomplete" reveal internal setup.

Action: Return fixed client messages from these routes and log the detail server-side. Keep the 4xx messages that users need to act on.

**37. External penetration test** [Operations 3]

Run an external penetration test before launch, covering upload handling, signed URL access, and RLS.

## Tier 4: Conditional or lower impact

**38. Supabase Storage bucket limits** [Storage 11]

The repo does not store files in Supabase Storage (`client/lib/b2Upload.ts` replaces it), so this applies only if a feature moves files there. In that case, set the bucket's allowed MIME types and maximum file size in Supabase as a second layer behind the upload function's checks.

**39. Length and format limits** [Database 6]

Add length checks to user-entered text fields (for example, `about`, descriptions, and names) so one record cannot store megabytes of text.

**40. Download endpoints reflect any origin** [Gap 10]

`createAttachmentDownloadUrl` and `createBooksDocumentDownloadUrl` set `cors: true` (`functions/src/index.ts:365`, `:444`). They require a Bearer token, so the risk is low.

**41. `Math.random` for idempotency keys** [Gap 14]

`client/pages/BooksPage.tsx:86`. Low risk.

**42. No antivirus layer in Postgres** [Database 8]

Keep file bytes in B2 and store only metadata in the database: object key, SHA-256 hash, size, detected type, and `scan_status`. Binary file content stored in the database would be copied into every backup and would bypass the scanning step above.

**43. CSV formula injection** [Content 2]

Bank descriptions and any CSV export should prefix cells that start with `=`, `+`, `-`, or `@` with a single quote, so spreadsheet apps do not run them as formulas.

## Reference: Current state from the repo

Section 8 (storage and database):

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

Section 9 (application, API, and platform):

- Secrets stay out of git. `.gitignore` excludes `.env` and `.env.*` and keeps `.env.example`. A scan of tracked files found no Stripe, AWS, Flutterwave, JWT, or private-key patterns. The Books webhook secret is stored in Supabase Vault (`supabase/migrations/202604_books_webhook_secret.sql`).
- Payment webhooks call the provider's verify endpoint before confirming anything (`handleFlutterwaveWebhook` in `server/routes/flutterwave.ts`, `handleSpecialEventWebhook` in `server/routes/specialEvents.ts`). `assertTransactionMatches` checks the provider's transaction against the stored attempt. A forged webhook alone cannot mark a booking paid.
- The hotel booking webhook compares `verif-hash` with `timingSafeEqual` (`server/routes/hotelBookings.ts:527`).
- Ticket tokens combine two `gen_random_uuid()` values (`supabase/migrations/20260922120000_special_event_ticketing.sql:85`). Server secrets use `randomBytes(32)`.
- Platform admin bootstrap requires a confirmed email on an allowlist and can be claimed once (`claim_platform_admin_bootstrap`, `supabase/migrations/20261006100000_platform_hotel_onboarding.sql:40`).
- Post-login redirects pass through `getSafeReturnPath` (`client/lib/authRedirect.ts`), which rejects other origins, protocol-relative paths, and backslashes.
- The client has no `dangerouslySetInnerHTML` outside the chart style block, and no `postMessage` listeners.
- `npm audit --omit=dev` reported zero vulnerabilities during this review. Re-run it in CI, since results change over time.

Operations note: review the deployed `upload-to-b2`, `process-new-video`, and `delete-from-b2` code before marking any upload item done, since this repo does not contain it.
