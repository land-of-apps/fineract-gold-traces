# Walkthrough: reproduce the FINERACT-2790 finding on a clean machine

Every step is one block of commands followed by the line you should see before moving on.
The output shown is pasted from a run of these exact steps on 2026-09-21 against a fresh
clone, not typed from memory. `reproduce.sh` in this directory runs steps 3 to 9 unattended,
so if you would rather watch than type, run that and read along here.

## The two revisions, with times

| | commit | committed (UTC) | what it is |
| --- | --- | --- | --- |
| base | `d8e9014df3b90acdd982e6ed8d0ea69679636acd` | 2026-09-14 17:14 | apache/fineract `main` before PR #6444, the commit the PR was built on |
| fix | `0a14bccb5681c498df4774ea282cab747bcff12b` | 2026-09-15 09:34 (authored) | the PR's single commit |
| head | `fc04c60951247ae70b7a3feb979f41945ba8c224` | 2026-09-15 12:05 | `main` after the PR, its merge commit |

Base is the earlier state, head the later. The defect is present at base and gone at head.

## What you need on the machine

Linux x86_64 with Docker, git, curl, python3 and about 12 GB free. No Node, npm, IDE or
compiler. Network access to `github.com`, `raw.githubusercontent.com`,
`objects.githubusercontent.com`, Maven Central (or a mirror) and Docker Hub. Two Fineract
builds and two server starts take about 20 minutes on a 4-core box.

## Step 1. AppMap CLI, from the release manifest (not npm, not /releases/latest)

```sh
mkdir -p ~/.appmap/bin ~/.appmap/lib/java
MANIFEST=https://raw.githubusercontent.com/getappmap/appmap-js/release-manifests/appmap-latest.json
ASSET=appmap-linux-x64
entry=$(curl -fsSL "$MANIFEST" | tr -d ' \n\t' | grep -o "{\"name\":\"$ASSET\"[^}]*}")
url=$(printf '%s' "$entry" | sed -n 's/.*"url":"\([^"]*\)".*/\1/p')
digest=$(printf '%s' "$entry" | sed -n 's/.*"digest":"sha256:\([0-9a-f]*\)".*/\1/p')
curl -fsSL -o ~/.appmap/bin/appmap "$url"
echo "$digest  $HOME/.appmap/bin/appmap" | sha256sum -c -
chmod +x ~/.appmap/bin/appmap
export PATH="$HOME/.appmap/bin:$PATH"
appmap --version
```

Expect:

```
/home/you/.appmap/bin/appmap: OK
3.203.0
```

Why the manifest: the appmap-js repository also tags a scanner package, so GitHub's
`/releases/latest` can point at the wrong artifact. The manifest names the CLI release and
carries a sha256 for each asset.

## Step 2. AppMap Java agent, from Maven Central

```sh
curl -fsSL -o ~/.appmap/lib/java/appmap.jar \
  https://repo1.maven.org/maven2/com/appland/appmap-agent/1.30.1/appmap-agent-1.30.1.jar
unzip -p ~/.appmap/lib/java/appmap.jar META-INF/MANIFEST.MF | grep -i "Premain\|Implementation-Version"
```

Expect a `Premain-Class` line. Nothing else goes into the Fineract build for this: the agent
is attached to the server JVM with `-javaagent`, so the project's Gradle files are untouched.

## Step 3. JDK 25 and the clone

Fineract at these commits requires Java 25 (the Gradle wrapper pins Gradle 9.7.1 and
downloads itself).

```sh
mkdir -p ~/.jdks && cd ~/.jdks
curl -fsSL -o jdk25.tar.gz "https://api.adoptium.net/v3/binary/latest/25/ga/linux/x64/jdk/hotspot/normal/eclipse"
tar xzf jdk25.tar.gz && export JAVA_HOME=$PWD/$(tar tzf jdk25.tar.gz | head -1 | cut -d/ -f1)
export PATH="$JAVA_HOME/bin:$PATH" && java -version 2>&1 | head -1
git clone https://github.com/apache/fineract.git ~/repos/fineract && cd ~/repos/fineract
git log -1 --format='%h %ci %s' d8e9014df3b90acdd982e6ed8d0ea69679636acd
git log -1 --format='%h %ci %s' fc04c60951247ae70b7a3feb979f41945ba8c224
```

Expect:

```
openjdk version "25.0.4.1" ...
d8e9014df3 2026-09-14 18:14:35 +0100 Merge pull request #6410
fc04c60951 2026-09-15 13:05:51 +0100 Merge pull request #6444
```

(If Maven Central answers 429 on your network, put Google's read-only mirror
`https://maven-central.storage-download.googleapis.com/maven2` in `~/.gradle/init.gradle`.
Nothing in the project changes.)

## Step 4. Put the two review files in place

Both are in `files/` here. Neither touches production code or the project's own tests.

```sh
CASE=/path/to/goldtrace-examples/fineract-negative-balance-charge-off
cp $CASE/files/appmap.yml appmap.yml
mkdir -p fineract-e2e-tests-runner/src/test/resources/features-appmap-probe
cp $CASE/files/ChargeOffProbe.feature fineract-e2e-tests-runner/src/test/resources/features-appmap-probe/
```

