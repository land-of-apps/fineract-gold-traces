#!/usr/bin/env bash
# Reproduce the base/head recordings for apache/fineract PR #6417 (fixed interest of a re-aged
# equal-amortization loan in the "unpaid payable not due" summary bucket).
# Needs: JDK 25 at $JAVA_HOME, Docker, the AppMap CLI and Java agent at ~/.appmap.
# About 25 minutes, most of it two boot-jar builds.
set -euo pipefail

FINERACT=${FINERACT:-$HOME/repos/fineract}
BASE=02b49e20fd9a0b705ddac74258fefe68e647cc61
HEAD=4b95e9d5f576971e3e74fa20ab60edcf3ec01755
HERE=$(cd "$(dirname "$0")" && pwd)
export JAVA_HOME=${JAVA_HOME:-$HOME/.jdks/jdk-25.0.4.1+1}
export PATH="$JAVA_HOME/bin:$HOME/.appmap/bin:$PATH"
AGENT=${AGENT:-1}   # AGENT=0 runs the same probe with no -javaagent (the no-agent control)
API=https://localhost:8443/fineract-provider/api/v1
H=(-sk -u mifos:password -H "Fineract-Platform-TenantId: default" -H "Content-Type: application/json")

# every dependency checked by name before anything runs, so a missing tool is never read as a finding
"$HERE/bin/preflight.sh" --jdk 25 --docker --image postgres:16-alpine --python

[ -d "$FINERACT/.git" ] || git clone https://github.com/apache/fineract.git "$FINERACT"
cd "$FINERACT"
cp "$HERE/files/appmap.yml" appmap.yml
mkdir -p fineract-e2e-tests-runner/src/test/resources/features-appmap-probe logs traces
rm -f fineract-e2e-tests-runner/src/test/resources/features-appmap-probe/*.feature
cp "$HERE/files/FixedInterestTillDateProbe.feature" fineract-e2e-tests-runner/src/test/resources/features-appmap-probe/

# a fresh database every run, so the two sides never see each other's rows
docker rm -f fineract-pg >/dev/null 2>&1 || true
docker run -d --name fineract-pg -p 5432:5432 -e POSTGRES_USER=root -e POSTGRES_PASSWORD=postgres postgres:16-alpine
until docker exec fineract-pg pg_isready -U root >/dev/null 2>&1; do sleep 2; done

summary() { # <date> <run cob> : move the business date, optionally run COB on loan 2, read its summary
  local d=$1 cob=$2
  curl "${H[@]}" -o /dev/null -X POST "$API/businessdate" -d "{\"type\":\"BUSINESS_DATE\",\"date\":\"$d\",\"dateFormat\":\"dd MMMM yyyy\",\"locale\":\"en\"}"
  [ "$cob" = 1 ] && curl "${H[@]}" -o /dev/null -X POST "$API/jobs/LOAN_COB/inline" -d '{"loanIds":[2]}'
  curl "${H[@]}" "$API/loans/2?associations=repaymentSchedule&staffInSelectedOfficeOnly=false" | python3 -c '
import json,sys; j=json.load(sys.stdin); s=j["summary"]
print("%-18s notDueInterest=%-6s interestOutstanding=%-6s interestCharged=%-6s interestPaid=%-6s totalOutstanding=%s" % (sys.argv[1], s.get("totalUnpaidPayableNotDueInterest"), s.get("interestOutstanding"), s.get("interestCharged"), s.get("interestPaid"), s.get("totalOutstanding")))' "$d"
}

record_side() { # <name> <commit>
  local side=$1 rev=$2
  git checkout -q "$rev"
  echo "== $side = $(git log -1 --format='%h committed %ci  %s' | cut -c1-110)"
  docker exec fineract-pg psql -U root -qc "drop database if exists fineract_default" -c "drop database if exists fineract_tenants"
  ./gradlew :fineract-provider:bootJar -x test -x cucumber -x spotlessCheck -x checkstyleMain -x checkstyleTest --console=plain
  for db in fineract_tenants fineract_default; do docker exec fineract-pg psql -U root -qc "create database $db"; done
  rm -rf tmp/appmap
  local agentopts=()
  [ "$AGENT" = 1 ] && agentopts=(-javaagent:"$HOME/.appmap/lib/java/appmap.jar" \
    -Dappmap.config.file="$PWD/appmap.yml" -Dappmap.output.directory="$PWD/tmp/appmap" -Dappmap.recording.requests=true)
  java "${agentopts[@]}" -Dspring.output.ansi.enabled=NEVER \
    -jar fineract-provider/build/libs/fineract-provider-1.16.0-SNAPSHOT.jar > "logs/$side-server.log" 2>&1 &
  local pid=$!
  until grep -q "Started ServerApplication\|APPLICATION FAILED" "logs/$side-server.log"; do sleep 5; done
  grep -q "APPLICATION FAILED" "logs/$side-server.log" && { echo "environment: server failed to start, see logs/$side-server.log"; exit 2; }
  curl "${H[@]}" -o /dev/null -w "real request: GET /offices %{http_code}\n" "$API/offices"

  # scenario 1: the PR's contract (fails on base at 15 March with 0.71); scenario 2: the same loan left after its re-age
  INITIALIZATION_ENABLED=true TESTDB_USERNAME=root TESTDB_PASSWORD=postgres \
  ./gradlew :fineract-e2e-tests-runner:cucumber -x spotlessCheck -x allureReport \
    -Pcucumber.features=src/test/resources/features-appmap-probe/FixedInterestTillDateProbe.feature \
    --console=plain 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > "logs/$side-probe.log" || true
  grep -E "✘|Wrong amount|scenarios \(|steps \(" "logs/$side-probe.log" | cut -c1-200

  # day by day on loan 2: GET /loans/2 summary after each COB, from the re-age date to the second due date
  curl "${H[@]}" -o /dev/null -X PUT "$API/configurations/name/enable-business-date" -d '{"enabled":true}'
  {
    summary "15 March 2024" 0
    for d in "16 March 2024" "17 March 2024" "20 March 2024" "25 March 2024" "31 March 2024" "01 April 2024" "02 April 2024" "16 April 2024" "01 May 2024" "02 May 2024"; do summary "$d" 1; done
  } | tee "logs/$side-loan2-summary-by-date.txt"

  docker exec fineract-pg psql -U root -d fineract_default -P pager=off \
    -c "select id, transaction_type_enum as type, transaction_date as date, amount, interest_portion_derived as interest, is_reversed as rev from m_loan_transaction where loan_id=2 and transaction_date>='2024-03-14' order by transaction_date, id" \
    -c "select installment, fromdate, duedate, principal_amount, interest_amount, interest_completed_derived, obligations_met_on_date from m_loan_repayment_schedule where loan_id=2 order by installment" \
    | tee "logs/$side-loan2-transactions-and-schedule.txt"

  kill "$pid"; wait "$pid" 2>/dev/null || true
  if [ "$AGENT" = 1 ]; then
    for d in 2024-03-15 2024-03-16 2024-03-25 2024-04-01 2024-05-01; do
      python3 "$HERE/files/tree.py" x tmp/appmap 2 "$d"; echo
    done | tee "logs/$side-summary-trees.txt"
    mkdir -p "traces/$side"; cp -r tmp/appmap "traces/$side/appmap"
    appmap index --appmap-dir "traces/$side/appmap" >/dev/null
  fi
}

record_side base "$BASE"
record_side head "$HEAD"
echo "browse: appmap query ui --appmap-dir traces/base/appmap --port 8092"
