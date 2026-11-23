#!/usr/bin/env python3
"""Print the charge-accrual call path of every recorded request that touched it.

usage: tree.py <appmap_dir>

Request recordings do not keep the ?command= query string, so a request is
identified by the application methods it ran, not by its URL.
"""
import glob
import json
import re
import sys

KEEP = re.compile(
    r"^(addCharge|processOnChargeAdded|processDueDateAccruals|processChargeAccrualsOnCOB|accrueOnClosure"
    r"|processClosureAccruals|createChargeAccrualIfMissing|isAlreadyAccrued|isRealTimeChargeAccrual"
    r"|resolveWCChargeAccrualTimeConfig|retrieveChargeAccrualDateConfig|consumeOverpaymentAgainstCharges"
    r"|applyChargeDrivenLifecycle|postJournalEntries|accrual|execute)$"
)
SQL = re.compile(r"^\s*INSERT INTO (m_wc_loan_transaction|acc_gl_journal_entry)\b", re.I)


def short(v):
    v = str(v)
    return v if len(v) <= 60 else v[:57] + "..."


def main(appmap_dir):
    for f in sorted(glob.glob(f"{appmap_dir}/request_recording/*.appmap.json")):
        j = json.load(open(f))
        ev = j["events"]
        req = next((e for e in ev if "http_server_request" in e), None)
        if not req:
            continue
        calls = [e for e in ev if e["event"] == "call" and KEEP.match(e.get("method_id", ""))
                 and "ChargeAccrual" in e.get("defined_class", "") + e.get("method_id", "")
                 or e["event"] == "call" and e.get("method_id") in ("addCharge", "consumeOverpaymentAgainstCharges", "accrual")]
        if not calls:
            continue
        h = req["http_server_request"]
        status = next((e["http_server_response"]["status"] for e in ev if "http_server_response" in e), None)
        print(f"\n{h['request_method']} {h['path_info']} -> {status}   ({len(ev)} events, {f.split('/')[-1]})")
        depth = {}
        stack = []
        for e in ev:
            if e["event"] == "call":
                stack.append(e["id"])
                depth[e["id"]] = len(stack)
                if KEEP.match(e.get("method_id", "")) and (
                        "ChargeAccrual" in e.get("defined_class", "") or e.get("method_id") in
                        ("addCharge", "consumeOverpaymentAgainstCharges", "accrual", "execute") and "workingcapital" in e.get("defined_class", "").lower()):
                    params = ", ".join(f"{p.get('name','?')}={short(p.get('value'))}" for p in e.get("parameters", [])
                                       if p.get("name") not in ("loan", "input"))
                    print("  " * len(stack) + f"{e['defined_class'].split('.')[-1]}#{e['method_id']}({params})")
                if "sql_query" in e and SQL.match(e["sql_query"]["sql"]):
                    print("  " * len(stack) + "SQL " + SQL.match(e["sql_query"]["sql"]).group(0).strip())
            elif e["event"] == "return" and stack:
                stack.pop()


if __name__ == "__main__":
    main(sys.argv[1])
