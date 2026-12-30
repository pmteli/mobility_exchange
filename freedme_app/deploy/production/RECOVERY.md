# FreeDME production recovery

NFR003, NFR004, NFR007, NFR008. The proposed 24-hour recovery point and eight-hour recovery time are targets. The Rails worker checks daily backup age. The independent copy can lag another 15 minutes plus job runtime. A complete host rebuild has not been timed.

## Inventory and checks

* In Oregon, use the private `freedme-production-dr-<AWS_ACCOUNT_ID>` bucket. Versioning must remain off to support erasure. Keep all four public access blocks and the TLS deny policy. The monthly $5 actual-cost alert covers account-wide S3 and does not limit spend.
* The production host runs freedme-dr.timer every 15 minutes. Check sudo systemctl list-timers freedme-dr.timer and sudo journalctl -u freedme-dr.service. Check managed/db creation times independently. Investigate missing or stale copies immediately. The timer retries at its next interval. See backup email monitoring below.
* managed/db contains Rails encrypted database dumps. managed/photos contains independently encrypted equipment JPEGs by UUID. Raw identity images and analytics events are excluded. Matomo is a separate service outside this restore. The release prefix contains the deployment configuration and Rails image as of the drill. Refresh both after releases. Refresh /freedme/production/dr/config in SSM Standard SecureString on secret rotation and retain access to the matching encryption keys for all retained backups.
* The server credential in ~/dr/aws.json is restricted to its static IPv4, TLS, bucket listing/versioning status and managed object operations including deletion. It cannot recover the release or SSM settings. Use a recovery operator for those. Rotate on replacement and update the source IP restriction if necessary. This protects against host loss, not compromise of the writer, account or region.

## Restore in isolation

1. Stop writes and outgoing notifications. Confirm the selected backup was created after the last permanent erasure. Never restore an obsolete copy. Use a private, clean Ubuntu host with Docker Compose, Python boto3 and cryptography. Use temporary operator credentials for reading S3 and decrypting the parameter. Keep files on encrypted private storage with umask 077. Do not log secrets.
2. Run the separately maintained operator script `fetch_recovery.py` with a new output directory path under a private parent directory. It validates authenticated release and JPEG files and saves the latest managed database ciphertext. Inspect the archive members before extracting config.tgz under /home/ubuntu. Restore the three dotfiles to freedme-production, recreate compose.override.yaml as a symlink to workflows.yaml and load rails.tar.gz with docker load. Check the image tag against workflows.yaml. Restore dr/erasure.rb with container-readable permissions. Check bind mounts before starting anything.
3. Create an empty, isolated PostgreSQL 18.6 scratch instance with no published ports. Use the postgres owner to create role freedme_app NOLOGIN and database freedme_restore_check OWNER freedme_app. The dump omits ownership. Importing as postgres without switching roles leaves Rails unable to use the freedme schema. With pipefail enabled, prepend the following two statements to the decrypted SQL stream in the same psql session. Run psql -X -v ON_ERROR_STOP=1 --single-transaction against that scratch database only.

```sql
GRANT ALL ON SCHEMA public TO freedme_app;
SET ROLE freedme_app;
```

Run the Ruby fragment via bundle exec ruby in the recovered Rails image with networking disabled. Supply PRIVACY_BACKUP_KEY from the recovered .env privately and the encrypted .backup on stdin.

```ruby
require "active_support"
require "active_support/all"
key = [ENV.fetch("PRIVACY_BACKUP_KEY")].pack("H*")
data = ActiveSupport::MessageEncryptor.new(key, cipher: "aes-256-gcm", serializer: :json).decrypt_and_verify(STDIN.read)
abort unless data["format"] == 1 && data["identity_images_included"] == false
STDOUT.write data.fetch("database_sql")
```

4. Compare freedme schema tables, accounts, policies, listings, exchange counts and migration versions. Require zero non-null identity_document_uploads.image_ciphertext and zero analytics_events. Restore only referenced photos into the uploads volume under equipment_photos with Rails ownership. Check credentials and authorization in isolation. Reconcile any recent erasures and external deliveries before allowing workers to run.
5. After separate cutover approval, provision a fresh production database and runtime login with the original restricted grants. Repeat the verified import into that empty replacement, never into an existing live database. Restore edge configuration from deploy/production/edge and reissue TLS. Validate host firewall, staff 2FA, worker, private health checks, integrations and links before routing traffic. Reinstate the restricted backup credential, .offsite marker in the backup volume and timer units from dr. Create a new backup and verify S3 before opening traffic. Dispose of scratch data securely. Repeat a recovery drill after each major release.

