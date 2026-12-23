# Mobile voice service

The Worker accepts speech over WSS and edits over HTTPS. A single SQLite Durable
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

Daily grants expire after 86,400 seconds. Renewal requires a new challenge and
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
