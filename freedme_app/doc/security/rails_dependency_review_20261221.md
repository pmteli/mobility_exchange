# Rails code and dependency security checks — 21 December 2026

Scope: current local working tree of `freedme_app`, based on commit `394781b317b6fced0c2d8b09bc7346314084d168`. This is not a verification of deployed production files. Requirement trace: NFR003 (security), NFR004 (privacy).

## Results

- Brakeman 8.1.0: 79 checks, 9 warnings, no scan errors or ignored warnings. Manual review found no actionable vulnerability in these nine flagged paths; retain warnings for future review rather than silently suppressing them.
- bundler-audit 0.9.3: 86 gem/advisory matches, 64 distinct advisories, across 15 installed gems. Dependency check FAILED.
- Advisory database: freshly cloned RubySec ruby-advisory-db, revision `234f83b259e8afa6718b56585c5c0798fa84c776`.
- Match severities supplied by the database: 2 critical, 13 high, 28 medium, 13 low, 30 unspecified. These are match counts, not distinct exploitable application issues.
- Scanners ran in disposable containers with the application source mounted read-only. No production access, exploit attempts, application changes, upgrades, or deployment were performed.

## Dependency findings

The patched ranges below are advisory metadata, not a tested upgrade combination. Select versions satisfying every applicable advisory and dependency constraint, then run the Rails tests and repeat both audits.

| Gem | Installed | Matches | Patched ranges reported |
| --- | --- | ---: | --- |
| action_text-trix | 2.1.19 | 6 | >= 2.1.20 |
| actionmailbox | 8.1.4 | 1 | >= 8.1.4.1; ~> 8.0.5, >= 8.0.5.2 |
| actionpack | 8.1.4 | 7 | >= 8.1.4.1; ~> 8.0.5, >= 8.0.5.2 |
| actionview | 8.1.4 | 4 | >= 8.1.4.1; ~> 8.0.5, >= 8.0.5.2 |
| activestorage | 8.1.4 | 7 | >= 8.1.4.1; ~> 8.0.5, >= 8.0.5.2 |
| activesupport | 8.1.4 | 2 | >= 8.1.4.1; ~> 8.0.5, >= 8.0.5.2 |
| crass | 1.0.8 | 2 | >= 1.0.10; >= 1.0.9 |
| loofah | 2.25.2 | 6 | >= 2.25.3 |
| msgpack | 1.8.5 | 1 | >= 1.8.7 |
| nokogiri | 1.19.4 | 24 | >= 1.19.5 |
| puma | 8.0.2 | 9 | >= 8.0.3; >= 8.1.2; ~> 7.2.2; ~> 7.2.3; ~> 8.0.4 |
| rack | 3.2.7 | 9 | >= 3.1.24, < 3.2; >= 3.2.8; >= 3.2.9; ~> 2.2, >= 2.2.26; ~> 2.2.25; ~> 2.2.26; ~> 3.1.23; ~> 3.1.24 |
| rails-html-sanitizer | 1.7.1 | 2 | >= 1.7.2 |
| websocket-driver | 0.8.2 | 5 | >= 0.9.0; >= 0.9.1; >= 0.9.2 |
| websocket-extensions | 0.1.5 | 1 | >= 0.2.0 |

Prioritize Rails 8.1.4.1 or a later compatible patched release, Puma, Rack, and the HTML/XML sanitization dependency chain. The installed Rails configuration disables Action Mailbox, Action Text, Active Storage, and Action Cable engines. Findings in those dependencies have reduced apparent exposure in this configuration, but they remain in the lockfile; do not treat disabled engines as a substitute for patching or a complete reachability analysis. No claim is made that every advisory is reachable through FreeDME.

## Brakeman review

| Flagged paths | Review disposition |
| --- | --- |
| `privacy/erasure.rb:101,104` SQL interpolation | Table/trigger identifiers come from the static, frozen TRIGGERS mapping. No request input enters those identifiers. Apparent false positives. |
| `journeys/authentication.rb:24`; `journeys/mobile_change.rb:11,56` SQL interpolation | Interpolated lock identifiers are converted to signed integers by `unpack1('q>')`. Arbitrary SQL text cannot survive that conversion. Apparent false positives. |
| `journeys/workflow.rb:119`; `photo_screenings_controller.rb:15`; `equipment_photos_controller.rb:24` file access | All flagged paths pass through Photos.path, which accepts only 36 hex/hyphen characters followed by `.jpg`, with no slash or traversal sequence. New keys are generated UUIDs; moderator deletion and image serving also check access. Apparent false positives for the flagged file-path issue, not a comprehensive authorization audit. |
| `design_preview/show.html.erb:1` dynamic render | Controller restricts screen to a fixed allowlist and item to integer 1–7. Apparent false positive. |

## Next steps and limits

