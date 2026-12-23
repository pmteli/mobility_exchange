# Controlled dependency upgrade: group 1

Date: 21 December 2026 (Pacific). Branch: FreeDME_Pilot_V0.3. Baseline: release_candidate_1 / 00928b8. Requirement trace: NFR003 security and NFR004 privacy.

## Changes

Rails and its 12 framework component gems: 8.1.4 → 8.1.4.1.
Required sanitizer chain: rails-html-sanitizer 1.7.1 → 1.7.2; Loofah 2.25.2 → 2.25.3; Nokogiri 1.19.4 → 1.19.7 (all existing lockfile platforms).

Gemfile now requires Rails >= 8.1.4.1 within the 8.1 series. Resolved with `bundle lock --update rails --conservative`. The additional sanitizer updates are required by the patched Rails dependency chain. Puma, Rack and other locked gems remain unchanged.

Official release metadata: https://rubygems.org/gems/rails/versions/8.1.4.1

## Verification

- Separate Docker image freedme-rails-patch-test built successfully; running application images were not replaced.
- Zeitwerk eager-load check passed.
- JavaScript equipment upload validation/submission-lock test passed using the bundled current Node runtime.
- Baseline and patched Rails suites used the same dedicated local test database and seed 12345: both returned **226 runs, 3461 assertions, 6 failures, 0 errors, 0 skips**, with identical failing test names. No new failures observed; this is NOT a fully passing suite.
- The comparison baseline used the exact Git checkpoint source mounted into the old dependency image. Earlier diagnostic runs with stale image source or a mismatched fixture key were excluded.
- External provider credentials were excluded from the test environment. The local fixture encryption key was preserved so existing test records could be read.
- bundler-audit against RubySec revision 234f83b259e8afa6718b56585c5c0798fa84c776: 86 → 33 gem/advisory matches; 64 → 32 distinct advisories; 15 → 7 affected gems. Remaining: Puma, Rack, action_text-trix, crass, msgpack, websocket-driver, websocket-extensions.
- Brakeman: same 9 warning fingerprints, no scan errors. See initial audit report for triage.
- git diff --check passed.

## Pre-existing failures found during the baseline comparison

1. SMS catalog test treats the listing_rejection_comment fragment as a standalone message template.
2. How It Works test expects five recipient steps; current content has six.
3. Member guide test expects eight headings; current content has nine.
4. Team-page test expects the old coming-soon text.
5. Schema mapping test expects 60 tables; local test schema has 64.
6. Database permissions test finds three functions granting PUBLIC EXECUTE: assign_equipment_title, claim_equipment_title, mark_pickup_ready. Investigate and correct privileges with a forward migration rather than weakening the test. Production permissions were not queried.

## Release decision

Keep this as a local candidate update. No production/staging deployment, Git push, or application database migration was performed. Test cases themselves exercise database behavior against the dedicated local test database. Resolve the existing regression failures, especially the permission finding, before deployment. Then proceed to a separately reviewed Puma/Rack update, remaining sanitizer/editor dependencies, and other affected gems. Repeat regression and security checks after each group.

## Follow-up fixes — validated

- Move the rejection-comment fragment to `sms_fragments`; preserve the complete SMS template catalog and existing rejection-message regression tests.
- Update recipient-step and team-content assertions to match the approved content.
- Make Withdraw or delete equipment a fourth-level guide subsection, preserving eight main navigation sections.
- Add the missing EquipmentTitleClaim model, including its text primary key and listing relationship. Compare all actual schema tables with the SQL schema snapshot, then verify every table's model and associations.
- Revoke PUBLIC EXECUTE on existing application functions with a forward migration; remove the global default PUBLIC function grant for the migration role in this database. Preserve this rule in SQL exports. Keep the original permission assertion and add a behavioral test for newly created functions and owner execution.

PostgreSQL explains why schema-only default revocation cannot remove the built-in global function grant: https://www.postgresql.org/docs/18/sql-alterdefaultprivileges.html

### Final validation after fixes

Focused suite: **12 tests, 1008 assertions, 0 failures, 0 errors**.
Full suite with Rails 8.1.4.1: **227 tests, 4398 assertions, 0 failures, 0 errors, 0 skips** (seed 12345). Includes existing rejection-comment SMS tests and workflows exercising equipment-title and pickup triggers. `git diff --check` passed. Temporary test environment file removed.

This supersedes the earlier six-failure deployment hold for the local Rails patch candidate. The new permission migration was applied only to the local test database. Production and staging are unchanged; remaining dependency groups still require updates and verification before the overall security-upgrade work is complete. No commit or push was made in this follow-up.
