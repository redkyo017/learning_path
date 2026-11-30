import re,os,subprocess,glob
ids=set(re.findall(r'^\| ([A-Z]\d+) \|',open('docs/superpowers/research/FACTS.md').read(),re.M)); bad=0; blocks=0
for f in glob.glob('**/*.md',recursive=True):
    s=open(f).read(); d=os.path.dirname(f)
    for l in re.findall(r'\]\(([^)#]+)\)',s):
        if not l.startswith('http') and not os.path.exists(os.path.join(d,l)): print('LINK',f,l); bad+=1
    if f.startswith(('content','labs')):
        for i in set(re.findall(r'\b([VZMIKOETRWCLN]\d{1,2})\b',s)):
            if i not in ids and not (i.startswith('P')): print('ID',f,i); bad+=1
    if f.startswith('labs') or f.startswith('content'):
        for b in re.findall(r'^```\n(.*?)^```',s,re.M|re.S):
            if not re.search(r'labs/|curl|docker|aws ',b): continue
            blocks+=1
            for sh in('bash','zsh'):
                r=subprocess.run([sh,'-n'],input=b,text=True,capture_output=True)
                if r.returncode: print('SYN',sh,f,r.stderr[:80]); bad+=1
    if re.search(r'AKIA[0-9A-Z]{16}|\b(?!(\d)\1{11}\b)\d{12}\b',s): print('SECRET?',f); bad+=1
print('blocks',blocks,'problems',bad)
