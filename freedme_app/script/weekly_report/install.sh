#!/bin/bash
set -euo pipefail
cd /home/ubuntu/freedme-production
test "$(hostname)" = ip-172-26-14-55
test -x /usr/bin/docker
src=$(dirname "$(realpath "$0")")
target=/opt/freedme-weekly
sudo install -d -m 755 "$target"
for file in report.rb cumulative.rb run.rb template.xlsx fill.py activity.sql; do
  sudo install -m 644 "$src/$file" "$target/$file"
done
systemd-analyze calendar 'Sun *-*-* 20:00:00 America/Los_Angeles'
sudo docker compose run --rm --no-deps -T -e WEEKLY_SEND=0 -v "$target:$target:ro" worker bin/rails runner "$target/run.rb"
sudo install -m 644 "$src"/freedme-weekly.{timer,service} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now freedme-weekly.timer
sudo systemctl is-active freedme-weekly.timer
TZ=America/Los_Angeles systemctl list-timers --all freedme-weekly.timer --no-pager
