#!/bin/bash
set -u
OUT=/tmp/out; rm -rf "$OUT"; mkdir -p "$OUT"
python3 -m pip install --quiet pycryptodome 2>/dev/null || true
python3 - <<'PY'
import json, urllib.request, time
from Crypto.Hash import keccak
def k256(b):
    k=keccak.new(digest_bits=256); k.update(b.encode() if isinstance(b,str) else b); return k.hexdigest()
def topic(sig): return '0x'+k256(sig)
def sel(sig): return k256(sig)[:8]
def enc_addr(a): return a.lower().replace('0x','').rjust(64,'0')
EPS=['https://eth.llamarpc.com','https://eth.drpc.org','https://ethereum.blockpi.network/v1/rpc/public','https://eth-mainnet.public.blastapi.io','https://eth.merkle.io','https://rpc.mevblocker.io','https://cloudflare-eth.com','https://rpc.ankr.com/eth','https://ethereum-rpc.publicnode.com']
seq=[0]
def rpc(ep, method, params, timeout=30):
    seq[0]+=1
    req=urllib.request.Request(ep, data=json.dumps({'jsonrpc':'2.0','id':seq[0],'method':method,'params':params}).encode(), headers={'Content-Type':'application/json','User-Agent':'probe/3.0'})
    return json.loads(urllib.request.urlopen(req, timeout=timeout).read())
out={}
# test endpoints
eps_ok=[]
for ep in EPS:
    try:
        r=rpc(ep,'eth_chainId',[])
        if r.get('result')!='0x1': continue
        lr=rpc(ep,'eth_getLogs',[{'address':'0x0000000000000000000000000000000000000000','fromBlock':hex(26600000),'toBlock':hex(26600010)}],timeout=20)
        ok_logs='result' in lr
        rc=rpc(ep,'eth_getTransactionReceipt',['0x89ded8a7efaec848cc4230e160dbfdb262008d43276b75d0647d2f96938aefb1'],timeout=20)
        ok_rc=bool(rc.get('result'))
        eps_ok.append({'ep':ep,'getLogs':ok_logs,'receipt':ok_rc})
    except Exception as e:
        eps_ok.append({'ep':ep,'err':str(e)[:80]})
out['eps_ok']=eps_ok
LOG=[x['ep'] for x in eps_ok if x.get('getLogs')]
RCP=[x['ep'] for x in eps_ok if x.get('receipt')]
OUTEP=(RCP or [x['ep'] for x in eps_ok if 'err' not in x])[0]
out['OUTEP']=OUTEP
def call(method, params, ep=None, timeout=30):
    try:
        r=rpc(ep or OUTEP,method,params,timeout); return r.get('result', r.get('error'))
    except Exception as e: return 'ERR:'+str(e)[:120]
