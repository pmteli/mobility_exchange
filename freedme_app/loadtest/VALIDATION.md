# Local harness validation — 21 December 2026

This validates the test harness, not production/Lightsail capacity. Tests ran against the isolated local Docker project with 500 fictional listings, 20 member accounts, and 100 cancelled history records. No AWS resources were created and no real messages were sent.

| Check | HTTP requests | Checks passed | Page p95 | Server errors |
|---|---:|---:|---:|---:|
| smoke | 14 | 20 | 405 ms | 0% |
| burst | 51 | 61 | 1291 ms | 0% |
| submit | 16 | 21 | 411 ms | 0% |
| contention | 21 | 21 | 383 ms | 0% |

- Smoke: request → donor offer → recipient accepts pickup → recipient cancels; equipment becomes available.
- Burst: ten users browse and load actual synthetic equipment image endpoints.
- Submit: five donors each submit twice concurrently; exactly five successful submissions and five duplicate-name rejections.
- Contention: ten recipients request one item; exactly one winner.
- Database invariants: no conflicting active requests; no leftover active requests for workflow items; cancelled sharing grants revoked.

At the time of this local validation, the 68-minute ramp/soak run had not been performed. It subsequently passed on staging; see results/20261221/SUSTAINED_RESULT.md. Sessions are private and short-lived; regenerate before the next testing day. Baseline fixtures are deliberately small and do not establish real-photo bandwidth or AWS scanning performance. Login/OTP costs and rate limits are outside the timed workload.

Next: run the full profile on a separate Lightsail instance matching production, with k6 on another machine. Provisioning requires approval for the temporary AWS resource.
