#!/usr/bin/env python3
# usage: tree.py <appmap dir> <loan id> <ChargeOff|WriteOff|DiscountFeeAdjustment>
# Finds the POST /working-capital-loans/<id>/transactions recording that runs the matching handler
# (WorkingCapitalLoan{ChargeOff,WriteOff}WriteServiceImpl, or makeDiscountFeeAdjustment; the agent does not keep the
# ?command= query string) and prints the request line, the discount-fee terminal-correction calls with their
# parameters and return values, the transaction rows it inserts and the journal entries it posts.
import glob
import json
import re
import sys

KEEP = re.compile(
    r"^(processFinalDiscountFeeAmortization|undoFinalDiscountFeeAmortization|restateFinalDiscountFeeAmortization"
    r"|recalculateRealizedIncome|queryNetAmortized|sumNetAmortization|reverseLiveCorrections|ensureFinalCorrection"
    r"|postJournalEntriesForDiscountFeeAmortization|postJournalEntriesForDiscountFeeAmortizationAdjustment"
    r"|restateJournalEntriesForDiscountFeeAmortization|restateJournalEntriesForDiscountFeeAmortizationAdjustment"
    r"|postReversalJournalEntries|discountFeeAmortization|discountFeeAmortizationAdjustment|discountFeeAdjustment|makeDiscountFeeAdjustment|postJournalEntriesForDiscountFeeAdjustment|getUnrealizedIncomeFromDiscountFee"
    r"|getTotalDiscountFee|getTotalDiscountFeeAdjustment|chargeOff|writeOff|undoChargeOff|undoWriteOff)$"
)
SQL = re.compile(r"^\s*INSERT INTO (m_wc_loan_transaction|acc_gl_journal_entry)\b", re.I)


def pick(appmap_dir, loan, handler):
    for f in sorted(glob.glob(f"{appmap_dir}/request_recording/*_working-capital-loans_{loan}_transactions.appmap.json")):
        j = json.load(open(f))
        if any(e["event"] == "call" and (e.get("defined_class", "").endswith(f"WorkingCapitalLoan{handler}WriteServiceImpl")
                                          or e.get("method_id") == f"make{handler}") for e in j["events"]):
            return f, j
    sys.exit(f"no POST transactions recording for loan {loan} handled by {handler}")


def show(path, j):
    ev = j["events"]
    print("##", path.split("/")[-1], "|", j["metadata"].get("name"))
    returns = {e["parent_id"]: e for e in ev if e["event"] == "return"}
    depth, shown, sqln = 0, 0, 0
    for e in ev:
        if e["event"] == "call":
            depth += 1
            if "http_server_request" in e:
                r = e["http_server_request"]
                print(f"{r['request_method']} {r['path_info']}")
            elif "sql_query" in e:
                sql = re.sub(r"\s+", " ", e["sql_query"]["sql"])
                if SQL.match(sql):
                    sqln += 1
                    print("  " * min(depth, 12) + "SQL " + sql[:110])
            elif "fineract" in e.get("defined_class", "") and KEEP.search(e["method_id"]):
                shown += 1
                params = ", ".join(
                    f"{p['name']}={str(p.get('value'))[:40]}" for p in e.get("parameters", [])
                    if p["name"] not in ("loan", "txn", "relatedTransaction", "balance")
                )
                rv = returns.get(e["id"], {}).get("return_value", {}).get("value")
                rv = "" if rv is None else " -> " + str(rv)[:90]
                print(f"{'  ' * min(depth, 12)}{e['defined_class'].split('.')[-1]}#{e['method_id']}({params}){rv}")
        else:
            depth -= 1
    status = [x["http_server_response"].get("status") for x in ev if "http_server_response" in x]
    print(f"events {len(ev)}, correction-path calls {shown}, inserts {sqln}, status {status}")


if __name__ == "__main__":
    show(*pick(sys.argv[1], sys.argv[2], sys.argv[3]))