`appmap.yml` records five loan-account packages and nothing else. `ChargeOffProbe.feature`
is the PR's own Cucumber scenario with the PR's assertions removed and three invariants put
in their place: after the charge-off the loan is `ACTIVE`, it has `455.54` outstanding, and
the schedule has four periods with the fourth being the same-day 50.00 down payment. Those
are the numbers the transaction ledger says. The PR's own feature at base asserted the wrong
numbers and passed, which is why a probe was needed.

## Step 5. A fresh PostgreSQL

```sh
docker rm -f fineract-pg 2>/dev/null; docker run -d --name fineract-pg -p 5432:5432 \
  -e POSTGRES_USER=root -e POSTGRES_PASSWORD=postgres postgres:16-alpine
until docker exec fineract-pg pg_isready -U root; do sleep 2; done
```

Expect `... accepting connections`. The server's defaults are
`jdbc:postgresql://localhost:5432`, user `root`, password `postgres`, so no Fineract config
is needed. Fineract's own `createDB` Gradle task is MariaDB-only; the databases are created
with `psql` in the next step.

## Step 6. Base: build, start under the agent, run the probe

```sh
git checkout -q d8e9014df3b90acdd982e6ed8d0ea69679636acd
for db in fineract_tenants fineract_default; do docker exec fineract-pg psql -U root -c "create database $db"; done
./gradlew :fineract-provider:bootJar -x test -x cucumber -x spotlessCheck -x checkstyleMain -x checkstyleTest --console=plain | tail -2
rm -rf tmp/appmap; mkdir -p logs traces/base
java -javaagent:$HOME/.appmap/lib/java/appmap.jar \
  -Dappmap.config.file=$PWD/appmap.yml -Dappmap.output.directory=$PWD/tmp/appmap \
  -Dappmap.recording.requests=true -Dspring.output.ansi.enabled=NEVER \
  -jar fineract-provider/build/libs/fineract-provider-1.16.0-SNAPSHOT.jar > logs/base-server.log 2>&1 &
until grep -q "FINERACT IS READY" logs/base-server.log; do sleep 5; done
grep -m1 "AppMap agent version" logs/base-server.log
INITIALIZATION_ENABLED=true TESTDB_USERNAME=root TESTDB_PASSWORD=postgres \
./gradlew :fineract-e2e-tests-runner:cucumber -x spotlessCheck -x allureReport \
  -Pcucumber.features=src/test/resources/features-appmap-probe -Pcucumber.tags=@AppMapProbe \
  --console=plain > logs/base-probe.log 2>&1
sed 's/\x1b\[[0-9;]*m//g' logs/base-probe.log | grep -E "Actual amount|expected amount|scenarios \("
kill %1
```

Expect, at base:

```
BUILD SUCCESSFUL
AppMap agent version 1.30.1 starting
org.opentest4j.AssertionFailedError: [Wrong amount in Loan total outstanding. Actual amount is: 505.54 - But expected amount is: 455.54]
2 scenarios (2 failed)
38 steps (35 passed, 1 skipped, 2 failed)
```

The probe **fails at base**. 505.54 is what the loan summary row says is outstanding, 50.00
more than the 455.54 the ledger says. That failure is the finding. Everything from here is
about showing where it comes from.

## Step 7. Pick out the charge-off recording and read it

The agent wrote one recording per HTTP request under `tmp/appmap/request_recording/`. The
charge-off is the largest `POST .../transactions`.

```sh
python3 - <<'EOF'
import json, glob, shutil
best = max((len(json.load(open(f))['events']), f) for f in glob.glob('tmp/appmap/request_recording/*.appmap.json')
           if any('http_server_request' in e and e['http_server_request']['path_info'].endswith('/transactions')
                  for e in json.load(open(f))['events']))
shutil.copy(best[1], 'traces/base/06_chargeoff.appmap.json'); print(best)
EOF
appmap index --appmap-dir traces/base
appmap query tree traces/base/06_chargeoff.appmap.json --appmap-dir traces/base > /tmp/base.tree
echo "installments returned: $(grep -m1 getInstallmentsUpToTransactionDate /tmp/base.tree | grep -o 'LoanRepaymentScheduleInstallment@' | wc -l)"
echo "installments copied:   $(grep -c 'LoanRepaymentScheduleInstallment#copyFrom' /tmp/base.tree)"
grep calculateTotalOverpayment /tmp/base.tree | sed 's/^ *//' | cut -c1-140
```

Expect, at base:

```
(2884, 'tmp/appmap/request_recording/..._fineract-provider_api_v1_loans_2_transactions.appmap.json')
installments returned: 3
installments copied:   8
CALL   org/apache/fineract/portfolio/loanaccount/service/LoanBalanceService#calculateTotalOverpayment [0ms]  → EUR 150.00
CALL   org/apache/fineract/portfolio/loanaccount/service/LoanBalanceService#calculateTotalOverpayment [0ms]  → EUR 50.00
CALL   org/apache/fineract/portfolio/loanaccount/service/LoanBalanceService#calculateTotalOverpayment [0ms]  → EUR 50.00
CALL   org/apache/fineract/portfolio/loanaccount/service/LoanBalanceService#calculateTotalOverpayment [0ms]  → EUR 50.00
```

