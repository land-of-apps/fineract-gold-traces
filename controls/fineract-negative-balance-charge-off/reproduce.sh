#!/usr/bin/env bash
# Reproduce the base/head recordings for apache/fineract PR #6444.
# Needs: JDK 25 at $JAVA_HOME, Docker, the AppMap CLI and Java agent at ~/.appmap
# (see RUNBOOK.md Phase 0). Takes about 10 minutes, most of it two boot-jar builds.
set -euo pipefail

FINERACT=${FINERACT:-$HOME/repos/fineract}
BASE=d8e9014df3b90acdd982e6ed8d0ea69679636acd
HEAD=fc04c60951247ae70b7a3feb979f41945ba8c224
HERE=$(cd "$(dirname "$0")" && pwd)
export JAVA_HOME=${JAVA_HOME:-$HOME/.jdks/jdk-25.0.4.1+1}
export PATH="$JAVA_HOME/bin:$HOME/.appmap/bin:$PATH"

# every dependency checked by name before anything runs, so a missing tool is never read as a finding
"$HERE/bin/preflight.sh" --jdk 25 --docker --image postgres:16-alpine --python

[ -d "$FINERACT/.git" ] || git clone https://github.com/apache/fineract.git "$FINERACT"
cd "$FINERACT"
cp "$HERE/files/appmap.yml" appmap.yml
mkdir -p fineract-e2e-tests-runner/src/test/resources/features-appmap-probe logs traces
cp "$HERE/files/ChargeOffProbe.feature" fineract-e2e-tests-runner/src/test/resources/features-appmap-probe/

# a fresh database every run, so the two sides never see each other's rows
docker rm -f fineract-pg >/dev/null 2>&1 || true
docker run -d --name fineract-pg -p 5432:5432 -e POSTGRES_USER=root -e POSTGRES_PASSWORD=postgres postgres:16-alpine
until docker exec fineract-pg pg_isready -U root >/dev/null 2>&1; do sleep 2; done

record_side() { # <name> <commit>
  local side=$1 rev=$2
  git checkout -q "$rev"
  echo "== $side = $(git log -1 --format='%h committed %ci  %s' | cut -c1-110)"
  docker exec fineract-pg psql -U root -qc "drop database if exists fineract_default" -c "drop database if exists fineract_tenants"
  ./gradlew :fineract-provider:bootJar -x test -x cucumber -x spotlessCheck -x checkstyleMain -x checkstyleTest --console=plain
  # the server's defaults are jdbc:postgresql://localhost:5432, user root, password postgres
  for db in fineract_tenants fineract_default; do
    docker exec fineract-pg psql -U root -tc "select 1 from pg_database where datname='$db'" | grep -q 1 \
      || docker exec fineract-pg psql -U root -c "create database $db"
  done
  rm -rf tmp/appmap
  java -javaagent:"$HOME/.appmap/lib/java/appmap.jar" \
    -Dappmap.config.file="$PWD/appmap.yml" -Dappmap.output.directory="$PWD/tmp/appmap" \
    -Dappmap.recording.requests=true -Dspring.output.ansi.enabled=NEVER \
    -jar fineract-provider/build/libs/fineract-provider-1.16.0-SNAPSHOT.jar > "logs/$side-server.log" 2>&1 &
  local pid=$!
  until grep -q "FINERACT IS READY" "logs/$side-server.log"; do sleep 5; done
  INITIALIZATION_ENABLED=true TESTDB_USERNAME=root TESTDB_PASSWORD=postgres \
  ./gradlew :fineract-e2e-tests-runner:cucumber -x spotlessCheck -x allureReport \
    -Pcucumber.features=src/test/resources/features-appmap-probe -Pcucumber.tags=@AppMapProbe \
    --console=plain > "logs/$side-probe.log" 2>&1 || true   # fails on base: that is the finding
  kill "$pid"; wait "$pid" 2>/dev/null || true
  mkdir -p "traces/$side"
  # the charge-off request is the largest POST .../transactions recording
  python3 - "$side" <<'EOF'
import json, glob, shutil, sys
side = sys.argv[1]
best = None
for f in glob.glob('tmp/appmap/request_recording/*.appmap.json'):
    d = json.load(open(f))
    if any('http_server_request' in e and e['http_server_request']['path_info'].endswith('/transactions') for e in d['events']):
        if best is None or len(d['events']) > best[0]: best = (len(d['events']), f)
shutil.copy(best[1], f'traces/{side}/06_chargeoff.appmap.json')
print(side, 'charge-off recording:', best)
EOF
  grep -E "Wrong amount|scenarios \(" "logs/$side-probe.log" | sed 's/\x1b\[[0-9;]*m//g' || true
  appmap index --appmap-dir "traces/$side"
  appmap query tree "traces/$side/06_chargeoff.appmap.json" --appmap-dir "traces/$side" \
    | grep -A12 "Loan#getInstallmentsUpToTransactionDate" | cut -c1-160
}

record_side base "$BASE"
record_side head "$HEAD"
python3 "$HERE/files/compare.py" 06_chargeoff
echo "browse: appmap query ui --appmap-dir traces/head --port 8092"
