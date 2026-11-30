import re,subprocess,sys,time,os
md,root=sys.argv[1],sys.argv[2]; skip=set(map(int,sys.argv[3].split(','))) if len(sys.argv)>3 and sys.argv[3] else set()
os.chdir(root); t=open(md).read(); i=0; env={}
for m in re.finditer(r'(^## [^\n]*$)|^```[a-z]*\n(.*?)^```$',t,re.M|re.S):
    if m.group(1): print('\n#####',m.group(1),flush=True); continue
    i+=1; b=m.group(2)
    if i in skip: print(f'--- block {i} skipped');continue
    # learner lookups
    if re.search(r'lab\.sh (stop|start) ',b) and 'day01' in md:
        sec=t[:m.start()].rfind('\n## '); h=t[sec:sec+12]
        if 'Step 5' in h and env.get('frag'): b=b.replace('kafka2',env['frag'])if 'lab.sh' in b and 'k.sh' not in b else b
        if 'Step 6' in h and env.get('ctl'): b=b.replace('kafka1',env['ctl'])if 'k.sh' not in b else b
    print(f'--- block {i}\n$ '+b.strip()[:230].replace('kafka1:9092,kafka2:9092,kafka3:9092','$B'),flush=True)
    s=time.time()
    try: p=subprocess.run(['zsh','-fc',b],stdin=subprocess.DEVNULL,capture_output=True,text=True,timeout=200); o=(p.stdout+p.stderr).strip(); rc=p.returncode
    except subprocess.TimeoutExpired as e: o=(e.stdout or b'').decode()[-800:]+'\nHARD TIMEOUT'; rc=-1
    if "/Partition: 0/" in b: env['frag']=o.split()[-1]
    if '/^LeaderId:/' in b: env['ctl']=o.split()[-1]
    L=o.splitlines()
    L=L if len(L)<26 else L[:12]+['...']+L[-12:]
    print('\n'.join(x[:260] for x in L)); print(f'[rc={rc} {time.time()-s:.0f}s]',flush=True)
    if re.search(r'lab\.sh (stop|kill|start|up)',b) and 'for i in' not in b: time.sleep(20)
print(f'\nblocks seen: {i}')
if i == 0: sys.exit('no block found: nothing was run')
