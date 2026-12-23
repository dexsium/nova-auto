"""Build a portable kit from IDF's actual flasher_args. Never opens a device."""
import sys, json, shutil, pathlib, hashlib, subprocess, datetime, struct, os
P=pathlib.Path
mb,profile=sys.argv[1:3]
build=P(sys.argv[3] if len(sys.argv)>3 else 'build')
out=build/'kit' if len(sys.argv)>3 else P('kit')
out.mkdir(exist_ok=True)
args=json.loads((build/'flasher_args.json').read_text())
files=args['flash_files']
entries={int(offset,0):name for offset,name in files.items()}
table=(build/entries[0x8000]).read_bytes()
pos=0x9000
slots={}
for offset in range(0,0xc00,32):
    magic,typ,sub,start,size,name=struct.unpack_from('<HBBII16s',table,offset)
    if magic!=0x50aa: break
    assert start>=pos and start%4096==0 and size%4096==0
    if typ==0: assert start%65536==0
    pos=start+size
    slots[name.rstrip(b'\0').decode()]=[start,size]
assert pos==int(mb)*1048576 and slots['ota_0'][1]==slots['ota_1'][1]
assert {'nvs','history','diag','otadata','ota_0','ota_1'}<=slots.keys()
assert entries[slots['ota_0'][0]]=='nova-auto.bin'
assert entries[slots['history'][0]]=='history.bin'
assert (build/'history.bin').stat().st_size==slots['history'][1]
size=(build/'nova-auto.bin').stat().st_size
assert size<=slots['ota_0'][1]
assert int(args['flash_settings']['flash_size'].replace('MB',''))==int(mb)
cmd=[sys.executable,'-m','esptool','--chip','esp32','merge_bin','-o','merged-firmware.bin']
for opt in ('flash_mode','flash_freq','flash_size'):
    cmd.extend(['--'+opt,args['flash_settings'][opt]])
for offset,file in sorted(entries.items()):
    cmd.extend([hex(offset),file])
    dst=out/file
    dst.parent.mkdir(exist_ok=True,parents=True)
    shutil.copy(build/file,dst)
    if dst.parent!=out:shutil.copy(dst,out/dst.name)
subprocess.run(cmd,cwd=build,check=True)
merged=(build/'merged-firmware.bin').read_bytes()
for offset,file in entries.items():
    part=(build/file).read_bytes()
    if offset==0x1000: continue  # esptool may patch the boot header
    assert merged[offset:offset+len(part)]==part
assert len(merged)<=int(mb)*1048576
shutil.copy(build/'merged-firmware.bin',out)
for f in ('flash_args','flasher_args.json'):shutil.copy(build/f,out)
for f in ('Flash_Firmware.ps1','Flash_Firmware.bat','Monitor_Device.bat','README_RU.md'):shutil.copy(f,out)
if len(sys.argv)==3 and P('size.txt').exists():shutil.copy('size.txt',out)
if P('dependencies.lock').exists():shutil.copy('dependencies.lock',out)
meta={'version':'0.1.0','commit':os.getenv('GITHUB_SHA','local'),'date':datetime.datetime.now(datetime.timezone.utc).isoformat(),'idf':'5.5.6','controller':'ESP32-WROOM-32E-N'+mb,'flashMB':int(mb),'profile':profile,'features':['simulation','ble-read','spiffs'] if profile=='SIMULATION' else ['ble-read','spiffs','nvs','opt-in-i2c','listen-only-twai','opt-in-pppos','mqtts'],'physicalCommands':False,'slots':slots,'size':size,'sha256':hashlib.sha256((out/'nova-auto.bin').read_bytes()).hexdigest()}
(out/'manifest.json').write_text(json.dumps(meta,indent=2))
with (out/'SHA256SUMS.txt').open('w',encoding='ascii') as hashes:
    for f in sorted(out.rglob('*')):
        if f.is_file() and f.name!='SHA256SUMS.txt':
            print(hashlib.sha256(f.read_bytes()).hexdigest(),f.relative_to(out).as_posix(),sep='  ',file=hashes)
print('NOVA_RESULT',mb,size,slots['ota_0'],meta['sha256'])