## Permanent erasure

After the normal owner review and authorization, stop freedme-dr.timer and wait for the service to finish. Run sudo python3 -I /home/ubuntu/dr/backup.py purge-for-erasure on production only as part of that approved workflow. This deletes every managed remote backup and photo, verifies the prefix is empty and clears the .offsite guard under the Rails backup lock. Keep sync stopped until the reviewed local erasure succeeds. If it fails, resolve it before resuming. Create a fresh clean database backup, start freedme-dr.service and enable --now freedme-dr.timer. Verify the new objects and the marker. Never manually remove the marker. Include any temporary restore copies in the erasure review.

## Reporting recovery for production_V1.1 (NFR007, NFR008)

Check RELEASE.txt in config.tgz against commit d46876719c030a56d8db54ba60232814c8186e81.
The production image is freedme:catalog-7fed15. The weekly job is installed
separately. Keep its timer disabled during recovery and all drills.

* Check schema_migrations for 20261229000000 and 20261229010000. The first
  migration ships in the image. The second ships in weekly_report/ in
  config.tgz. If missing from a restored database, mount that Ruby file
  read-only under /app/db/migrate with the same filename and apply it to
  the replacement database after reviewing the restore. Verify that
  freedme.report_checkpoints exists. Preserve restored counters.
* Install activity.sql, cumulative.rb, fill.py, report.rb, run.rb and
  template.xlsx from weekly_report/ into /opt/freedme-weekly. Install
  freedme-weekly.service and freedme-weekly.timer into /etc/systemd/system.
  Run systemctl daemon-reload. Preview with WEEKLY_SEND=0 using the worker
  and read-only report mount specified in the service. The service itself
  sends real email. Check weekly_sent and weekly_sending before enabling
  the persistent timer on the sole active production host after cutover.

## Drill record

### 2026-12-29 UTC — production_V1.1 isolated startup passed (NFR003, NFR004, NFR007, NFR008)

Used the Oregon S3 release pair and 05:33:12 UTC managed database backup
with the independent SSM recovery key. CloudShell's VFS driver copies
each parent layer, so the drill combined the 31 verified layers in order,
applying whiteouts, and imported the merged filesystem with the archived
environment, working directory, user and command. The temporary image has
a different ID. Prefer the original docker load on a host with sufficient
space. No production credentials for external delivery were supplied.

The initial import as postgres restored rows but left the app without schema
access. The repeat from an empty cluster passed using the owner steps above.
After import, connect to the maintenance database in the isolated cluster.
Rename the scratch database to freedme_production to satisfy the Rails
startup check and enable LOGIN for freedme_app in that cluster only.
Use a private network namespace with loopback only, no published ports,
tmpfs database and media, and a separate disposable app container sharing
that namespace. Never point the drill at a production database endpoint.

* PostgreSQL 18.6 restored 65 application tables. Row counts matched all
  64 exported COPY sections. Analytics events and raw identity image
  counts were zero. All 24 migrations through 20261229010000 were present.
  Account, listing, exchange and policy version counts matched production.
  All referenced JPEGs authenticated and opened.
* Verified staff email decryption and generated a 12-chart preview without
  delivery. Rails returned 200 on /up, /, /equipment, /sign-in and
  /staff/sign-in. Anonymous /admin/analytics returned 403 and /activity
  returned 302. The journey worker stayed running through the 10-second
  smoke check with no logged worker errors.
* Successful repeat took 118 seconds including cleanup, excluding image
  preparation. This does not measure full host recovery. No public routing,
  TLS issuance, live SMS/email delivery or interactive MFA was exercised.
  The scratch containers and volumes were removed.

2026-12-29 06:03 UTC. Refreshed production_V1.1 (d468767). Verified
the previous encrypted pair at release-history/before-production_V1.1-d468767/
and the new pair at release/ by downloading and decrypting both with the
SSM recovery key. For rollback, authenticate the history objects using
the original release/ names. Staging copies were removed.

