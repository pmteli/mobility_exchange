# FreeDME load testing

This harness is for a **dedicated disposable environment**, never www.freedme.org,
freedme.org, demo.freedme.org, or a copy of real users/documents. It does not provision
AWS, enable live integrations, or change production. No paid k6 plan is needed.

## Requirements and scope

Traceability: PRS v0.10 NFR001 performance, NFR003 server authorization, NFR004
privacy, FR042 activity navigation; subsequent explicit pickup/cancellation decisions.
The PRS proposes mobile p75 LCP ≤2.5s, INP ≤200ms, CLS ≤0.1. HTTP k6 timings **do
not measure those browser metrics**; run mobile browser checks separately.
Our additional proposed HTTP target is p95 <2s for ordinary pages, no server
errors, and no conflicting active reservations. These are test thresholds, not
an adopted service-level commitment or production launch approval.

## Prepare locally

Requirements: Docker Compose, Python 3, network access to official container/package
registries. From the Rails directory:

```sh
./loadtest/setup.sh
```

This creates the separate `freedme-loadtest` Docker project, an isolated PostgreSQL
volume, 500 uniquely named fictional listings across categories, 20 fictional
members, a fixture moderator and 100 cancelled transactions. It never seeds the
existing local development database. The separately mounted initializer provides deterministic simulated photo screening
for multipart upload tests. SMS/email/analytics/Textract/Rekognition and
background removal are disabled. No AWS/Twilio credentials are passed.

The baseline uses the existing sanitized placeholder image to exercise image
endpoints. **It does not represent production photo bandwidth or scanning
performance**. Add representative non-personal JPEG/PNG photos and run a separate
upload/processing test before drawing conclusions about media capacity.

The app is reachable only on the host loopback port 3003. k6 uses `http://web:3000`
inside the isolated Docker network. Local HTTP is intentional for this private
network; remote staging must use HTTPS or an encrypted SSH tunnel to its loopback
port. SSH-tunnel runs do not measure the production TLS/reverse-proxy path.
The initializer override is mounted only
into these containers; it is not part of the production application configuration.

The seed script refuses to run with real accounts, real integration settings or a
database host other than `loadtest-db`. A run-specific server marker must match
before k6 begins. Sessions are established using the actual OTP flow with simulated
codes retrieved inside Rails, not an exposed authentication bypass. Session files
are mode 0600, ignored by Git and excluded from image builds. Never share them.

## Run tests

From `freedme_app/loadtest`:

```sh
# First: one complete recipient request → donor offer → accept → cancel cycle.
MODE=smoke docker compose --env-file .env -f compose.yaml run --rm k6 run run.js
# Ten concurrent browsing users, one iteration each.
MODE=burst docker compose --env-file .env -f compose.yaml run --rm k6 run run.js
# 68 minutes: 5 min warmup; ramp to 5, hold 15; ramp to 10, hold 45; ramp down.
MODE=load docker compose --env-file .env -f compose.yaml run --rm k6 run run.js
# Five donors double-click Submit concurrently: five creations, five duplicate rejections.
MODE=submit docker compose --env-file .env -f compose.yaml run --rm k6 run run.js
# Separate ten-user race for ONE unused item; exactly one must succeed.
MODE=contention docker compose --env-file .env -f compose.yaml run --rm k6 run run.js
# Verify database invariants after successful runs.
docker compose --env-file .env -f compose.yaml exec --user 0:0 -e VERIFY_CONTENTION=true web bin/rails runner loadtest/verify.rb
```

Do not run modes concurrently. Each write user has its own equipment and donor /
recipient pair. Four of every five iterations browse; the fifth runs the write
workflow. Browser pauses are modeled. Active/cancelled/expired tabs share the same
server-rendered Activity response, so all rows are loaded by that request.
Contention is a near-simultaneous HTTP burst, not a guaranteed identical arrival
instant. It leaves its single successful request active for inspection. Reset the
disposable environment before repeating contention; do not run it repeatedly on
an already-held item. Expected losing requests are business rejections, not 500s.

The scripts check page status, successful redirects, confirmation messages and
state transitions; a 200 login/error page must not count as a successful journey.
Reports in `generated/<mode>-summary.json` include timings, thresholds and journey
counts. The run exits nonzero on failed checks/thresholds. Retain summaries with
Git SHA, machine specifications, dataset size, run mode and timestamp.

Refresh sessions after seven hours or after restarting the web container:

```sh
docker compose --env-file .env -f compose.yaml exec --user 0:0 web bin/rails runner loadtest/sessions.rb
```

## Monitoring and production-like staging

Local tests validate the harness. They **cannot establish Lightsail capacity**.
For capacity testing, provision a separate temporary instance with the same CPU,
RAM, disk, Docker/Rails/PostgreSQL versions, Puma threads and worker processes as
production. Use a fresh database and private synthetic data only. Configure HTTPS
and an allowlisted `loadtest.freedme.org` origin (requires a deliberate compose
configuration change); create sessions for that exact origin. Run k6 from another
machine. Additional AWS hosting needs separate approval; none is provisioned here.

Capture `docker stats`, free memory/swap, disk space/I/O, container restarts/OOM,
Rails request timings and database connections before/during/after each stage.
Watch worker queue growth and verify it drains after stopping traffic. If errors,
OOM or sustained swapping occur, stop and investigate before increasing load.

Examples (run on the target server, not through k6):

```sh
docker stats --no-stream
free -m
df -h
docker compose --env-file .env -f compose.yaml logs --since 5m web worker
```

Follow-up suites, kept separate from this baseline: representative JPEG/PNG size variants, background-removal memory,
real scanning latency, controlled SMS/email delivery, mobile Core Web Vitals.
Do not infer coverage of these from the request/offer smoke test.

## Stop and cleanup

```sh
docker compose --env-file .env -f compose.yaml down
```

This stops the isolated project and preserves its data. To reset, explicitly remove
only this disposable project's volumes, then remove generated session/dataset
files and rerun setup. Never use production volume names or generic prune commands.
No automated destructive cleanup is included.

References: https://grafana.com/docs/k6/latest/using-k6/scenarios/
and https://grafana.com/docs/k6/latest/using-k6/cookies/.
