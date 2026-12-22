#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -f .env ]]; then
  umask 077
  python3 - <<'PY'
import secrets
from pathlib import Path
Path('.env').write_text('\n'.join(k+'='+secrets.token_hex(32) for k in ['LOADTEST_DB_PASSWORD','LOADTEST_DB_ADMIN_PASSWORD','LOADTEST_SECRET'])+'\n')
PY
fi
mkdir -p generated
chmod 700 generated
docker compose --env-file .env -f compose.yaml up -d loadtest-db
docker compose --env-file .env -f compose.yaml build web
docker compose --env-file .env -f compose.yaml run --rm web bin/rails db:prepare
docker compose --env-file .env -f compose.yaml run --rm --user 0:0 web bin/rails runner loadtest/prepare.rb
docker compose --env-file .env -f compose.yaml up -d web worker
# Container-local markers are recreated in the actual serving container.
docker compose --env-file .env -f compose.yaml exec --user 0:0 web bin/rails runner loadtest/sessions.rb
