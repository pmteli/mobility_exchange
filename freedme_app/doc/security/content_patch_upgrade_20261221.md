# Controlled dependency upgrade: group 3 — Trix and Crass

Date: 21 December 2026 (Pacific). Branch: FreeDME_Pilot_V0.3. Requirement trace: NFR003 security and NFR004 privacy. Follows the Rails and HTTP dependency upgrades and regression fixes.

## Change scope

- action_text-trix 2.1.19 → 2.1.21.
- crass 1.0.8 → 1.0.10.
- Resolved using `bundle lock --update action_text-trix crass --conservative`. Comparison with the immediately preceding lockfile confirmed that only these two versions changed. Existing Rails constraints remain in place; no application behavior changes were needed.
- The application has no custom Trix editor integration in app, test, or config sources.

## Verification

- Separate Docker image `freedme-content-patch-test` built successfully using Dockerfile.local and Ruby 3.4.10. No running application was replaced.
- Full Rails regression suite (seed 12345): **227 runs, 4398 assertions, 0 failures, 0 errors, 0 skips**.
- bundler-audit 0.9.3 with RubySec revision `234f83b259e8afa6718b56585c5c0798fa84c776`: **15 → 7 gem/advisory matches**, **14 → 6 distinct advisories**. No remaining Trix or Crass matches in this snapshot.
- Remaining matches: msgpack (1), websocket-driver (5), websocket-extensions (1). This is not yet a clean dependency audit.
- Brakeman 8.1.0: same nine warning fingerprints as group 2, zero scan errors, no new warnings.
- Test configuration used the dedicated local test database and existing fixture key; external provider credentials were excluded. Temporary configuration removed after verification.
- `git diff --check` passed.

## Rollout

Local candidate only: no deployment, commit, or GitHub push. MessagePack and WebSocket dependencies remain for the next controlled upgrade group. Production readiness requires staging verification in addition to these local checks.
