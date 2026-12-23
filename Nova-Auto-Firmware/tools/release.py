"""Local release signing. Only the public verification key is packaged."""
from pathlib import Path
import base64, json, os, sys, hashlib, re
from cryptography.hazmat.primitives import serialization as ser, hashes
from cryptography.hazmat.primitives.asymmetric import padding, rsa
import win32crypt
home=Path(os.environ["LOCALAPPDATA"])/'NovaAutoFirmware'
home.mkdir(exist_ok=True)
sealed=home/'ota-v2.dpapi'
pub=Path(__file__).resolve().parents[1]/'main'/'update-public.pem'
if sys.argv[1]=='init' and not sealed.exists() and not pub.exists():
    key=rsa.generate_private_key(public_exponent=65537,key_size=3072)
    raw=key.private_bytes(ser.Encoding.DER,ser.PrivateFormat.PKCS8,ser.NoEncryption())
    with sealed.open('xb') as f:f.write(win32crypt.CryptProtectData(raw,'Nova Auto OTA',None,None,None,1))
    pub.write_bytes(key.public_key().public_bytes(ser.Encoding.PEM,ser.PublicFormat.SubjectPublicKeyInfo))
key=ser.load_der_private_key(win32crypt.CryptUnprotectData(sealed.read_bytes(),None,None,None,1)[1],None)
pk=ser.load_pem_public_key(pub.read_bytes())
assert pk.public_numbers()==key.public_key().public_numbers()
if sys.argv[1]=='init':
    print('Local OTA signer ready. Public fingerprint:',hashlib.sha256(pub.read_bytes()).hexdigest())
    sys.exit(0)
kit=Path(sys.argv[1])
m=json.loads((kit/'manifest.json').read_bytes())
data=(kit/'nova-auto.bin').read_bytes()
v=m['version']
board=m['controller']
assert re.fullmatch(r'ESP32-S3-DevKitC-1-N16R8|ESP32-WROOM-32E-N(16|8|4)',board)
assert m['profile']=='DEVELOPMENT' and m['physicalCommands'] is False
assert re.fullmatch(r'\d+\.\d+\.\d+',v) and m['commit']==sys.argv[3]
assert data[0]==0xe9 and len(data)==m['size'] and hashlib.sha256(data).hexdigest()==m['sha256']
assert pub.read_bytes().replace(b'\r\n',b'\n') in data
payload=f"{board}\n{v}\n{len(data)}\n{m['sha256']}\n".encode()
sig=key.sign(payload,padding.PKCS1v15(),hashes.SHA256())
pk.verify(sig,payload,padding.PKCS1v15(),hashes.SHA256())
out=Path(sys.argv[2])/board
out.mkdir(exist_ok=True,parents=True)
(out/(v+'.bin')).write_bytes(data)
(out/'manifest.json').write_text(json.dumps(dict(board=board,version=v,size=len(data),sha256=m['sha256'],signature=base64.b64encode(sig).decode())))
print('Signature verified',board,v,m['sha256'])
