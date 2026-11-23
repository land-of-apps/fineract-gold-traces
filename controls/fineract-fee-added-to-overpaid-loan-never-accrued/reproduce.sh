#!/usr/bin/env bash
# Reproduce the base/head recordings for apache/fineract PR #6332 (a fee added to a working-capital loan that is
# already overpaid is settled from the overpayment and, in due-date accrual mode, never accrued).
# Needs: JDK 25 at $JAVA_HOME, Docker, the AppMap CLI and Java agent at ~/.appmap.
# About 25 minutes, most of it two boot-jar builds.
set -euo pipefail

FINERACT=${FINERACT:-$HOME/repos/fineract}
BASE=f5ff16756975a60c2518ad6bc3a5dcad573d4b65
HEAD=02b49e20fd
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
cp "$HERE/files/ChargeAddedToOverpaidLoanProbe.feature" fineract-e2e-tests-runner/src/test/resources/features-appmap-probe/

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

  # probe 1 (loan 1): 40 fee added while 100 overpaid, loan stays OVERPAID, two COBs after the due date
  # probe 2 (loan 2): 40 fee added while 30 overpaid, loan reopens, the due-date COB sweep reaches it (control)
  INITIALIZATION_ENABLED=true TESTDB_USERNAME=root TESTDB_PASSWORD=postgres \
  ./gradlew :fineract-e2e-tests-runner:cucumber -x spotlessCheck -x allureReport \
    -Pcucumber.features=src/test/resources/features-appmap-probe/ChargeAddedToOverpaidLoanProbe.feature \
    --console=plain 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > "logs/$side-probe.log" || true
  grep -E "✘|does not match|but was|scenarios \(|steps \(" "logs/$side-probe.log" | cut -c1-200

  kill "$pid"; wait "$pid" 2>/dev/null || true

  # the stored result per loan: status (700 = OVERPAID, 300 = ACTIVE), balance, transactions (type 1 = disbursement,
  # 2 = repayment, 10 = accrual) and the GL balance per account
  for loan in 1 2; do
    echo "== loan $loan"
    docker exec fineract-pg psql -U root -d fineract_default -P pager=off \
      -c "select id, loan_status_id, is_charged_off, charged_off_on_date from m_wc_loan where id=$loan" \
      -c "select * from m_wc_loan_balance where wc_loan_id=$loan" \
      -c "select id, transaction_type_id as type, transaction_date, transaction_amount, is_reversed from m_wc_loan_transaction where wc_loan_id=$loan order by id" \
      -c "select ga.gl_code, ga.name, sum(case when je.type_enum=2 then je.amount else -je.amount end) as debit_minus_credit from acc_gl_journal_entry je join acc_gl_account ga on ga.id=je.account_id where je.entity_type_enum=6 and je.entity_id=$loan group by 1,2 order by 1"
  done | tee "logs/$side-loans-transactions-balances-journal.txt"

  if [ "$AGENT" = 1 ]; then
    python3 "$HERE/files/tree.py" tmp/appmap | tee "logs/$side-trees.txt"
    mkdir -p "traces/$side"; cp -r tmp/appmap "traces/$side/appmap"
    appmap index --appmap-dir "traces/$side/appmap" >/dev/null
  fi
}

record_side base "$BASE"
record_side head "$HEAD"
echo "browse: appmap query ui --appmap-dir traces/base/appmap --port 8092"
