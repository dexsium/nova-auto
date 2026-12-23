import datetime as dt, json, os, pathlib, secrets, subprocess, sys, time, urllib.error, urllib.request as req
from pathlib import Path
try:
    from jsonschema import Draft202012Validator
except ImportError:
    if os.getenv('CI'):raise
    Draft202012Validator=None
root=Path(__file__).resolve().parents[2]
validators={}
for name in ['ble','state','command']:
    schema=json.loads((root/'schema'/(name+'.json')).read_text())
    if Draft202012Validator:
        Draft202012Validator.check_schema(schema)
        validators[name]=Draft202012Validator(schema)
def check(name,data):
    if validators: validators[name].validate(data)
token=secrets.token_hex(16)
port=18890
def http(path,j=None,t=token):
    r=req.Request('http://127.0.0.1:'+str(port)+'/'+path,headers={'Authorization':'Bearer '+t},data=json.dumps(j).encode() if j else None)
    with req.urlopen(r,timeout=4) as res:return json.load(res)
p=subprocess.Popen([sys.executable,str(root/'tools/simulator/server.py'),'--exe',sys.argv[1],'--port',str(port)],env=dict(os.environ,NOVA_SIM_TOKEN=token),stdout=subprocess.DEVNULL)
try:
    for _ in range(50):
        try:
            assert p.poll() is None
            if http('state')['simulation']:break
        except OSError:time.sleep(.1)
    assert p.poll() is None
    with req.urlopen('http://127.0.0.1:'+str(port)+'/',timeout=4) as res:
        assert b'NOVA AUTO' in res.read()
    try: http('scenario',{'id':6},'bad')
    except urllib.error.HTTPError as ex:assert ex.code==403
    else: raise AssertionError('unauthorized')
    seq=0
    for scenario in range(1,21):
        state=http('scenario',{'id':scenario})
        check('state',state)
        wire=http('telemetry')
        check('state',wire)
        assert 'metadata' in wire and len(json.dumps(wire,separators=(',',':')).encode())<=6656
        details=http('details')
        check('state',details)
        assert state['deviceId']=='NOVA-DEMO-001' and state['simulation']
        packet=http('ble')
        check('ble',packet)
        assert len(json.dumps(packet,separators=(',',':')).encode())<=512
        assert packet['seq']>seq and packet['id']==state['deviceId']
        seq=packet['seq']
        if scenario==6:assert packet['driverDoor']
        if scenario==12:
            assert 'lat' not in packet and 'lon' not in packet
            assert 'lastLat' in packet and 'lastLon' in packet and 'gpsAge' in packet
            assert state['lastFixAge']>=0 and state['lastFixLatitude'] is not None
        if scenario==14:assert state['parkingBrake'] is False
        if scenario==18:assert 'inside' not in packet
    http('scenario',{'id':1})
    now=dt.datetime.now(dt.timezone.utc)
    def stamp(t):return t.strftime('%Y-%m-%dT%H:%M:%SZ')
    c=dict(requestId='case-1',deviceId='NOVA-DEMO-001',operation='start',createdAt=stamp(now),expiresAt=stamp(now+dt.timedelta(seconds=15)),params={},authorization='sim-owner',schemaVersion=1)
    check('command',c)
    assert http('commands',c)['status']=='COMPLETED'
    assert http('commands',c)['status']=='REJECTED'
    assert http('ble')['engine']=='running'
    print('20 scenarios, BLE, clock, authorization, replay OK. JSON Schema:',bool(validators))
finally:
    p.terminate()
    p.wait(timeout=5)
