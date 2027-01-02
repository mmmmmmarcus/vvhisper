# Mobile voice service

The Worker issues direct credentials and retains WSS and HTTPS proxy routes for older builds. A single SQLite Durable
Object owns quota checks and replay protection. The Node 24 server runs the same
authorization and editing code against local SQLite. Keep the service origin stable.
Changing it requires re-enrollment.

## Deployment

1. Run `npm ci`, `npm test` and `npx wrangler deploy --dry-run` here.
2. Check the daily caps in `wrangler.jsonc`. The initial beta allows 3,600 reserved
   audio seconds and 200 edits per day in total. Each device gets up to 1,200
   reserved seconds and 100 edits. Each speech socket reserves audio in 10-second blocks.
   A short hold uses two sockets and reserves 20 seconds. Retries reserve separately. Provider fees still apply.
3. Use a private JSON file outside this checkout with only `SEED_API_KEY`,
   `ARK_API_KEY`, `SESSION_SECRET` and `ANDROID_PAIRING_SECRET`. Generate independent
   random 32-byte secrets for the last two. Run `npx wrangler deploy --secrets-file`
   with that file as its argument for first deployment. Keep the two service
   secrets stable. Subsequent deploys can use `npx wrangler deploy`. Do not enable
   logging of request bodies, credentials, per-request tickets or transcripts.
4. Set `VV_SERVICE_URL` to the deployed HTTPS origin without a path or trailing slash.
   Verify `GET /health` returns protocol 2. With the pairing secret in the environment,
   `node scripts/check-worker.js` uses a temporary client identity and one synthetic
   translation request. The local test defaults to port 8789 and synthetic credentials.
5. Run `ios/archive-testflight.sh` or generate the project with
   `VV_VOICE_ORIGIN="$VV_SERVICE_URL" xcodegen generate` inside ios and archive
   in Xcode. Enable App Attest on the host app. Android reads `VV_SERVICE_URL`
   in Gradle. Never distribute a build with a placeholder origin.

## Access

The iOS host binds the installation public key to an App Attest challenge.
Production accepts TestFlight and App Store builds. Open the host to enroll.
For Android, an operator sends an authenticated JSON POST with body `{}` to
`/v1/android/invite` using the pairing secret as bearer token. Deliver the returned
code privately to one tester. In Android open **Voice Access** and pair within
10 minutes. For the Node deployment use `node src/invite.js` in a private terminal.

Signed grants expire after 43,200 seconds and legacy unsigned grants after 86,400 seconds. Renewal requires a new challenge and
a signature by the installation key held in the iOS shared Keychain or Android
Keystore. New clients enroll and renew with mode `signed` and the v2 challenge
prefixes. An existing iOS installation renews its v1 grant once on upgrade.
The session ID cannot be exchanged for a legacy ticket.

Each attempt sends `Authorization: Bearer v2.<session>.<unixSeconds>.<nonce>.<proof>`.
Sign the following UTF-8 fields joined with LF using P-256 ECDSA with SHA-256.
Encode the DER signature in standard Base64. Fields in order are
`vvhisper-request-v2`, session ID, timestamp, 32 lowercase hex nonce, HTTP method,
absolute path and lowercase SHA-256 hex of the exact POST bytes. For WebSocket GET,
the final field is empty, so the message ends in LF. Proofs expire after 60 seconds
or at session expiry, whichever comes first. The server accepts up to 30 seconds
of forward clock skew and consumes the nonce before contacting the provider.
Build 29 continues using the v1 ticket endpoint with its own grants.

## Direct mobile credentials

New iOS and Android clients sign a POST containing `slot` to `/v1/direct-keys` with the installation
key. The Worker and a configured Node issuer implement this endpoint. Keep the original proxy routes
and their secrets for installed builds and Android. New clients never send
audio, transcripts or dictionary data to the Worker.

Before enabling issuance, provision a dedicated, otherwise empty Volcengine
project with Seed streaming (both modes) and the Ark preset
`doubao-seed-2-0-mini-260428`. Configure provider-side billing limits.
The old proxy counters cannot measure or limit direct usage. The Node issuer requires an Apple-bound, metered installation. Speech keys can use the project's enabled
speech resources. Grant a dedicated IAM identity only CreateAPIKey, ListAPIKeys,
DeleteAPIKey and UsageMonitoring for speech and GetApiKey for Ark in that project. Add encrypted
Worker secrets `VOLC_ACCESS_KEY_ID` and `VOLC_SECRET_ACCESS_KEY`. Set
`VOLC_DIRECT_PROJECT` to the project name on the Worker. Keep these bindings
during deploys. Never put values into source or logs.

Signed device sessions and direct leases last up to 12 hours. Clients sign
`{"slot":<unix seconds>}` for the current UTC midnight or noon. The Worker
chooses its own time window. Older local-time slots are accepted and empty
requests keep the 15-minute response ceiling. Previously issued per-device
speech keys drain on their recorded expiry. The standalone Node service defaults to proxy-only mode.