def getlogs(addr_, frm, to, topics=None, cap=4000):
    er=[]
    for ep in LOG:
        res=[]; a=frm; cur=260000  # 260k ~ 30 days
        bad=False
        while a<=to and len(res)<cap:
            b=min(a+cur-1,to)
            try:
                flt={'address':addr_,'fromBlock':hex(a),'toBlock':hex(b)}
                if topics: flt['topics']=topics
                r=rpc(ep,'eth_getLogs',[flt],timeout=60)
                if 'error' in r: raise Exception(str(r['error'])[:100])
                res.extend(r['result']); a=b+1
                if cur<260000: cur=min(260000,cur*2)
            except Exception as e:
                if cur<=4000:
                    er.append(f'{ep} {a}-{b}: {e}'); bad=True; break
                cur=max(4000,cur//3)
        if not bad: return res[:cap], er
        er.append(f'{ep} failed')
    return [], er
latest=int(call('eth_blockNumber',[]),16); out['latest']=latest
addr={'factory':'0xdE828fdc3F497F16416D1bB645261C7C6a62DAb5','pool':'0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1','router':'0x55084eE0fEf03f14a305cd24286359A35D735151','messenger':'0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F'}
# find deployment block by binary search eth_getCode
def code_at(a,b):
    c=call('eth_getCode',[a,hex(b)])
    return isinstance(c,str) and c.startswith('0x') and len(c)>3
def find_deploy(a):
    lo,hi=15000000,latest
    if not code_at(a,hi): return None
    while lo<hi:
        mid=(lo+hi)//2
        if code_at(a,mid): hi=mid
        else: lo=mid+1
    return lo
dblocks={}
for n,a in addr.items():
    dblocks[n]=find_deploy(a)
out['dblocks']=dblocks
T={
 'UpdatePoolAuthorizaton':topic('UpdatePoolAuthorizaton(address,bool)'),
 'UpdateXChainPoolAuthorization':topic('UpdateXChainPoolAuthorization(address,uint16,bytes32,bool)'),
 'UpdateXChainCallerAuthorization':topic('UpdateXChainCallerAuthorization(address,uint16,bytes32,bool)'),
 'UpdateXChainMessengerAuthorization':topic('UpdateXChainMessengerAuthorization(address,address,bool)'),
 'UpdateXChainMessengerCallerAuthorization':topic('UpdateXChainMessengerCallerAuthorization(address,address,bool)'),
 'UpdateLimitOrderGuardian':topic('UpdateLimitOrderGuardian(address)'),
 'CreatePool':topic('CreatePool(address,address)'),
 'UpdatePoolCreatorAuthorization':topic('UpdatePoolCreatorAuthorization(address,bool)'),
 'UpdatePoolImplementation':topic('UpdatePoolImplementation(address,address)'),
 'UpdateWithdrawalAccount':topic('UpdateWithdrawalAccount(address,bool)'),
 'UpdateSigner':topic('UpdateSigner(address,address)'),
 'RemoveLiquidity':topic('RemoveLiquidity(address,address,uint256)'),
 'UpdateXChainRemoteAddress':topic('UpdateXChainRemoteAddress(uint16,bytes)'),
 'UpdateWormholeEndpoint':topic('UpdateWormholeEndpoint(address,address)'),
 'UpdateWormholeConsistencyLevel':topic('UpdateWormholeConsistencyLevel(uint256)'),
 'UpdateWormholeConsistencyLevelFast':topic('UpdateWormholeConsistencyLevelFast(uint256)'),
 'UpdateWormholeChainId':topic('UpdateWormholeChainId(uint256,256)'),
 'UpdatePermissionedRelayer':topic('UpdatePermissionedRelayer(uint16,bytes32)'),
}
T['UpdateWormholeChainId']=topic('UpdateWormholeChainId(uint256,uint256)')
out['topics']=T
logs={}
logs['router'],e1=getlogs(addr['router'],dblocks['router'] or latest-1000000,latest,topics=[[T[k] for k in ['UpdatePoolAuthorizaton','UpdateXChainPoolAuthorization','UpdateXChainCallerAuthorization','UpdateXChainMessengerAuthorization','UpdateXChainMessengerCallerAuthorization','UpdateLimitOrderGuardian']]])
logs['factory'],e2=getlogs(addr['factory'],dblocks['factory'] or latest-1000000,latest,topics=[[T['CreatePool'],T['UpdatePoolCreatorAuthorization'],T['UpdatePoolImplementation']]])
logs['pool'],e3=getlogs(addr['pool'],dblocks['pool'] or latest-1000000,latest,topics=[[T['UpdateWithdrawalAccount'],T['UpdateSigner'],T['RemoveLiquidity']]])
logs['messenger'],e4=getlogs(addr['messenger'],dblocks['messenger'] or latest-1000000,latest,topics=[[T[k] for k in ['UpdateXChainRemoteAddress','UpdateWormholeEndpoint','UpdateWormholeConsistencyLevel','UpdateWormholeConsistencyLevelFast','UpdateWormholeChainId','UpdatePermissionedRelayer']]])
out['logcounts']={k:len(v) for k,v in logs.items()}
out['logerr']={'router':e1,'factory':e2,'pool':e3,'messenger':e4}
json.dump(logs,open('/tmp/out/logs.json','w'))
# decode CreatePool
pools=[]
for l in logs['factory']:
    if l['topics'][0].lower()==T['CreatePool'].lower() and len(l['topics'])>=3:
        pools.append({'pool':'0x'+l['topics'][1][-40:],'ops':'0x'+l['topics'][2][-40:],'block':int(l['blockNumber'],16),'tx':l['transactionHash']})
out['pools_created']=pools
# all pool addresses mentioned in Router UpdatePoolAuthorizaton
authpools={}
for l in logs['router']:
    if l['topics'][0].lower()==T['UpdatePoolAuthorizaton'].lower():
        data=l['data'][2:]
        p='0x'+data[24:64]; val=int(data[64:128],16)!=0
        authpools[p]={'authorized':val,'block':int(l['blockNumber'],16),'tx':l['transactionHash']}
out['router_pool_auth_history']=authpools
# pool states for created pools
def ec(to,data):
    r=call('eth_call',[{'to':to,'data':data},'latest'])
    return r if isinstance(r,str) else ('ERR:'+str(r))
tokens={'WETH':'0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2','USDC':'0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48','USDT':'0xdAC17F958D2ee523a2206206994597C13D831ec7','DAI':'0x6B175474E89094C44Da98b954EedeAC495271d0F'}
pin=[]
for p in pools[:150]:
    a=p['pool']; st={'pool':a}
    c=call('eth_getCode',[a,'latest']); st['code_len']=(len(c)-2)//2 if isinstance(c,str) and c.startswith('0x') else c
    st['authorized']=ec(addr['router'],'0x'+sel('authorizedPools(address)')+enc_addr(a))
    st['router']=ec(a,'0x'+sel('router()'))
    st['operations']=ec(a,'0x'+sel('operations()'))
    st['signerConfiguration']=ec(a,'0x'+sel('signerConfiguration()'))
    st['eth']=call('eth_getBalance',[a,'latest'])
    bal={}
    for tn,ta in tokens.items(): bal[tn]=ec(ta,'0x'+sel('balanceOf(address)')+enc_addr(a))
    st['balances']=bal
    pin.append(st)
out['pool_states']=pin
# probe authorizedPools for the impl and any known old addresses for messenger/callee auth later
out['impl_authorized']=ec(addr['router'],'0x'+sel('authorizedPools(address)')+enc_addr(addr['pool']))
json.dump(out,open('/tmp/out/rpc3.json','w'),indent=1)
print('DONE',OUTEP,'dblocks',dblocks,'logs',out['logcounts'],'pools',len(pools),'errs',out['logerr'])
PY
