#!/usr/bin/env bash
# Control run: the same probe on base and head with NO AppMap agent attached.
# If the probe fails on base and passes on head here too, the defect is in the code,
# not an artifact of recording.
set -euo pipefail
FINERACT=${FINERACT:-$HOME/repos/fineract}
BASE=d8e9014df3b90acdd982e6ed8d0ea69679636acd
HEAD=fc04c60951247ae70b7a3feb979f41945ba8c224
HERE=$(cd "$(dirname "$0")" && pwd)
export JAVA_HOME=${JAVA_HOME:-$HOME/.jdks/jdk-25.0.4.1+1}
export PATH="$JAVA_HOME/bin:$PATH"
cd "$FINERACT"
mkdir -p fineract-e2e-tests-runner/src/test/resources/features-appmap-probe logs
cp "$HERE/files/ChargeOffProbe.feature" fineract-e2e-tests-runner/src/test/resources/features-appmap-probe/
docker rm -f fineract-pg >/dev/null 2>&1 || true
docker run -d --name fineract-pg -p 5432:5432 -e POSTGRES_USER=root -e POSTGRES_PASSWORD=postgres postgres:16-alpine >/dev/null
until docker exec fineract-pg pg_isready -U root >/dev/null 2>&1; do sleep 2; done

run_side() {
  local side=$1 rev=$2
  git checkout -q "$rev"
  echo "== $side = $(git log -1 --format='%h committed %ci') NO AGENT"
  docker exec fineract-pg psql -U root -qc "drop database if exists fineract_default" -c "drop database if exists fineract_tenants" >/dev/null
  ./gradlew :fineract-provider:bootJar -x test -x cucumber -x spotlessCheck -x checkstyleMain -x checkstyleTest --console=plain -q
  for db in fineract_tenants fineract_default; do docker exec fineract-pg psql -U root -qc "create database $db" >/dev/null; done
  java -Dspring.output.ansi.enabled=NEVER -jar fineract-provider/build/libs/fineract-provider-1.16.0-SNAPSHOT.jar > "logs/$side-noagent-server.log" 2>&1 &
  local pid=$!
  until grep -q "FINERACT IS READY" "logs/$side-noagent-server.log"; do sleep 5; done
  echo "javaagent flags on server process: $(tr '\0' ' ' < /proc/$pid/cmdline | grep -c javaagent || true)"
  INITIALIZATION_ENABLED=true TESTDB_USERNAME=root TESTDB_PASSWORD=postgres \
  ./gradlew :fineract-e2e-tests-runner:cucumber -x spotlessCheck -x allureReport \
    -Pcucumber.features=src/test/resources/features-appmap-probe -Pcucumber.tags=@AppMapProbe \
    --console=plain > "logs/$side-noagent-probe.log" 2>&1 || true
  kill "$pid"; wait "$pid" 2>/dev/null || true
  grep -E "Wrong amount|scenarios \(|steps \(" "logs/$side-noagent-probe.log" | sed 's/\x1b\[[0-9;]*m//g' || true
  ls tmp/appmap 2>/dev/null && echo "UNEXPECTED: recordings present" || echo "no recordings written (expected)"
}
run_side base "$BASE"
run_side head "$HEAD"
