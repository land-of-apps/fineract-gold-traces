import json,sys,re,collections
def load(p):
    d=json.load(open(p)); ev=d['events']; byid={e['id']:e for e in ev}; return ev,byid
def summarize(p):
    ev,byid=load(p)
    calls=collections.Counter(); sql=collections.Counter(); rets={}
    for e in ev:
        if e['event']=='call' and 'defined_class' in e:
            calls[f"{e['defined_class'].split('.')[-1]}#{e['method_id']}"]+=1
        if e['event']=='call' and 'sql_query' in e:
            q=e['sql_query']['sql']; m=re.match(r'\s*(\w+)\s+(?:into\s+|from\s+)?(?:\w+\s+)*?(m_loan\w*|acc_gl_\w+)',q,re.I)
            if m: sql[(m.group(1).lower(),m.group(2))]+=1
        if e['event']=='return' and 'return_value' in e:
            c=byid.get(e['parent_id'])
            if c and 'method_id' in c and c['method_id'] in ('getInstallmentsUpToTransactionDate','calculateTotalOverpayment','keepInstallmentsStartingOnTransactionDate','isPrincipalExceedingRunningBalance','updateLoanSchedule','getTotalOutstanding','fetchLoanPeriodsToTransactionDate'):
                rets.setdefault(c['method_id'],[]).append(e['return_value'].get('value','')[:160])
    return calls,sql,rets,len(ev)
for side in ('base','head'):
    c,s,r,n=summarize(f'traces/{side}/{sys.argv[1]}.appmap.json')
    print(f'== {side}: {n} events')
    for k in ['AdvancedPaymentScheduleTransactionProcessor#keepInstallmentsStartingOnTransactionDate','LoanRepaymentScheduleService#isPrincipalExceedingRunningBalance','Loan#getInstallmentsUpToTransactionDate','LoanScheduleComponent#updateLoanSchedule','LoanBalanceService#calculateTotalOverpayment']:
        print(f'  {k}: {c.get(k,0)}')
    for k,v in r.items(): print(f'  ret {k}: {v[:4]}')
    for k,v in sorted(s.items()): print(f'  sql {k[0]:6} {k[1]:45} {v}')
