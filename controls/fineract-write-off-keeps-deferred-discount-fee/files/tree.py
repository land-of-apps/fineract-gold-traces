#!/usr/bin/env python3
# usage: tree.py <appmap dir with request_recording/> <loan id> <service method>
# Prints the application calls and the writing SQL of every POST .../working-capital-loans/<id>/transactions
# recording that reaches <service method> (writeoff, undoWriteOff, chargeOff, undoChargeOff).
import json,glob,sys,re
d=sys.argv[1]; loan=sys.argv[2]; needle=sys.argv[3]
for f in sorted(glob.glob(d+'/request_recording/*.appmap.json')):
    j=json.load(open(f)); ev=j['events']
    hr=[e for e in ev if 'http_server_request' in e]
    if not hr: continue
    r=hr[0]['http_server_request']
    if r['request_method']!='POST' or not r['path_info'].endswith('/working-capital-loans/%s/transactions'%loan): continue
    if not any(needle.lower() in (e.get('method_id') or '').lower() for e in ev): continue
    print('##',f.split('/')[-1])
    stack=[];sqln=0;fn=set()
    for e in ev:
        if e['event']=='call':
            stack.append(e['id']); ind='  '*len(stack)
            if 'sql_query' in e:
                s=re.sub(r'\s+',' ',e['sql_query']['sql'])[:120]; sqln+=1
                if re.match(r'(?i)\s*(insert|update|delete)',s): print(ind+'SQL '+s)
            elif 'fineract' in e.get('defined_class',''):
                print(ind+e['defined_class'].split('.')[-1]+'#'+e['method_id']); fn.add(e['method_id'])
        elif stack: stack.pop()
    print('sql calls',sqln,'status',[x['http_server_response'].get('status') for x in ev if 'http_server_response' in x])