SHA-256 of decrypted production_V1.1 files

- config.tgz — 537e37f28c262ad12d6b8ce9ed5b0b6b51de244c1a6db58fabeeec2f60a34bbc
- rails.tar.gz — 73c7384e119aa94dfdffef329989fe0072d81dcdadd50384c6a9fc75c001d3b7

CloudShell's Docker VFS driver ran out of space during load. Checked all
31 layer digests directly against the image configuration and recovered
21 changed application files plus nine reporting files matching the tag.
The subsequent startup and database drill is recorded above.

2026-12-23 UTC, after public cutover (NFR007, NFR008). The release at that time
was freedme:launch-pages-20261223. Both release objects were downloaded,
decrypted with the SSM recovery key and checked against production after
replacement. The staged image loaded in isolated Docker and passed read-only,
network-disabled checks of team, support and SMS files. This check did not
restore the database. The configuration now includes freedme-edge/{Caddyfile,
compose.yaml,mode.conf} for www-only ACME and the backup alert script, timer,
unit and service drop-in. Reinstall those units and the drop-in on recovery.
Reissue HTTPS certificates on a fresh host. Keep secrets separate.

SHA-256 after decryption:

- config.tgz: 291d7a658ecb2d7564c0524a89c8f821e9dc10a9371a4b0162a943836839c82f
- rails.tar.gz: fbf651a23e554d942593468e31f550c50fa3bb63b3ca6ab19c51c73a6288e559
- OCI manifest: 0a754313fe561d5d94098558a03e04a37d17fd0b95132ee239d01854541eae50
- Image configuration: fd89435aabf78a1d031c9abbc46cc212243be7f70e91a76e86a4059fdea3b8c6

Previous encrypted pair: release-history/before-launch-pages-20261223/.
For isolated rollback read both objects from that prefix and retain the
original release/config.tgz and release/rails.tar.gz names as authenticated
data during decryption. Never mix versions or roll back user data with code.

2026-12-23 UTC. Downloaded and decrypted both release objects and compared them byte for byte. Retrieved the 05:31:40 UTC database backup from S3 and the key from SSM. Restored with the Rails image into an isolated network-disabled PostgreSQL 18.6 container on tmpfs. Matched 64 tables and one account, zero raw images and analytics events. Removed scratch container. No donor JPEG existed for an end-to-end media test.

## Backup email monitoring

Install alerts/backup_alert.py under /usr/local/lib/freedme and the two freedme-alert units under /etc/systemd/system. Install alert.conf in /etc/systemd/system/freedme-dr.service.d/. Set ALERT_TO to the approved operations mailbox in root-only /etc/freedme-alert.env. Reload systemd and enable --now freedme-alert.timer. The monitor reads the existing SES SMTP settings. Test with the approved recipient by running ALERT_TO="$recipient" python3 -I /usr/local/lib/freedme/backup_alert.py test as ubuntu. Verify inbox receipt separately.

A failed sync triggers the monitor immediately. It also checks every five minutes for an inactive timer, failure, a running job over 15 minutes or no successful exit for over 35 minutes. The sync itself fails on local backup age over 25 hours. Reminders repeat every six hours until a successful run. Intentional timer stops for erasure can trigger an alert. Check sudo journalctl -u freedme-alert.service for SES errors and sudo journalctl -u freedme-dr.service for the cause. Do not restart sync during an unfinished erasure. For rollback, disable --now freedme-alert.timer, remove only the alert.conf drop-in and reload systemd. This same-host monitor cannot alert during host loss, network loss or an SES outage.

## Independent instance monitoring (NFR005, NFR008)

In the Oregon Lightsail console open freedme-production → Metrics and check
freedme-production-availability. AWS evaluates StatusCheckFailed above zero
over one five-minute period and treats missing data as breaching. Email
notifications are configured for ALARM and OK. Confirm the regional email
contact shows Valid before relying on delivery. This check runs outside the
host and does not need Rails, SES credentials on the server, or public DNS.
Reference https://docs.aws.amazon.com/lightsail/2016-11-28/api-reference/API_PutAlarm.html

