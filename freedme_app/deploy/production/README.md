# FreeDME production workflows

FR003, FR006, FR007, FR018, FR033, FR036, NFR003 and NFR004. The production switch enables application workflows and the worker. It does not approve policies, provision users or switch DNS.

## Build and run

Use a committed revision containing the separation changes. The original release_candidate_2 predates them. Run `bash deploy/production/build.sh <commit>` from freedme_app in a checkout with Docker access. It builds `freedme:<first 12 commit characters>` from tracked files and omits review pages, test seeds and recording tools.

On the new host use the existing private Compose project in ~/freedme-production. Keep its .env with the same database, Rails and backup secrets. Copy workflows.yaml next to compose.yaml, set FREEDME_IMAGE to the built tag, then run the following from that directory after the normal backup check.

```sh
docker compose -f compose.yaml -f workflows.yaml config -q
docker compose -f compose.yaml -f workflows.yaml run --rm web bin/rails db:migrate db:seed
docker compose -f compose.yaml -f workflows.yaml up -d --wait web worker
docker compose -f compose.yaml -f workflows.yaml ps
docker compose -f compose.yaml -f workflows.yaml logs --tail 30 worker
```

Use both files for subsequent operations. Keep web on loopback and the worker and database without published ports. Check /up, /sign-in and /register on loopback. Confirm /test-data, /design-preview, /reviewer-demo.html and /journeys/index.html return 404. Verify successful maintenance and backup runs before launch. To pause workflows stop web and worker using both files. Preserve all volumes and keys.

## Service configuration

Keep .env.integrations private on the server. Never copy the demo database, fixture accounts, or keys. Configure both services together.

- Set SMS_PROVIDER=twilio with TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_VERIFY_SERVICE_SID and TWILIO_MESSAGING_SERVICE_SID. Without complete configuration mobile authentication fails closed. Routine messages can queue encrypted for later delivery. Review queued notifications before activating delivery.
- Configure the approved AWS region and scoped credentials, REKOGNITION_ENABLED=true for photos and TEXTRACT_ENABLED=true for document processing. Configure SES separately for email.
- Set FREEDME_EQUIPMENT_POLICY_ID to an approved, effective policy UUID. Each enabled category needs one allowed equipment configuration with approved guidance. Supply eligible service_areas under that policy. Ambiguous town names require ZIP codes.
- Set pilot_controls only after privacy and loan approvals. Evidence collection requires an approved, effective privacy policy. Loans also require an approved, effective loan policy. The application never grants these approvals. Moderators must confirm recall clearance before publication.
- The pilot overlay sets FREEDME_PILOT_OPTIONAL_RECALL_DETAILS=true for both services. Apply this setting to the existing host overlay when deploying. During the pilot, either or both recall details may be blank (FR038 pilot exception). A supplied source must use HTTPS. Remove this setting and recreate the services after the pilot to require both details again.
- Create staff with the existing server-only staff provisioning command. Staff passwords and authenticator checks remain required.

## HTTPS and firewall (NFR003, NFR008)

Keep the edge project separate from the application in ~/freedme-edge on the Linux host.
Copy only Caddyfile, compose.yaml, mode.conf and mode.public there. Keep all secrets
outside this directory. Keep the directory mode 0700 and the nonsecret Caddyfile
and mode.conf mode 0644 so the restricted container can read both bind mounts.
Confirm the Docker image digest for the target platform.
Use the Lightsail firewall for public TCP 80 and 443 and browser-only SSH. Verify
a second browser SSH session before closing the first. Leave Rails bound to
127.0.0.1:3000 and PostgreSQL unpublished. The proxy uses the host network.

The checked-in mode.conf uses an internal certificate for loopback tests and
returns 503 for remote application requests. Do not install its CA on client devices.
Validate with docker compose run --rm --no-deps caddy caddy validate --config /etc/caddy/Caddyfile.
After starting with docker compose up -d, check HTTP redirects and verify TLS locally
using the public CA certificate at /data/caddy/pki/authorities/local/root.crt in the
container with curl --cacert and --resolve www.freedme.org:443:127.0.0.1.

Only at an authorized public launch, when both names resolve to this host and
HTTP validation is reachable, save a private-mode copy, copy mode.public to mode.conf,
set mode.conf to 0644, validate and run docker compose up -d --force-recreate caddy.
This removes the remote access restriction and enables
automatic public ACME issuance and renewal. For pre-issuance before DNS cutover
arrange separate DNS validation first. Verify both names from outside using
normal certificate trust and check /up, /privacy.html and /sign-in. Keep
the old DNS targets for rollback. Restore the private mode file and restart
Caddy to close application access again. Preserve both persistent volumes.

### Live HTTPS on freedme-production (NFR003, NFR008)

As of 2026-12-23 UTC, GoDaddy handles the freedme.org redirect. Only
www.freedme.org points at Lightsail. For recovery from the checked-in
edge files, replace the two-host site address with www.freedme.org,
remove the @apex matcher and its redirect, and use mode.public as mode.conf.
Keep ports 80 and 443 reachable and preserve the Caddy data volume.
The live copies are ~/freedme-edge/tls-rollout/www and tls-rollout/auto.

Caddy obtained a Let's Encrypt certificate via HTTP-01. After recreation,
its logs confirmed automatic certificate management for www and background
maintenance. Check docker compose logs caddy for renewal failures and
verify https://www.freedme.org/up with normal certificate validation.
The initial managed certificate expires 2027-03-23 UTC.

For rollback while the original certificate is valid, restore both
tls-rollout/Caddyfile and tls-rollout/mode.conf to ~/freedme-edge/,
validate, recreate Caddy and check HTTPS again. This stops automated
renewal. The private mode below also blocks visitors.

### Historical preissued TLS setup

On 2026-12-23 the host switched from internal TLS to a manually issued
Let's Encrypt certificate covering both names, expiring 2027-03-23.
The host's mode.preissued retains the outside 503 rule. The apex redirects
to www. The current private-mode rollback file is mode.preissued.
mode.private-original uses the old internal CA. Both temporary TXT records
were removed. Private keys stay in Docker volumes freedme-acme and
freedme-edge_data (/data/preissued). Never commit or print their contents.

For the initial public switch, preserve the preissued tls line and remove
only the outside restriction in a staged mode file. Validate and recreate
Caddy as above. Check both hostnames with normal TLS verification against
the production IP before routing visitors. After DNS and HTTP validation
reach the new host, move to automatic Caddy certificate management and
verify issuance for every name it manages. If the apex still uses registrar
forwarding, address that routing before enabling ACME for the apex.
Manual DNS validation does not provide automatic renewal. Until the
transition is verified, track expiry and reissue manually if necessary.

### Equipment policy v2 (FR004, FR006, FR038, FR039)

Run migration 20261223000000 before the new web and worker processes start. Run equipment_setup.rb with the new image and the existing equipment policy ID using an authorized administrator username in APPROVER. The first run checks all categories and ZIPs and rolls back. After approval, repeat with APPROVED_MANIFEST set to the checked digest. Set FREEDME_EQUIPMENT_POLICY_ID in workflows.yaml for both processes to the committed policy ID. Verify seven approved categories and 436 eligible ZIPs. The six existing guides and v1 policy remain intact. To revert, restore the previous image and policy ID together, preserving both the nullable column and audit records.
