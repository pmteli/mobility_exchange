# AWS staging validation — 21 December 2026

Target: `freedme-loadtest`, Oregon, 2 GB RAM / 2 vCPU / 60 GB SSD.
Fresh Ubuntu 24.04, Rails production configuration, PostgreSQL 18.6, five Puma
threads and the journey worker. External services disabled. Load generator ran
on the local computer through an SSH tunnel, not on the staging instance.

Initial dataset: 500 fictional equipment listings, 20 community accounts,
one fixture moderator and 100 cancelled exchanges. Upload tests added five more
listings. The contention scenario intentionally leaves one pending request.

| Check | HTTP requests | Passed checks | Page p95 | Thresholds |
| --- | ---: | ---: | ---: | --- |
| smoke | 14 | 20 | 366 ms | Pass |
| burst | 51 | 61 | 1060 ms | Pass |
| submit | 16 | 21 | 290 ms | Pass |
| contention | 21 | 21 | 284 ms | Pass |

All four checks had zero server/network errors and no failed checks. The smoke
check completed request → offer → acceptance → cancellation. Five pairs of
concurrent identical submissions each created exactly one listing and rejected
the duplicate. Ten recipients racing for one item produced exactly one winner.

After short tests the server had approximately 1 GB available memory and 53 GB
free disk; these are snapshots, not peak measurements or capacity guarantees.
The app binds only to 127.0.0.1:3003 and PostgreSQL has no published host port.

The subsequent 68-minute stepped load/soak run passed; see results/20261221/SUSTAINED_RESULT.md. These short checks do
not establish sustained capacity, depleted CPU-credit behavior, real photo
bandwidth, AWS scanning performance, SMS/email delivery, background removal,
production TLS/proxy performance, or mobile browser Core Web Vitals.

Aggregate raw k6 summaries are stored locally under the ignored
`loadtest/generated/aws-20261221/` directory. No session credentials are included
in this report. See STAGING.md for access, approved budget and teardown deadline.

Cleanup verified: temporary SSH setup key removed from the server; a new login
with that key was rejected. Local private key and staging sessions were deleted,
and the SSH tunnel was closed. Existing Lightsail browser SSH access remains.