When alerted, check instance state, system and instance status metrics and
AWS service health. Confirm planned maintenance before intervening. If the
host responds, inspect Docker health, the proxy, database and worker. After
recovery verify the next S3 sync. Missing metrics can also trigger an alarm.
A healthy host does not establish that the website or authenticated journeys
work. Add separate public application checks after TLS and DNS cutover.

For a replacement instance, create an equivalent alarm for the new resource
and verify the email contact and alarm state before retiring the old alarm.
To roll back only this monitor, delete freedme-production-availability.
Keep the shared regional email contact and backup monitoring intact.

## Public application uptime (NFR005, NFR008)

The uptime/monitor.yaml CloudFormation template targets Oregon (us-west-2).
Deploy as freedme-production-uptime with the approved AlertEmail and
CAPABILITY_IAM. Confirm the SNS email subscription from the recipient's inbox.
Until confirmation, alarm emails cannot arrive. Check the subscription status,
both alarms, scheduled invocations and Lambda errors before relying on it.

The function checks www.freedme.org every minute over verified HTTPS. It
expects HTTP 200 and a known marker on the welcome page, Rails /up, a public
walker search and sign-in. Update markers when changing those pages.
It never signs in, submits a form or sends SMS. Authenticated actions and
background delivery require separate testing. Logs expire after 14 days.
Run python3 -B -m unittest discover -s uptime from deploy/production for
offline checks (requires Ruby with YAML).

For freedme-production-https, check /aws/lambda/freedme-production-uptime
for failed paths after two error periods. Inspect DNS, certificate validity,
Caddy, Rails and the database. Check for copy changes if only markers fail.
For freedme-production-uptime-missing, check EventBridge rule state, invoke
permission, Lambda throttles and CloudWatch ingestion. Five missing one-minute
periods are treated as breaching, subject to CloudWatch evaluation delay.
Confirm the next successful scheduled runs and OK notifications after recovery.
For maintenance, coordinate alert handling with the on-call recipient.
To retire this monitor remove only the uptime stack after preserving needed
logs. Keep the Lightsail instance alarm and backup alerts active.

## Automatic release snapshots (NFR003, NFR004, NFR007, NFR008)

The production freedme-release.timer polls GitHub every five minutes for
production_Vmajor.minor or production_Vmajor.minor.patch starting at V1.1.
Deploy before tagging and wait for verification before the next deployment.
It never runs tagged scripts. It compares changes since the trusted V1.0
baseline against /app and the separately installed reporting files, checks
both running image IDs, captures the actual Docker image and allowlisted
configuration, and reads back each encrypted object before writing an
authenticated READY.json. This is incremental source verification, not a
reproducible build. Review changes to deployment layout, exclusions, added
services and external dependencies before tagging. Update the installed
tools and operator kit separately when those change.

Check sudo systemctl status freedme-release.timer and sudo journalctl -u
freedme-release.service. The backup contact receives completion and failure
alerts. Investigate missing success, moved tags, failed uploads and stale
deployments. Fix drift and start the service again. Never move a tag.
Local receipts under /var/lib/freedme-release prevent duplicate work.
Stop the timer to pause. A machine outage may prevent alerts.

Use a clean operator environment with boto3, cryptography and recovery
permissions. List release-snapshots/TAG/COMMIT/ in the private bucket.
Select a run with READY.json and verify the commit separately in GitHub.
Run python3 archive/restore_release.py BUCKET PREFIX TAG COMMIT NEW_DIRECTORY
with the full prefix ending in slash. Require VERIFIED.json. Use this pair
in place of the legacy release/ files after fetching the environment and
managed data separately with fetch_recovery.py. Keep raw secrets private.
The V1.1 operator kit remains at recovery-tools/production_V1.1/d178d91/.
Each config includes archive/ with the installed guide, refresh and restore
scripts and units, plus the tagged guide if present. Do not execute archived
scripts without review. For rollback select an earlier verified pair and
check schema compatibility before following the isolated recovery procedure.
Keep the original release/ pair as fallback. Incomplete runs lack READY.json.
An independent operator can review and remove orphan runs. Never grant the
host deletion rights on snapshots. Preserve the key in SSM separately.

