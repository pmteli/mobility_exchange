# Controlled dependency upgrade: group 2 — Puma and Rack

Date: 21 December 2026 (Pacific). Branch: FreeDME_Pilot_V0.3. Requirement trace: NFR003 security and NFR004 privacy. This follows the Rails patch and the six regression fixes recorded in rails_patch_upgrade_20261221.md.

## Change scope

- Puma 8.0.2 → 8.0.5; Gemfile constraint `~> 8.0.4` keeps updates in the patched 8.0 series.
- Rack 3.2.7 → 3.2.9; explicit Gemfile constraint `~> 3.2.9` keeps updates in the patched 3.2 series.
- Resolved using `bundle lock --update puma rack --conservative`. Comparison with the immediately preceding lockfile confirmed no other gem versions changed.
- Official package references: https://rubygems.org/gems/puma/versions/8.0.5 and https://rubygems.org/gems/rack/versions/3.2.9.

## Verification

- Separate Docker image `freedme-http-patch-test` built successfully from Dockerfile.local. No running application was replaced.
- Actual Puma HTTP smoke checks on an ephemeral container, loopback only and no published host ports: `/up`, `/`, `/sign-in`, `/equipment` returned 200 HTML; `/donate` and `/activity` returned 302 for an unauthenticated visitor. Container removed afterward. These checks use the test environment; they do not verify production TLS or reverse-proxy configuration.
- Full regression suite (seed 12345): **227 runs, 4398 assertions, 0 failures, 0 errors, 0 skips**.
- bundler-audit 0.9.3, RubySec revision 234f83b259e8afa6718b56585c5c0798fa84c776: **33 → 15 gem/advisory matches**, **32 → 14 distinct advisories**. No remaining Puma or Rack matches in this snapshot. Remaining affected gems: action_text-trix, crass, msgpack, websocket-driver, websocket-extensions. This is not yet a clean dependency audit.
- Brakeman 8.1.0: same nine warning fingerprints as group 1, no new warnings.
- Temporary test environment includes local test database access and fixture key only; external provider credentials excluded.

Temporary test environment file removed after verification. `git diff --check` passed.

## Rollout

Local candidate only. No deployment, commit, or GitHub push performed. Next group should address remaining editor/sanitizer dependencies, followed by the remaining MessagePack/WebSocket dependencies, with the same testing gates. Overall production readiness still requires staging verification.
