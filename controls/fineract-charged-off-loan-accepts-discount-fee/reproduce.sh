#!/usr/bin/env bash
# Reproduce the base/head recordings for apache/fineract PR #6431 (a charged-off
# working-capital loan and a new discount fee).
# Needs: JDK 25 at $JAVA_HOME, Docker, the AppMap CLI and Java agent at ~/.appmap.
# About 20 minutes, most of it two boot-jar builds.
set -euo pipefail

FINERACT=${FINERACT:-$HOME/repos/fineract}
BASE=4b95e9d5f576971e3e74fa20ab60edcf3ec01755
HEAD=1bb89089ebf8a00544d63f2fd23c3bff7cfe93c1
HERE=$(cd "$(dirname "$0")" && pwd)
export JAVA_HOME=${JAVA_HOME:-$HOME/.jdks/jdk-25.0.4.1+1}
export PATH="$JAVA_HOME/bin:$HOME/.appmap/bin:$PATH"
AGENT=${AGENT:-1}   # AGENT=0 runs the same probe with no -javaagent (the no-agent control)

# every dependency checked by name before anything runs, so a missing tool is never read as a finding
"$HERE/bin/preflight.sh" --jdk 25 --docker --image postgres:16-alpine --python

[ -d "$FINERACT/.git" ] || git clone https://github.com/apache/fineract.git "$FINERACT"
cd "$FINERACT"
cp "$HERE/files/appmap.yml" appmap.yml
mkdir -p fineract-e2e-tests-runner/src/test/resources/features-appmap-probe logs traces
cp "$HERE/files/ChargedOffDiscountFeeProbe.feature" fineract-e2e-tests-runner/src/test/resources/features-appmap-probe/

# a fresh database every run, so the two sides never see each other's rows
docker rm -f fineract-pg >/dev/null 2>&1 || true
docker run -d --name fineract-pg -p 5432:5432 -e POSTGRES_USER=root -e POSTGRES_PASSWORD=postgres postgres:16-alpine
until docker exec fineract-pg pg_isready -U root >/dev/null 2>&1; do sleep 2; done

ledger() { # <loan id> : m_wc_loan, balance, transactions, journal rows
  local L=$1
  docker exec fineract-pg psql -U root -d fineract_default -P pager=off \
    -c "select id, loan_status_id, is_charged_off, charged_off_on_date, discount, expected_maturedon_date from m_wc_loan where id=$L" \
    -c "select principal, principal_paid, total_disbursement, total_discount_fee, realized_income_from_discount_fee as realized, principal_written_off from m_wc_loan_balance where wc_loan_id=$L" \
    -c "select id, transaction_type_id as type, transaction_date as date, transaction_amount as amount, is_reversed as rev from m_wc_loan_transaction where wc_loan_id=$L order by id" \
    -c "select je.id, je.transaction_id as txn, je.entry_date, je.type_enum as dc, ga.gl_code, ga.name, je.amount, je.reversed
        from acc_gl_journal_entry je join acc_gl_account ga on ga.id=je.account_id
        where je.entity_type_enum=6 and je.entity_id=$L order by je.id" \
    -c "select ga.gl_code, ga.name, sum(case when je.type_enum=2 then je.amount else -je.amount end) as debit_minus_credit
        from acc_gl_journal_entry je join acc_gl_account ga on ga.id=je.account_id
        where je.entity_type_enum=6 and je.entity_id=$L group by 1,2 order by 1"
}

record_side() { # <name> <commit>
  local side=$1 rev=$2
  git checkout -q "$rev"
  echo "== $side = $(git log -1 --format='%h committed %ci  %s' | cut -c1-110)"
  docker exec fineract-pg psql -U root -qc "drop database if exists fineract_default" -c "drop database if exists fineract_tenants"
  ./gradlew :fineract-provider:bootJar -x test -x cucumber -x spotlessCheck -x checkstyleMain -x checkstyleTest --console=plain
  for db in fineract_tenants fineract_default; do docker exec fineract-pg psql -U root -c "create database $db"; done
  rm -rf tmp/appmap
  local agentopts=()
  [ "$AGENT" = 1 ] && agentopts=(-javaagent:"$HOME/.appmap/lib/java/appmap.jar" \
    -Dappmap.config.file="$PWD/appmap.yml" -Dappmap.output.directory="$PWD/tmp/appmap" -Dappmap.recording.requests=true)
  java "${agentopts[@]}" -Dspring.output.ansi.enabled=NEVER \
    -jar fineract-provider/build/libs/fineract-provider-1.16.0-SNAPSHOT.jar > "logs/$side-server.log" 2>&1 &
  local pid=$!
  until grep -q "Started ServerApplication\|APPLICATION FAILED" "logs/$side-server.log"; do sleep 5; done
  grep -q "APPLICATION FAILED" "logs/$side-server.log" && { echo "environment: server failed to start, see logs/$side-server.log"; exit 2; }
  curl -sk -o /dev/null -w "real request: GET /offices %{http_code}\n" -u mifos:password -H "Fineract-Platform-TenantId: default" \
    https://localhost:8443/fineract-provider/api/v1/offices
  INITIALIZATION_ENABLED=true TESTDB_USERNAME=root TESTDB_PASSWORD=postgres \
  ./gradlew :fineract-e2e-tests-runner:cucumber -x spotlessCheck -x allureReport \
    -Pcucumber.features=src/test/resources/features-appmap-probe/ChargedOffDiscountFeeProbe.feature \
    --console=plain 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > "logs/$side-probe.log" || true
  # scenario 1 fails on base (the fee is accepted), scenario 2 fails on head (the fee is refused): both expected
  kill "$pid"; wait "$pid" 2>/dev/null || true
  grep -E "Working Capital Loan created with ID|Expected call to fail|cannot be undone|is.charged.off|scenarios \(|steps \(" \
    "logs/$side-probe.log" | cut -c1-160
  # loan 1 is scenario 1 (the contract), loan 2 is scenario 2 (state only)
  for L in 1 2; do ledger "$L" | tee "logs/$side-loan$L-ledger.txt"; done
  if [ "$AGENT" = 1 ]; then
    mkdir -p "traces/$side"
    for L in 1 2; do for m in chargeOff makeDiscountFee undoChargeOff; do
      python3 "$HERE/files/tree.py" tmp/appmap "$L" "$m" | grep -v "SELECT\|Converter#\|Delinquency" \
        > "logs/$side-loan$L-$m-tree.txt"
    done; done
    tail -40 "logs/$side-loan1-makeDiscountFee-tree.txt"
    cp -r tmp/appmap "traces/$side/appmap"
    appmap index --appmap-dir "traces/$side/appmap" >/dev/null
  fi
}

record_side base "$BASE"
record_side head "$HEAD"
echo "browse: appmap query ui --appmap-dir traces/base/appmap --port 8092"