(The first 150.00 is an intermediate value while the transactions are being replayed and is
the same on both sides. The `copyFrom` count is for the whole request, of which the schedule
rebuild is 3 here and 4 at head.)

Read it as: the schedule rebuild asked for the installments up to the transaction date and
got **three**, copied three of them in the rebuild (8 copies on the request, against 9 at
head), and then computed a **50.00 overpayment**. The fourth
installment, the same-day down payment (`fromDate == dueDate == 10 June`), was left out by
`Loan#getInstallmentsUpToTransactionDate`, whose filter is `transactionDate.isAfter(fromDate)`.
The 50.00 paid against it that morning then has nowhere to go and becomes "overpaid".

## Step 8. Head: the same, on the merge commit

```sh
git checkout -q fc04c60951247ae70b7a3feb979f41945ba8c224
docker exec fineract-pg psql -U root -c "drop database fineract_default" -c "drop database fineract_tenants"
for db in fineract_tenants fineract_default; do docker exec fineract-pg psql -U root -c "create database $db"; done
# ... then exactly the block of step 6 with base -> head, and step 7 with traces/head
```

Expect, at head:

```
2 scenarios (2 passed)
38 steps (38 passed)
```

and from the tree:

```
(2928, 'tmp/appmap/request_recording/..._fineract-provider_api_v1_loans_1_transactions.appmap.json')
installments returned: 4
installments copied:   9
CALL   org/apache/fineract/portfolio/loanaccount/service/LoanBalanceService#calculateTotalOverpayment [0ms]  → EUR 150.00
CALL   org/apache/fineract/portfolio/loanaccount/service/LoanBalanceService#calculateTotalOverpayment [0ms]  → EUR 0.00
CALL   org/apache/fineract/portfolio/loanaccount/service/LoanBalanceService#calculateTotalOverpayment [0ms]  → EUR 0.00
CALL   org/apache/fineract/portfolio/loanaccount/service/LoanBalanceService#calculateTotalOverpayment [0ms]  → EUR 0.00
```

Four installments, one more copy, overpayment 0.00, probe green. The PR's new private helper
`keepInstallmentsStartingOnTransactionDate` puts the same-day installment back into the list.
Private methods are not in the recording, so it shows as the list going from 3 to 4 and the
`copyFrom` count following it.

## Step 9. Confirm nothing else on the request changed

```sh
python3 $CASE/files/compare.py 06_chargeoff
```

From this run:

```
== base: 2884 events
  ret calculateTotalOverpayment: ['EUR 150.00', 'EUR 50.00', 'EUR 50.00', 'EUR 50.00']
  ret getTotalOutstanding: ['EUR 0.00', 'EUR 0.00', 'EUR 455.54']
== head: 2928 events
  ret calculateTotalOverpayment: ['EUR 150.00', 'EUR 0.00', 'EUR 0.00', 'EUR 0.00']
  ret getTotalOutstanding: ['EUR 0.00', 'EUR 0.00', 'EUR 455.54', 'EUR 0.00']
```

Expect the SQL-by-table counts to match on both sides except one fewer SELECT on
`m_loan_transaction_repayment_schedule_mapping` at head (17 to 16), the same six GL journal
rows, and the only differing return values to be the installment list size and the
overpayment. Full table in `REVIEW.md`.

## Step 10. See it

```sh
appmap query ui --appmap-dir traces/head --port 8092   # and traces/base on another port
```

Open the charge-off recording, search for `calculateTotalOverpayment`, and compare its return
value across the two tabs.

## What this does and does not show

It shows a defect that was live on `main` from at least 2026-09-14 17:14 UTC until
2026-09-15 12:05 UTC, that the project's own passing test asserted, and that the PR removes
without changing any SQL, GL posting or other return value on the path. It does not exercise
the PR's second change (`isPrincipalExceedingRunningBalance` in `LoanRepaymentScheduleService`),
which this scenario never reaches, so no claim is made about it.

## Control: the same probe with no agent attached

To rule out the recording itself as the cause, `no-agent-control.sh` runs the same probe on
both commits with the server started by plain `java -jar`, no `-javaagent`, no `appmap.yml`,
against a fresh database. Output from 2026-09-21 is in
`files/evidence/no-agent-control-2026-09-21.log`:

```text
== base = d8e9014df3 committed 2026-09-14 18:14:35 +0100 NO AGENT
javaagent flags on server process: 0
AssertionFailedError: [Wrong amount in Loan total outstanding. Actual amount is: 505.54 - But expected amount is: 455.54]
2 scenarios (2 failed)
no recordings written (expected)
== head = fc04c60951 committed 2026-09-15 13:05:51 +0100 NO AGENT
javaagent flags on server process: 0
2 scenarios (2 passed)
no recordings written (expected)
```

The defect is asserted by the HTTP response the probe reads, not by anything in a trace. The
traces only locate it, at `getInstallmentsUpToTransactionDate` returning 3 rather than 4.
