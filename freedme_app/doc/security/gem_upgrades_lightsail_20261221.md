# Lightsail deployment: controlled gem upgrades

Deployed 21 December 2026 Pacific (22 December UTC) to the existing production Lightsail instance. Requirement trace: NFR003 security and NFR004 privacy.

## Release

Deployed the three completed dependency groups and associated regression fixes: Rails 8.1.4.1, Puma 8.0.5, Rack 3.2.9, action_text-trix 2.1.21, Crass 1.0.10, and the previously tested sanitizer dependencies. Applied migration 20261222020000 to restrict PUBLIC function execution. No production seeds were loaded.

The 15-file update package was hash-verified. Application, configuration, database, library, and public source files were compared with the local candidate. Existing server tests were older than local tests, so the current test directory was synchronized. Two unrelated historical recording scripts differed and were left unchanged.

## Verification

- Built production image `freedme-rails-demo:gems-candidate-20261222` on Lightsail.
- A derivative test image added development/test gems and the current test suite, without changing application code. An initial attempt could not load the test-only debugger; a subsequent run identified stale server tests. Neither attempt changed the live application.
- Final server regression run: **227 tests, 4398 assertions, 0 failures, 0 errors, 0 skips**, seed 12345.
- Tests used a disposable PostgreSQL 18.6 container on an internal Docker network, with a non-superuser database owner, fictional seeds, simulated SMS, and no production credentials or data. Test database, network, environment files and derivative test image were removed.
- Encrypted managed backup completed before cutover. Prior production image retained as `freedme-rails-demo:before-gems-20261222`, with source backup retained on the host.
- Production web and worker switched together; both running with zero restarts at final inspection. Existing photo worker and database remained running.
- Verified exact upgraded gem versions, migration completion, and zero PUBLIC-executable functions in the application schema.
- Fourteen production HTTP checks passed: health, home, equipment, community/staff sign-in, registration, informational/policy pages, and expected unauthenticated redirects for donate, activity and account pages.
- Five rendered homepage assets returned HTTP 200.
- External HTTPS checks: privacy and SMS terms returned 200; protected home/equipment/sign-in routes retained expected 401 reviewer protection.
- Temporary SSH authorization removed and access revocation checked; local temporary key deleted.

## Limits

The full workflow suite passed against isolated fictional data, not live accounts. Production smoke checks did not send SMS/email, upload identity documents, or mutate live exchanges. These checks provide regression coverage, not proof that every possible behavior is defect-free. Seven dependency/advisory matches remain in MessagePack/WebSocket dependencies as recorded in the group 3 report; this deployment is not a clean security audit. No Git commit or push was performed.
