"""Loopback-only test harness. No connection to a serial port or production broker."""
import argparse, datetime as dt, json, os, re, secrets, subprocess, threading, time
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
import pathlib
parser=argparse.ArgumentParser()
parser.add_argument('--exe',default=str(pathlib.Path(__file__).with_name('nova-simulator.exe' if os.name=='nt' else 'nova-simulator')))
parser.add_argument('--port',type=int,default=8790)
parser.add_argument('--mqtt',action='store_true')
args=parser.parse_args()
token=os.getenv('NOVA_SIM_TOKEN') or secrets.token_hex(16)
lock=threading.Lock()
proc=subprocess.Popen([args.exe],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,encoding='utf-8')
def ask(line):
    with lock:
        proc.stdin.write(line+'\n')
        proc.stdin.flush()
        return json.loads(proc.stdout.readline())
def command(j):
    def epoch(k):
        return int(dt.datetime.strptime(j[k],'%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=dt.timezone.utc).timestamp())
    if not (j['schemaVersion']==1 and j['deviceId']=='NOVA-DEMO-001' and re.fullmatch('[a-zA-Z0-9._-]{1,64}',j['requestId']) and
            re.fullmatch('[a-z]{1,16}',j['operation']) and j.get('authorization')=='sim-owner' and isinstance(j['params'],dict)):
        raise ValueError()
    return ask('command {} {} {} {} {} {}'.format(j['requestId'],j['deviceId'],j['operation'],epoch('createdAt'),epoch('expiresAt'),int(j['params'].get('minutes',15))))
class Handler(BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def reply(self,code,body):
        b=json.dumps(body,allow_nan=False).encode()
        self.send_response(code)
        self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(b)))
        self.send_header('Cache-Control','no-store')
        self.end_headers()
        self.wfile.write(b)
    def do_GET(self):
        if self.path=='/':
            page=pathlib.Path(__file__).with_name('index.html').read_bytes()
            self.send_response(200)
            self.send_header('Content-Type','text/html; charset=utf-8')
            self.send_header('Content-Length',str(len(page)))
            self.send_header('X-Frame-Options','DENY')
            self.end_headers()
            self.wfile.write(page)
            return
        if self.path not in ('/state','/telemetry','/details','/ble','/event'):return self.reply(404,{})
        self.reply(200,ask(self.path[1:]))
    def do_POST(self):
        if not secrets.compare_digest(self.headers.get('Authorization',''),'Bearer '+token):return self.reply(403,{})
        try:
            n=int(self.headers.get('Content-Length','0'))
            if not 0<n<=2048:raise ValueError()
            j=json.loads(self.rfile.read(n))
            if self.path=='/scenario' and 1<=int(j['id'])<=20:return self.reply(200,ask('scenario '+str(int(j['id']))))
            if self.path=='/commands':return self.reply(200,command(j))
        except (ValueError,TypeError,KeyError,OverflowError):pass
        self.reply(400,{'error':'invalid request'})
def bridge():
    import paho.mqtt.client as mqtt
    base='nova/v1/devices/NOVA-DEMO-001/'
    cl=mqtt.Client(mqtt.CallbackAPIVersion.VERSION2,client_id='nova-host-demo')
    cl.will_set(base+'state','{"online":false}',1,True)
    def connected(c,*_):
        c.subscribe(base+'commands',1)
        c.publish(base+'state','{"online":true}',1,True)
    def received(c,_,msg):
        if msg.retain or len(msg.payload)>2048:return
        try:
            j=json.loads(msg.payload)
            if not secrets.compare_digest(j.pop('simToken',''),token):return
            reply=command(j)
            c.publish(base+'responses',json.dumps(reply),1)
        except (ValueError,TypeError,KeyError):pass
    cl.on_connect=connected;cl.on_message=received
    cl.connect_async('127.0.0.1',18884,30)
    cl.loop_start()
    while proc.poll() is None:
        state=ask('telemetry')
        if state['isOnline']:cl.publish(base+'telemetry',json.dumps(state),1)
        time.sleep(2)
if __name__=='__main__':
    http=ThreadingHTTPServer(('127.0.0.1',args.port),Handler)
    print(f'Nova Auto SIMULATION  http://127.0.0.1:{args.port}/',flush=True)
    print('Local simulation token',token,flush=True)
    if args.mqtt:threading.Thread(target=bridge,daemon=True).start()
    try: http.serve_forever()
    except KeyboardInterrupt:pass
    finally:
        http.server_close()
        proc.terminate()
        proc.wait(timeout=3)