1. Upgrade affected dependencies in a controlled change; run regression tests covering authentication, uploads, sanitization, and donor/recipient/moderator workflows.
2. Repeat the dependency audit with a fresh database and review any remaining matches.
3. Continue staging authorization/privacy tests and a scoped web scan after the dependency fixes.

These checks do not certify OWASP Top 10 compliance. They do not cover host/container OS packages, Python background-removal dependencies, browser assets outside the Ruby dependency tree, infrastructure configuration, or all business-logic/access-control issues. Brakeman used the installed scanner version; its latest-version enforcement was not invoked.

## Advisory references

- [GHSA-3p5x-v65h-jx8c](https://github.com/basecamp/trix/security/advisories/GHSA-3p5x-v65h-jx8c)
- [GHSA-9hhj-54w9-5589](https://github.com/basecamp/trix/security/advisories/GHSA-9hhj-54w9-5589)
- [GHSA-9r93-g3mq-3hqw](https://github.com/basecamp/trix/security/advisories/GHSA-9r93-g3mq-3hqw)
- [GHSA-gvfx-pgvh-w672](https://github.com/basecamp/trix/security/advisories/GHSA-gvfx-pgvh-w672)
- [GHSA-jx3j-h6w8-gwh2](https://github.com/basecamp/trix/security/advisories/GHSA-jx3j-h6w8-gwh2)
- [GHSA-pwv5-32x7-7276](https://github.com/basecamp/trix/security/advisories/GHSA-pwv5-32x7-7276)
- [GHSA-5957-c7qm-m469](https://github.com/rails/rails/security/advisories/GHSA-5957-c7qm-m469)
- [GHSA-2586-8ghr-69fj](https://github.com/rails/rails/security/advisories/GHSA-2586-8ghr-69fj)
- [GHSA-2gff-2mmg-m73p](https://github.com/rails/rails/security/advisories/GHSA-2gff-2mmg-m73p)
- [GHSA-gmj8-hvj3-49mw](https://github.com/rails/rails/security/advisories/GHSA-gmj8-hvj3-49mw)
- [GHSA-r9jg-fmfx-2gv6](https://github.com/rails/rails/security/advisories/GHSA-r9jg-fmfx-2gv6)
- [GHSA-rwvh-fw6r-pwvp](https://github.com/rails/rails/security/advisories/GHSA-rwvh-fw6r-pwvp)
- [GHSA-wm3x-v3qw-4jh3](https://github.com/rails/rails/security/advisories/GHSA-wm3x-v3qw-4jh3)
- [GHSA-x6mj-8jx9-qhqv](https://github.com/rails/rails/security/advisories/GHSA-x6mj-8jx9-qhqv)
- [GHSA-2p2f-4rq4-gjwc](https://github.com/rails/rails/security/advisories/GHSA-2p2f-4rq4-gjwc)
- [GHSA-68p9-83h6-5wpj](https://github.com/rails/rails/security/advisories/GHSA-68p9-83h6-5wpj)
- [GHSA-rq8q-p985-fjq7](https://github.com/rails/rails/security/advisories/GHSA-rq8q-p985-fjq7)
- [GHSA-v6rj-xm57-3p59](https://github.com/rails/rails/security/advisories/GHSA-v6rj-xm57-3p59)
- [GHSA-3f4q-8x5m-76v8](https://github.com/rails/rails/security/advisories/GHSA-3f4q-8x5m-76v8)
- [GHSA-3w93-6hmw-whh4](https://github.com/rails/rails/security/advisories/GHSA-3w93-6hmw-whh4)
- [GHSA-4v2w-w6g6-f8f8](https://github.com/rails/rails/security/advisories/GHSA-4v2w-w6g6-f8f8)
- [GHSA-f3w6-w445-fwh9](https://github.com/rails/rails/security/advisories/GHSA-f3w6-w445-fwh9)
- [GHSA-hfr4-8rjc-97m2](https://github.com/rails/rails/security/advisories/GHSA-hfr4-8rjc-97m2)
- [GHSA-p2pm-g2h6-7j5j](https://github.com/rails/rails/security/advisories/GHSA-p2pm-g2h6-7j5j)
- [GHSA-v924-7rp8-4mxh](https://github.com/rails/rails/security/advisories/GHSA-v924-7rp8-4mxh)
- [GHSA-2w9f-fxwj-w2qf](https://github.com/rails/rails/security/advisories/GHSA-2w9f-fxwj-w2qf)
- [GHSA-8474-xrp6-wh69](https://github.com/rails/rails/security/advisories/GHSA-8474-xrp6-wh69)
- [GHSA-cpc4-vxpc-8mf7](https://github.com/rgrove/crass/security/advisories/GHSA-cpc4-vxpc-8mf7)
- [GHSA-r354-rvfx-wqvc](https://github.com/rgrove/crass/security/advisories/GHSA-r354-rvfx-wqvc)
- [GHSA-345x-3rq2-jfrm](https://github.com/flavorjones/loofah/security/advisories/GHSA-345x-3rq2-jfrm)
- [GHSA-h6v6-rg66-fqj4](https://github.com/flavorjones/loofah/security/advisories/GHSA-h6v6-rg66-fqj4)
- [GHSA-jcff-cj73-4w4f](https://github.com/flavorjones/loofah/security/advisories/GHSA-jcff-cj73-4w4f)
- [GHSA-m3x9-938q-5767](https://github.com/flavorjones/loofah/security/advisories/GHSA-m3x9-938q-5767)
- [GHSA-mf2j-8f84-cc9q](https://github.com/flavorjones/loofah/security/advisories/GHSA-mf2j-8f84-cc9q)
- [GHSA-p9wj-w8xq-vjx6](https://github.com/flavorjones/loofah/security/advisories/GHSA-p9wj-w8xq-vjx6)
- [CVE-2026-126366](https://nvd.nist.gov/vuln/detail/CVE-2026-126366)
- [GHSA-3w22-6jfg-527w](https://github.com/sparklemotion/nokogiri/security/advisories/GHSA-3w22-6jfg-527w)
- [GHSA-4p39-36wj-23h4](https://github.com/sparklemotion/nokogiri/security/advisories/GHSA-4p39-36wj-23h4)
- [GHSA-v995-44v6-5fqm](https://github.com/sparklemotion/nokogiri/security/advisories/GHSA-v995-44v6-5fqm)
- [GHSA-4v6q-hvv7-49h9](https://github.com/puma/puma/security/advisories/GHSA-4v6q-hvv7-49h9)
- [GHSA-86xc-wrr9-xmmq](https://github.com/puma/puma/security/advisories/GHSA-86xc-wrr9-xmmq)
- [GHSA-jm4r-w4xx-qxw7](https://github.com/puma/puma/security/advisories/GHSA-jm4r-w4xx-qxw7)
- [GHSA-m5xw-3hrw-qcmf](https://github.com/puma/puma/security/advisories/GHSA-m5xw-3hrw-qcmf)
- [GHSA-r885-m39c-939g](https://github.com/puma/puma/security/advisories/GHSA-r885-m39c-939g)
- [GHSA-rf6g-xhmp-gm7v](https://github.com/puma/puma/security/advisories/GHSA-rf6g-xhmp-gm7v)
- [GHSA-rhww-p99c-hgj9](https://github.com/puma/puma/security/advisories/GHSA-rhww-p99c-hgj9)
- [GHSA-x646-wp7c-h9mg](https://github.com/puma/puma/security/advisories/GHSA-x646-wp7c-h9mg)
- [GHSA-xw3h-pgr9-3vg7](https://github.com/puma/puma/security/advisories/GHSA-xw3h-pgr9-3vg7)
- [CVE-2026-142590](https://nvd.nist.gov/vuln/detail/CVE-2026-142590)
- [CVE-2026-142591](https://nvd.nist.gov/vuln/detail/CVE-2026-142591)
- [CVE-2026-142592](https://nvd.nist.gov/vuln/detail/CVE-2026-142592)
- [CVE-2026-142593](https://nvd.nist.gov/vuln/detail/CVE-2026-142593)
- [CVE-2026-142594](https://nvd.nist.gov/vuln/detail/CVE-2026-142594)
- [GHSA-2j8w-xcrc-x985](https://github.com/rack/rack/security/advisories/GHSA-2j8w-xcrc-x985)
- [GHSA-5v64-555j-wjxm](https://github.com/rack/rack/security/advisories/GHSA-5v64-555j-wjxm)
- [GHSA-p8x9-v4hv-2w4g](https://github.com/rack/rack/security/advisories/GHSA-p8x9-v4hv-2w4g)
- [GHSA-wvg4-6p58-3gh3](https://github.com/rack/rack/security/advisories/GHSA-wvg4-6p58-3gh3)
- [GHSA-cpgf-5mjf-73p7](https://github.com/rails/rails-html-sanitizer/security/advisories/GHSA-cpgf-5mjf-73p7)
- [GHSA-h7wh-q2qr-458c](https://github.com/rails/rails-html-sanitizer/security/advisories/GHSA-h7wh-q2qr-458c)
- [CVE-2026-140011](https://nvd.nist.gov/vuln/detail/CVE-2026-140011)
- [CVE-2026-140015](https://www.cve.org/CVERecord?id=CVE-2026-140015)
- [CVE-2026-140016](https://nvd.nist.gov/vuln/detail/CVE-2026-140016)
- [CVE-2026-144293](https://www.cve.org/CVERecord?id=CVE-2026-144293)
- [CVE-2026-144294](https://www.cve.org/CVERecord?id=CVE-2026-144294)