Install the archive scripts, units and RECOVERY.md in /opt/freedme-release,
with the bucket name in a private file named bucket. Install the units into
/etc/systemd/system and run systemctl daemon-reload. Restore the separate
report migration under ~/weekly-6cce9c/ as well. Review baseline and receipts
on a replacement server before enabling the timer. The backup user's separate
IAM policy allows only HTTPS from the production IP, GetObject and conditional
PutObject with If-None-Match * on release-snapshots/. Update this IP when
replacing production. No GitHub credentials or database dumps are in the job.

### Snapshot validation on 2026-12-29 UTC

CloudShell independently authenticated and decrypted the V1.1 snapshot
(run 9f46ed075e15ec60) using SSM. The image manifest matched production.
A repeat service start produced no duplicate. This test covered archive
retrieval only. See the earlier full startup drill for database checks.
The standalone bootstrap is release-snapshots/tools/restore_release-90174f25.py
with SHA-256 90174f2581735c6a01e7c73176c77c595d573a81dacfafabd56433af3cd8b418.
Use the service files in verified config.tgz, never the preliminary transfer
tarball under tools/. Recreate /etc/freedme-alert.env with ALERT_TO set to
the approved backup contact before starting the service.

### 2026-12-29 UTC — production_V1.2 isolated startup passed (NFR003, NFR004, NFR007, NFR008)

Oregon CloudShell restored automatic snapshot a2a4c162a2a3ee0c at
fe38e1050267a79ec95354b8983402292dedb6ce and the latest 05:33:12 UTC
managed database backup. The backup remained current through the drill.
The SSM key authenticated the archive and database. Verified the tagged
manual, OCI manifest, image configuration, all 31 layer contents and 21
application file hashes. Used the V1.1 VFS flattening procedure and an
isolated loopback namespace with no published ports and tmpfs data.

PostgreSQL 18.6 restored 65 application tables. All 64 COPY counts matched.
Account, listing, exchange and policy counts matched read-only production
totals. All 24 migrations through 20261229010000 were present. The app role
had schema and table access. Analytics events and raw identity images were
absent. All 11 referenced JPEGs authenticated and passed image verification.

Rails returned 200 on /up, /, /equipment, /sign-in and /staff/sign-in.
Anonymous /admin/analytics returned 403 and /activity returned 302. Staff
email decryption and a 12-chart workbook preview passed. The worker ran
for 10 seconds without logged errors. No live messaging was enabled.
The drill script took 195 seconds including image preparation and scratch
container cleanup, excluding PostgreSQL image download and final cache
removal. Docker inventory was empty afterward. Host provisioning, original
layered Docker load, DNS, TLS, interactive MFA and external deliveries
remain outside this timing and scope.

### 2026-12-30 UTC — production_V1.3 isolated startup passed (NFR003, NFR004, NFR007, NFR008)

Oregon CloudShell recovered the automatic S3 snapshot for commit
09aef60e62f1a22ec5a6106f729d0455143637a6 using the separate SSM key.
The latest managed backup was dated 2026-12-29 05:33:12 UTC, about
21 hours old at startup. It remained the latest through the drill.
The manifest, tagged manual, configuration, all 34 image layers and 43
application file hashes passed verification. The drill used the V1.1
flattened image procedure, loopback-only networking and tmpfs storage.

PostgreSQL 18.6 restored 65 application tables. All 64 COPY counts
matched. The restored database had 24 migrations through 20261229010000
and the application role passed schema and table access checks. Read-only
production totals matched 6 accounts, 5 listings, 3 exchanges, 11 policy
versions and 11 distinct referenced photos. All 11 JPEGs authenticated
and passed image verification. Raw identity images and analytics events
were absent. Counts alone cannot establish that every row is current.

All 14 sitemap pages, sitemap.xml, robots.txt, the Google verification
file, /up, /sign-in and /staff/sign-in returned 200. Anonymous requests
to /admin/analytics and /activity returned 403 and 302 respectively.
Staff email decryption and a 12-chart workbook preview passed. The worker
ran for 10 seconds without logged errors. No live messages were sent.

The script took 193 seconds including image preparation and scratch
cleanup. The initial PostgreSQL pull and final cache removal were excluded
from that time. Docker had no containers, images or volumes
after cleanup. The drill excluded a full host rebuild, original layered
Docker load, DNS and TLS cutover, interactive MFA and external deliveries.
