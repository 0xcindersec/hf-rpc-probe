#!/bin/bash
set -u
OUT=/tmp/out; rm -rf "$OUT"; mkdir -p "$OUT"
python3 -m pip install --quiet pycryptodome 2>/dev/null || pip install --quiet pycryptodome 2>/dev/null || true
python3 - <<'PY'
import json, urllib.request, time, os
from Crypto.Hash import keccak
def sel(sig):
    k=keccak.new(digest_bits=256); k.update(sig.encode()); return k.hexdigest()[:8]
def enc_addr(a): return a.lower().replace('0x','').rjust(64,'0')
def enc_u16(x): return hex(x)[2:].rjust(64,'0')
def enc_u256(x): return hex(x)[2:].rjust(64,'0')
EPS=['https://ethereum-rpc.publicnode.com','https://eth.llamarpc.com','https://cloudflare-eth.com','https://eth.drpc.org','https://1rpc.io/eth','https://rpc.ankr.com/eth','https://ethereum.blockpi.network/v1/rpc/public']
def rpc(ep, method, params, _id=[0]):
    _id[0]+=1
    req=urllib.request.Request(ep, data=json.dumps({'jsonrpc':'2.0','id':_id[0],'method':method,'params':params}).encode(), headers={'Content-Type':'application/json','User-Agent':'probe/1.0'})
    return json.loads(urllib.request.urlopen(req, timeout=25).read())
# pick endpoint
EP=None
for ep in EPS:
    try:
        r=rpc(ep,'eth_chainId',[])
        if r.get('result')=='0x1':
            EP=ep; break
    except Exception as e:
        pass
out={'endpoint':EP,'ts':time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())}
if EP is None:
    out['error']='no rpc endpoint'
    json.dump(out, open('/tmp/out/rpc.json','w'), indent=1); raise SystemExit
def call(method, params):
    try:
        r=rpc(EP, method, params)
        return r.get('result', r.get('error'))
    except Exception as e:
        return 'ERR:'+str(e)
out['block']=call('eth_blockNumber',[])
addr={
 'factory':'0xdE828fdc3F497F16416D1bB645261C7C6a62DAb5',
 'pool':'0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1',
 'router':'0x55084eE0fEf03f14a305cd24286359A35D735151',
 'messenger':'0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F',
}
out['code']={}; out['balance']={}; out['calls']={}
for n,a in addr.items():
    code=call('eth_getCode',[a,'latest'])
    out['code'][n]={'addr':a,'len':(len(code)-2)//2 if isinstance(code,str) and code.startswith('0x') else code,'prefix':code[:60] if isinstance(code,str) else code}
    out['balance'][n]=call('eth_getBalance',[a,'latest'])
def ec(key, to, data):
    out['calls'][key]=call('eth_call',[{'to':to,'data':data},'latest'])
ec('pool.name','0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1','0x'+sel('name()'))
ec('pool.operations','0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1','0x'+sel('operations()'))
ec('pool.router','0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1','0x'+sel('router()'))
ec('pool.signerConfiguration','0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1','0x'+sel('signerConfiguration()'))
out['calls']['pool.nonce_slot0']=call('eth_getStorageAt',['0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1','0x0','latest'])
tokens={'WETH':'0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2','USDC':'0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48','USDT':'0xdAC17F958D2ee523a2206206994597C13D831ec7','DAI':'0x6B175474E89094C44Da98b954EedeAC495271d0F','WBTC':'0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599'}
for tn,ta in tokens.items():
    ec('pool.reserve_'+tn,'0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1','0x'+sel('getReserves(address)')+enc_addr(ta))
    ec('pool.balanceOf_'+tn,ta,'0x'+sel('balanceOf(address)')+enc_addr('0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1'))
    # balances of router/messenger/factory too
    ec('router.balanceOf_'+tn,ta,'0x'+sel('balanceOf(address)')+enc_addr('0x55084eE0fEf03f14a305cd24286359A35D735151'))
ec('factory.owner','0xdE828fdc3F497F16416D1bB645261C7C6a62DAb5','0x'+sel('owner()'))
ec('factory.router','0xdE828fdc3F497F16416D1bB645261C7C6a62DAb5','0x'+sel('router()'))
ec('factory._poolImpl','0xdE828fdc3F497F16416D1bB645261C7C6a62DAb5','0x'+sel('_poolImpl()'))
ec('router.owner','0x55084eE0fEf03f14a305cd24286359A35D735151','0x'+sel('owner()'))
ec('router.factory','0x55084eE0fEf03f14a305cd24286359A35D735151','0x'+sel('factory()'))
ec('router.limitOrderGuardian','0x55084eE0fEf03f14a305cd24286359A35D735151','0x'+sel('limitOrderGuardian()'))
ec('router.authorizedPools(impl)','0x55084eE0fEf03f14a305cd24286359A35D735151','0x'+sel('authorizedPools(address)')+enc_addr('0xCa310B1B942A30Ff4b40a5E1b69AB4607eC79Bc1'))
ec('messenger.owner','0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F','0x'+sel('owner()'))
ec('messenger.hChainId','0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F','0x'+sel('hChainId()'))
ec('messenger.router','0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F','0x'+sel('router()'))
ec('messenger.wormholeEndpoint','0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F','0x'+sel('wormholeEndpoint()'))
ec('messenger.consistency','0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F','0x'+sel('wormholeConsistencyLevel()'))
ec('messenger.consistencyFast','0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F','0x'+sel('wormholeConsistencyLevelFast()'))
for cid in [1,2,3,4,5,6,30]:
    ec(f'messenger.xChainRemotes({cid})','0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F','0x'+sel('xChainRemotes(uint16)')+enc_u16(cid))
    ec(f'messenger.permissionedRelayers({cid})','0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F','0x'+sel('permissionedRelayers(uint16)')+enc_u16(cid))
    ec(f'messenger.hChainToWormhole({cid})','0x0a09B370950f69ADC4c2FbF8677C7b0047599c9F','0x'+sel('hChainIdToWormholeChainId(uint16)')+enc_u16(cid))
json.dump(out, open('/tmp/out/rpc.json','w'), indent=1)
print('DONE', EP)
PY
