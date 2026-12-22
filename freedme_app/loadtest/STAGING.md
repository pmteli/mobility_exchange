# AWS load-test staging

Provisioned 21 December 2026 for isolated load testing. This is not production.

* Region: us-west-2 (Oregon), zone A.
* Instance: `freedme-loadtest`, Ubuntu 24.04 LTS.
* Plan: 2 GB RAM, 2 vCPUs, 60 GB SSD, public IPv4, $12/month billed hourly.
* Approved budget: $15 including tax, for up to one month. Delete the instance
  after testing and no later than 21 January 2027 unless its budget is renewed.
  Stopping an instance does not stop Lightsail instance charges. This document
  does not implement an automatic deletion or billing cap.
* Obtain the current staging IP from the Lightsail console; it is not static.
* App directory: `/home/ubuntu/freedme-loadtest`.
* Docker project: `freedme-loadtest`; configuration: `loadtest/compose.yaml`.
* App listens on host loopback `127.0.0.1:3003` only. PostgreSQL has no host port.
* No production database, uploaded documents, or production provider credentials
  are used. SMS, email, analytics and AWS scanning are disabled/simulated.
* Default Lightsail HTTP firewall rule remains; there is no public HTTP listener.

## Access and repeat testing

Use the Lightsail browser SSH console to administer this instance. Temporary
setup keys must be removed after use. Do not reuse production SSH credentials.

The prepared origin is `http://host.docker.internal:3303`, reached from a local
Docker k6 container via an encrypted SSH tunnel:

```sh
ssh -N -L 127.0.0.1:3303:127.0.0.1:3003 ubuntu@STAGING_IP
```

Use an explicitly authorized SSH credential. The app is not publicly exposed;
HTTP travels only over loopback/the local Docker gateway and the SSH tunnel.
These runs do not measure the production TLS/reverse-proxy path.

Refresh private test sessions on the staging server before testing:

```sh
cd /home/ubuntu/freedme-loadtest/loadtest
docker compose --env-file .env -f compose.yaml exec --user 0:0 web bin/rails runner loadtest/sessions.rb
```

Copy `generated/sessions.json` and `generated/upload.png` privately to an isolated
local harness directory with `run.js`. Keep directories mode 0700 and sessions
mode 0600. Do not overwrite local-environment sessions or commit these files.
Run k6 on the local computer, not on the server under test:

```sh
docker run --rm -v "$PWD:/work" -w /work \
  -e BASE_URL=http://host.docker.internal:3303 -e MODE=smoke \
  grafana/k6:1.4.2 run run.js
```

Then run `burst`, `submit`, `contention` as separate short checks. Run `load` only
when ready for the 68-minute stepped test. Contention intentionally leaves one
request active on its dedicated item; reset that synthetic scenario before
repeating it. See README.md for scope, invariants and monitoring.

Remove temporary sessions and SSH keys from the local computer after testing.
The disposable synthetic database remains available for later runs.
