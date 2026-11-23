#!/usr/bin/env python3
# usage: tree.py <recording.appmap.json> [<appmap dir> <loan id> <businessDate>]
# Prints, for one GET /loans/<id> recording, the request line and the summary-calculation calls under
# ProgressiveLoanSummaryDataProvider#computeTotalUnpaidPayableNotDueInterestAmountOnActualPeriod
# with their parameters and return values. With three extra arguments, finds the recording of
# that loan whose summary was computed on that business date and prints it.
import glob
import json
import re
import sys

ANCHOR = "computeTotalUnpaidPayableNotDueInterestAmountOnActualPeriod"
KEEP = re.compile(
    r"^(computeTotalUnpaidPayableNotDueInterestAmountOnActualPeriod|getSavedModel|recalculateInterestForDate"
    r"|getOutstandingAmountsTillDate|calculateRateFactorForScheduleTillDateInclusive|calculateOutstandingBalance"
    r"|calculateLastUnpaidRepaymentPeriodEMI|scaleFixedInterestTillDate|calculateFixedInterestTillDate|prorateFixedInterest)$"
)


def summary_date(events):
    for e in events:
        if e["event"] == "call" and e.get("method_id") == ANCHOR:
            return next((p["value"] for p in e.get("parameters", []) if p["name"] == "businessDate"), None)
    return None


def pick(appmap_dir, loan, date):
    for f in sorted(glob.glob(f"{appmap_dir}/request_recording/*_loans_{loan}.appmap.json")):
        if summary_date(json.load(open(f))["events"]) == date:
            return f
    sys.exit(f"no GET /loans/{loan} recording with a summary on {date}")


def show(path):
    j = json.load(open(path))
    ev = j["events"]
    print("##", path.split("/")[-1], "|", j["metadata"].get("name"))
    returns = {e["parent_id"]: e for e in ev if e["event"] == "return"}
    stack, depth_at_anchor, sqln = [], None, 0
    for e in ev:
        if e["event"] == "call":
            stack.append(e["id"])
            if "http_server_request" in e:
                r = e["http_server_request"]
                print(f"{r['request_method']} {r['path_info']}")
            if e.get("method_id") == ANCHOR:
                depth_at_anchor = len(stack)
            if depth_at_anchor is not None:
                ind = "  " * (len(stack) - depth_at_anchor + 1)
                if "sql_query" in e:
                    sqln += 1
                    print(ind + "SQL " + re.sub(r"\s+", " ", e["sql_query"]["sql"])[:90])
                elif "fineract" in e.get("defined_class", "") and KEEP.search(e["method_id"]):
                    params = ", ".join(
                        f"{p['name']}={str(p.get('value'))[:36]}" for p in e.get("parameters", [])
                        if p["name"] in ("targetDate", "businessDate", "fixedInterestTillDate", "elapsedDays")
                    )
                    rv = returns.get(e["id"], {}).get("return_value", {}).get("value")
                    rv = "" if rv is None else " -> " + str(rv)[:80]
                    print(f"{ind}{e['defined_class'].split('.')[-1]}#{e['method_id']}({params}){rv}")
        elif stack:
            stack.pop()
            if depth_at_anchor is not None and len(stack) < depth_at_anchor:
                depth_at_anchor = None
    status = [x["http_server_response"].get("status") for x in ev if "http_server_response" in x]
    print(f"events {len(ev)}, sql under the summary {sqln}, status {status}")


if __name__ == "__main__":
    if len(sys.argv) == 2:
        show(sys.argv[1])
    else:
        show(pick(sys.argv[2], sys.argv[3], sys.argv[4]))
