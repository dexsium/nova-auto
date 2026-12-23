import json,sys,subprocess,pathlib,time,threading
import paho.mqtt.client as mqtt
path=pathlib.Path(__file__).resolve().parents[2]/'tools/simulator/server.py'
p=subprocess.Popen([sys.executable,str(path),'--exe',sys.argv[1],'--mqtt'],stdout=subprocess.DEVNULL)
seen=threading.Event()
topic='nova/v1/devices/NOVA-DEMO-001/telemetry'
def data(client,userdata,msg):
    s=json.loads(msg.payload)
    if s['simulation'] and s['deviceId']=='NOVA-DEMO-001':seen.set()
try:
    client=mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    client.on_message=data
    client.on_connect=lambda c,*_: (c.subscribe(topic),None)[1]
    client.connect_async('127.0.0.1',18884,20)
    client.loop_start()
    assert seen.wait(35),'MQTT telemetry timeout'
    client.disconnect()
    client.loop_stop()
    print('Demo telemetry over local MQTT verified')
finally:
    p.terminate()
    p.wait(timeout=5)
