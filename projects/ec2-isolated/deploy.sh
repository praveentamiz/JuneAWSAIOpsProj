#!/usr/bin/env bash
set -euo pipefail

bucket=${1:?Missing release bucket}
sha=${2:?Missing release commit}
digest=${3:?Missing release digest}
region=${4:?Missing AWS region}
[[ "$bucket" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]]
[[ "$sha" =~ ^[0-9a-f]{40}$ ]]
[[ "$digest" =~ ^[0-9a-f]{64}$ ]]
[[ "$region" == ap-south-2 ]]

cloud-init status --wait
base=/opt/telugu-pickles
release="$base/releases/$sha"
test -f "$base/.env" || { echo 'Missing application environment file' >&2; exit 1; }
install -d -m 700 "$release"
archive=$(mktemp)
trap 'rm -f "$archive"' EXIT
aws s3 cp "s3://$bucket/releases/$sha/application.tar.gz" "$archive" --region "$region" --no-progress
printf '%s  %s\n' "$digest" "$archive" | sha256sum -c -
tar -xzf "$archive" -C "$release"
cd "$release"
export COMPOSE_PARALLEL_LIMIT=1
compose=(docker compose --project-name telugu-pickles-isolated --env-file "$base/.env" -f docker-compose.ec2.yml)
"${compose[@]}" config --quiet
"${compose[@]}" build
"${compose[@]}" up -d
for attempt in $(seq 1 36); do
  if curl --fail --silent --show-error --max-time 5 http://127.0.0.1:3002/api/health >/dev/null; then
	echo 'Application and API health check passed.'
	exit 0
  fi
  sleep 5
done
"${compose[@]}" ps
echo 'Application did not become healthy on port 3002.' >&2
exit 1
