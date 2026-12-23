# Controlled dependency upgrade: MessagePack and WebSocket libraries

Date: 22 December 2026 (Pacific). Branch: FreeDME_Pilot_V0.3. Requirement trace: PRS NFR003 security; NFR004 test isolation.

## Changes

Conservative targeted Bundler resolution changed only:

- msgpack 1.8.5 → 1.8.8.
- websocket-driver 0.8.2 → 0.9.2.
- websocket-extensions 0.1.5 → 0.3.0 (driver now requires >= 0.2.0).

No unrelated gem upgrades. Existing Rails/Puma/Rack/Trix/Crass upgrades remain intact. Official release listings: https://rubygems.org/gems/msgpack/versions/1.8.8, https://rubygems.org/gems/websocket-driver/versions, https://rubygems.org/gems/websocket-extensions/versions.

## Verification

- Built separate Docker image `freedme-websocket-patch-test` successfully with Ruby 3.4.10 and the complete candidate source.
- Full Rails regression suite, seed 12345: **229 tests, 4442 assertions, 0 failures, 0 errors, 0 skips**.
- Tests used the dedicated local test database, existing fixture key, simulated SMS, test email and disabled analytics; no live provider credentials were supplied.
- Bundler Audit 0.9.3 with refreshed RubySec revision `a07e0103decfb6670508f343abb428d34b0f8120`: **zero results**, down from seven gem/advisory matches in the preceding group. No advisories were suppressed or ignored for this upgrade.
- Initial automatic advisory download could not run because the test image lacks Git. Refreshed the existing host advisory checkout and reran the audit with that database mounted read-only; the successful result is from this rerun.
- Brakeman: nine existing warnings, zero errors, no new warning fingerprints relative to group 3. A clear dependency audit does not imply the application has no security issues.
- `git diff --check` passed. Temporary test environment file removed.

Private local evidence: `/tmp/freedme-websocket-build.log`, `/tmp/freedme-websocket-tests.log`, `/tmp/freedme-websocket-audit/dependencies.json`, `/tmp/freedme-websocket-audit/brakeman.json`.

## Rollout status

Local candidate complete. No production or staging deployment, Git commit or push performed. The candidate includes the previously tested search-input validation fix and current welcome page. Production still needs the MessagePack/WebSocket updates and search-input fix; the welcome page was deployed separately.
