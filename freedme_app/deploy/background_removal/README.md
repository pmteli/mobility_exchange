# Moderator background removal (FR006, FR008)

Optional self-hosted presentation editing. No donor photos are sent to an external API.
The original JPEG and its moderation result are never replaced. A separate transparent
PNG is held in PostgreSQL, limited to 5 MB. The moderator previews it, explicitly applies
it, and can restore the original. No image is generated or retouched: the model predicts
an alpha mask; RGB pixels come from the uploaded photo (resized to at most 1600px).
The lightweight u2netp model can miss fine frames/spokes. Review before applying.

## Runtime

Build the normal Rails image with the new application code first. Apply migrations before
starting updated Rails processes. Then, from the application root:

```sh
docker compose --project-directory . --env-file .env.db \
  -f deploy/lightsail/compose.yaml -f deploy/background_removal/compose.yaml build photo_worker
docker compose --project-directory . --env-file .env.db \
  -f deploy/lightsail/compose.yaml -f deploy/background_removal/compose.yaml up -d web photo_worker
```

Use the combined configuration for future deployments. The worker image inherits the Rails
image, so rebuild both when application code changes. No public port or Docker socket is
exposed. The worker uses the existing private database and upload volume. Only build time
requires internet downloads; the model is baked into the image. It processes one job at a
time, with 0.5 CPU, a 768 MB container memory cap, 90-second image timeout and 64 MB temporary
filesystem. Confirm host headroom before enabling; these caps do not reserve RAM or guarantee
quality. Rails logs go to stdout in production. Monitor job failures and memory under load.

Pending work is durable. Duplicate clicks reuse the job. Interrupted processing is marked
failed after five minutes; a moderator can retry. A processing failure does not change the
original or any publication state. The web and SMS worker never load the image model.

## Moderator workflow

Listing Reviews: select “Remove background / Restore original” for a photo. Published
items also expose “Manage photo backgrounds” on the equipment detail page to moderators.
Queue removal, refresh the preview, inspect it, then apply it. Return to the same page to
restore the original. Donors/recipients cannot preview unapplied versions or edit them.
The public photo URL retains existing visibility restrictions. Applied PNGs are served with
the correct content type and no-store caching. Equipment approval still screens originals.

## Retention and rollback

Photo-row deletion cascades to its PNG/edit record, including permanent account erasure.
Applied edits are copied to new photo rows when approval or edits retain that original.
Existing managed database backups include PNG records, and the existing backup erasure
workflow applies. Privacy review fingerprints include edit status and output digests.
“Restore original” is a display rollback, retaining the preview for reuse.

To pause new processing, set BACKGROUND_REMOVAL_ENABLED=false on web and stop photo_worker.
Existing applied photos and restore controls remain usable. Do not drop the migration until
all applied edits have been restored or exported and backup implications reviewed.

## Local verification

The supplied walker JPEG completed offline in a read-only container with the above limits:
10.4 seconds and 385 MiB peak processor RSS. This is a local smoke-test measurement, not a
production capacity guarantee; the Rails worker adds memory overhead. The output was a
transparent PNG. Thin equipment parts still require moderator inspection before applying.

## Pilot deployment — 21 December 2026

Enabled on mobility-exchange-test using the combined Lightsail/background-removal Compose
configuration. The web, journey worker and photo worker are running. An on-server smoke test
produced an RGBA PNG in 2.4 seconds without applying an edit to any stored photo. The web
health check passed; the external reviewer authentication gate remains enabled. Both new
migrations (photo edits and ready-for-pickup state) were applied without seeding.

Future releases must build the Rails image first, rebuild the photo worker, and restart
**web, worker and photo_worker** with both Compose files. The existing managed encrypted
backup mechanism covers the pre-migration backup; no independent database dump was created.
