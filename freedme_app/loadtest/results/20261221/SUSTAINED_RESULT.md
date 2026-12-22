# Sustained staging load test

Result: PASS

Elapsed: 4089 seconds.

* http_reqs: {"count": 45715, "rate": 11.198840751871256}
* checks: {"rate": 1, "passes": 59560, "fails": 0}
* server_errors: {"rate": 0, "passes": 0, "fails": 45715}
* journeys_completed: {"count": 6930, "rate": 1.6976477394830536}
* http_req_duration{kind:page}: {"avg": 409.54557247114496, "min": 39.993315, "med": 153.643125, "max": 5749.676784, "p(90)": 1349.4862606000004, "p(95)": 1763.1345438000008}

Database invariants passed: no duplicate active requests; workflow inventory released; cancelled sharing revoked.



SSH tunnel closed. Downloaded private-key copies and local staging session file deleted.

This test used synthetic data, simulated integrations and an SSH tunnel. It does not measure production TLS, real media processing or mobile browser performance.