For an independent iOS Node deployment use a fresh SQLite database, a single
replica and HTTPS termination. Supply the existing proxy configuration and
VOLC_ACCESS_KEY_ID, VOLC_SECRET_ACCESS_KEY, VOLC_DIRECT_PROJECT,
SPEECH_HOURS_PER_DAY and SPEECH_HOURS_PER_MONTH at runtime. The Node issuer
maintains keys once a minute and rejects legacy and Android enrollment.
Do not point two issuers at the same provider key pool. SQLite quotas are local
to each deployment. Plan account migration and split the existing spending
limit before activating another issuer. A second instance must not double the
provider budget or grant an extra weekly allowance.

### Speech spending cap

The owner's budget is 60 CNY a month (2026-12-29). The provider offers no cap for
a formal speech instance, so the minutely cron reads its `UsageMonitoring` hours
for the project. At `SPEECH_HOURS_PER_DAY` (2) or `SPEECH_HOURS_PER_MONTH` (50),
in Beijing time, the Worker answers lease requests with 429 and deletes every
pool key at the provider. Issuance resumes at the next day or month. At 1 CNY an
hour this leaves about 10 CNY for reporting lag. Free hours count too. If usage
cannot be read for six hours, issuance also stops. Both variables are required.
The IAM identity needs `speech_saas_prod:UsageMonitoring`. The cap does not cover
Ark. Read the current totals with `npx wrangler tail`.

Ark polishing is billed since 2026-12-29. The account's free-only mode is off and
cannot be turned back on. `Doubao-Seed-2.0-mini` has a provider model limit of
2,500,000 tokens, at most about 5 CNY at the base output price. The limit is
cumulative, not monthly. At the limit Ark pauses the model until the owner raises
it on the console's 开通管理 page. Changes need two hours between them. Other enabled
models have no limit, so issue only keys restricted to this model.

### Rotation and operations

- Installation IDs map deterministically to four shards. Only speech keys
  are shared. Every lease calls Ark for a separate preset-scoped credential.
  Durations are staggered by seconds. Store a fingerprint and installation
  identifier until Ark expiry to reject cross-device duplicates. After three
  unsuccessful attempts the request fails without returning a shared Ark key.
- The minutely cron prepares the next set at 07:55 and 19:55 Beijing time,
  switches at 08:00 and 20:00 and removes old keys five minutes later.
  Missed jobs recover on demand. A new lease covers the remaining window plus
  overlap, capped at 12 hours. Clients reserve 150 seconds for a hold.
- If creation fails at rollover, the previous active shard can last until
  30 minutes after the boundary. After that, issuance fails closed. Speech
  keys rely on scheduled deletion. An outage can extend actual provider access.
  Eight tracked keys cover both generations, including cleanup reservations.
- For a suspected leak, increment only the affected entry of the Worker
  variable `POOL_ROTATIONS` (default `0,0,0,0`, zero-based shard order).
  Deploy with `--keep-vars`. The old key is retired after the overlap.
  For immediate containment disable the compromised key at the provider too.
  A new key needs a free slot. Verify cleanup before removing cron or IAM.
- Each device can fetch six leases per minute. This limits issuance only.
  Set spending alerts and concurrency limits in the provider console before
  public rollout. Direct usage cannot be metered or revoked per device by
  this Worker. A leaked shared key affects the entire shard. The proxy
  concurrency and audio counters apply only to legacy proxy traffic.

Run `npm test` and `npx wrangler deploy --dry-run`, deploy the Worker before
clients, and verify signed requests and the legacy flow. Check provider
deletion and both recognition modes on paired devices across rollover.

With the production origin and pairing secret supplied securely in the
environment, `node scripts/check-pool.js` creates five synthetic installations,
checks stable sharing and legacy expiry, and opens both Seed WebSockets.
It sends no audio and reports only aggregate counts and fixed status messages.

### App Store weekly quota

Both runtimes accept signed POST /v1/quota. App Attest enrollment
with mode metered binds the v3 challenge. New metered installations cannot
obtain provider leases before binding. Previously enrolled clients migrate
when the new host sends bind. Legacy enrollment and paired Android clients
remain compatible on the Worker.

The host sends Apple-signed app and optional subscription transactions.
Verification uses Apple Root CA G3 from the system trust store, the app ID
6838627853, bundle com.vvhisper.ios and matching appTransactionId. Production
and Sandbox have separate namespaces. A server HMAC of the account ID groups
installations. The host resyncs on activation and transaction changes.
Offline certificate verification does not fetch OCSP or current refund
status. Until a client resyncs, a refunded transaction can remain valid
through its signed expiry. No App Store Server Notifications are configured.

The keyboard signs begin and finish per hold, including zero for failed or
cancelled holds. Quota is 500 units per account per Beijing calendar week.
The Durable Object rejects concurrent free holds for 160 seconds, limits
start bursts and checks the counter again on lease and proxy requests.
Only one finish counts. A delayed finish counts against the opening week.
Completion atomically removes the hold and updates only a capped weekly free total. No completed Pro counts are retained. Unfinished paid holds expire after 160 seconds. Weekly rollover clears old totals and remaining holds on the next cleanup. Device/account links persist.
A pending finish is retried before another hold. No transcripts enter this API.

This deters ordinary reinstall, clock changes and multi-device abuse.
Word counts are client-reported and cached provider keys remain usable until
expiry. Modified clients, leaked keys and legacy clients are not fully
metered. Retain provider budget controls. Deploy the Worker with --keep-vars
before distributing the new app, then verify TestFlight App Attest and
StoreKit binding on hardware.
