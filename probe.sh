#!/bin/bash
set -u
OUT=/tmp/out; rm -rf "$OUT"; mkdir -p "$OUT"
python3 -m pip install --quiet pycryptodome 2>/dev/null || pip install --quiet pycryptodome 2>/dev/null || true
python3 - <<'PY'
import json, urllib.request, time
from Crypto.Hash import keccak
def k256(s):
    k=keccak.new(digest_bits=256); k.update(s.encode() if isinstance(s,str) else s); return k.hexdigest()
def topic(sig): return '0x'+k256(sig)
def sel(sig): return k256(sig)[:8]
def enc_addr(a): return a.lower().replace('0x','').rjust(64,'0')
def enc_u16(x): return hex(x)[2:].rjust(64,'0')
EPS=['https://ethereum-rpc.publicnode.com','https://eth.llamarpc.com','https://cloudflare-eth.com','https://eth.drpc.org','https://1rpc.io/eth','https://ethereum.blockpi.network/v1/rpc/public']
seq=[0]
def rpc(ep, method, params, timeout=30):
    seq[0]+=1
    req=urllib.request.Request(ep, data=json.dumps({'jsonrpc':'2.0','id':seq[0],'method':method,'params':params}).encode(), headers={'Content-Type':'application/json','User-Agent':'probe/2.0'})
    return json.loads(urllib.request.urlopen(req, timeout=timeout).read())
EP=None
for ep in EPS:
    try:
        if rpc(ep,'eth_chainId',[])['result']=='0x1': EP=ep; break
    except Exception: pass
out={'endpoint':EP,'ts':time.strftime('%Y-%m-%dT%H:%M:%SZ',time.gmtime())}
if not EP:
    json.dump(out,open('/tmp/out/rpc2.json','w')); raise SystemExit
def call(method, params, timeout=30):
    try:
        r=rpc(EP,method,params,timeout); return r.get('result', r.get('error'))
    except Exception as e: return 'ERR:'+str(e)
latest=int(call('eth_blockNumber',[]),16)
out['latest']=latest
addr={'factory':'0xdE828fdc3F497F16416D1bB645261C7C6a62DAb5','pool':'0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1','router':'0x55084eE0fEf03f14a305cd24286359A35D735151','messenger':'0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F'}
deploytx={'factory':'0x49bfd670ac08989bf5679bb1c6712d341863112f5c45bb177a44a914e5f7babe','pool':'0xc0b7e3fe79bbbec38a22ad59ef1c4e3b5ac5562452b55879fa1383d399e11349','router':'0x89ded8a7efaec848cc4230e160dbfdb262008d43276b75d0647d2f96938aefb1','messenger':'0xee560fcea50fd6f0fb5a7e8b6fec572164ee8b354d215bcc397702b486b82888'}
out['deploy']={}; dblocks={}
for n,txh in deploytx.items():
    r=call('eth_getTransactionReceipt',[txh])
    if isinstance(r,dict):
        b=int(r['blockNumber'],16); dblocks[n]=b
        out['deploy'][n]={'block':b,'from':'0x'+r['from'][-40:],'status':r.get('status'),'to':r.get('to'),'logs':len(r.get('logs',[]))}
    else: out['deploy'][n]=r
# log fetch with adaptive chunking
def get_logs(addr_, frm, to, topics=None, chunk=200000, cap=4000):
    res=[]
    def q(a,b):
        flt={'address':addr_,'fromBlock':hex(a),'toBlock':hex(b)}
        if topics: flt['topics']=topics
        r=rpc(EP,'eth_getLogs',[flt],timeout=60)
        if isinstance(r,dict) and 'error' in r: raise Exception(str(r['error'])[:150])
        return r['result']
    a=frm
    cur=chunk
    while a<=to and len(res)<cap:
        b=min(a+cur-1,to)
        try:
            res.extend(q(a,b)); a=b+1
        except Exception as e:
            if cur<=5000:
                out.setdefault('logerr',[]).append(f'{addr_} {a}-{b}: {e}')
                a=b+1
            else:
                cur=max(5000,cur//4)
            continue
        if cur<chunk: cur=min(chunk,cur*2)
    return res[:cap]
# admin-only topics for messenger
mess_topics=[[topic('UpdateXChainRemoteAddress(uint16,bytes)'),topic('UpdateWormholeEndpoint(address,address)'),topic('UpdateWormholeConsistencyLevel(uint256)'),topic('UpdateWormholeConsistencyLevelFast(uint256)'),topic('UpdateWormholeChainId(uint256,uint256)'),topic('UpdatePermissionedRelayer(uint16,bytes32)')]]
logs={}
logs['router']=get_logs(addr['router'], dblocks.get('router',latest-100000), latest)
logs['factory']=get_logs(addr['factory'], dblocks.get('factory',latest-100000), latest)
logs['pool']=get_logs(addr['pool'], dblocks.get('pool',latest-100000), latest)
logs['messenger']=get_logs(addr['messenger'], dblocks.get('messenger',latest-100000), latest, topics=mess_topics)
out['logcounts']={k:len(v) for k,v in logs.items()}
json.dump(logs, open('/tmp/out/logs.json','w'))
# decode factory CreatePool
TOP_CREATE=topic('CreatePool(address,address)')
pools=[]
for l in logs['factory']:
    if l.get('topics') and l['topics'][0].lower()==TOP_CREATE:
        try:
            p='0x'+l['data'][26:66] if len(l['topics'])>1 else None
        except Exception: p=None
        # non-indexed params are in data: pool, operations
        d=l['data'][2:]
        p='0x'+d[24:64]; ops='0x'+d[88:128]
        pools.append({'pool':p,'ops':ops,'block':int(l['blockNumber'],16),'tx':l['transactionHash']})
out['pools_created']=pools
# current router authorization + pool state
def ec(to,data):
    r=call('eth_call',[{'to':to,'data':data},'latest'])
    return r if isinstance(r,str) else ('ERR:'+str(r))
tokens={'WETH':'0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2','USDC':'0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48','USDT':'0xdAC17F958D2ee523a2206206994597C13D831ec7','DAI':'0x6B175474E89094C44Da98b954EedeAC495271d0F'}
pin=[]
for p in pools[:120]:
    a=p['pool']
    st={'pool':a}
    st['code_len']=(lambda c: (len(c)-2)//2 if isinstance(c,str) and c.startswith('0x') else c)(call('eth_getCode',[a,'latest']))
    st['authorized']=ec(addr['router'],'0x'+sel('authorizedPools(address)')+enc_addr(a))
    st['router']=ec(a,'0x'+sel('router()'))
    st['operations']=ec(a,'0x'+sel('operations()'))
    st['signerConfiguration']=ec(a,'0x'+sel('signerConfiguration()'))
    st['name']=ec(a,'0x'+sel('name()'))
    st['eth']=call('eth_getBalance',[a,'latest'])
    bal={}
    for tn,ta in tokens.items():
        bal[tn]=ec(ta,'0x'+sel('balanceOf(address)')+enc_addr(a))
    st['balances']=bal
    pin.append(st)
out['pool_states']=pin
json.dump(out, open('/tmp/out/rpc2.json','w'), indent=1)
print('DONE',EP,'logs',out['logcounts'],'pools',len(pools))
PY
