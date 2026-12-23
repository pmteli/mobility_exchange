#!/usr/bin/env bash
# FR036. Build only from a committed release. No local secrets or review tools.
set -euo pipefail
cd "$(dirname "$0")/../.."
revision=$(git rev-parse --verify "${1:-HEAD}^{commit}")
prefix=$(git rev-parse --show-prefix)
cd "$(git rev-parse --show-toplevel)"
git archive "$revision:${prefix%/}" -- Gemfile Gemfile.lock Rakefile config.ru .ruby-version app bin config db/migrate db/seeds.rb docs/PRIVACY_OPERATIONS.txt lib public vendor script deploy/lightsail/Dockerfile \
  ':(exclude)public/journeys' ':(exclude)public/reviewer-demo.html' ':(exclude)public/simulation' \
  ':(exclude)app/views/design_preview' ':(exclude)app/views/test_data' ':(exclude)script/recordings' \
  ':(exclude)script/tests' ':(exclude)app/services/journeys/local_policy.rb' ':(exclude)config/master.key' ':(exclude)config/credentials/*.key' |
  docker build -f deploy/lightsail/Dockerfile -t "freedme:${revision:0:12}" -
