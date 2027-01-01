import re,sys,glob,os
roots=['ForgeSwift','ForgeCore/Sources','ForgeWatch','ForgeWidgetExtension']
skip={'SafeRounding.swift'}
simple=re.compile(r'^\$?[A-Za-z_][A-Za-z0-9_]*(\?)?(\.[A-Za-z_][A-Za-z0-9_]*(\?)?)*$')
def find_close(s,i):
    d=0
    for j in range(i,len(s)):
        if s[j]=='(':d+=1
        elif s[j]==')':
            d-=1
            if d==0:return j
    return -1
def rewrite(s):
    out=[];i=0;n=0
    pat=re.compile(r'(?<![A-Za-z0-9_])Int\(')
    while True:
        m=pat.search(s,i)
        if not m: out.append(s[i:]);break
        start=m.start(); op=m.end()-1
        cl=find_close(s,op)
        if cl<0: out.append(s[i:]);break
        inner=s[op+1:cl]
        if inner.endswith('.rounded()'):
            core=inner[:-len('.rounded()')]
            core,k=rewrite(core); n+=k
            if '\n' in core: out.append(s[i:cl+1]); i=cl+1; continue
            if not simple.match(core):
                # already wrapped in one balanced paren pair?
                if core.startswith('(') and find_close(core,0)==len(core)-1: pass
                else: core='('+core+')'
            out.append(s[i:start]); out.append(core+'.forgeRoundedInt'); n+=1; i=cl+1
        else:
            out.append(s[i:op+1]); i=op+1
    return ''.join(out),n
total=0;changed=[]
for r in roots:
    for f in glob.glob(r+'/**/*.swift',recursive=True):
        if os.path.basename(f) in skip: continue
        t=open(f).read()
        new,n=rewrite(t)
        if n:
            if r!='ForgeCore/Sources' and 'import ForgeCore' not in new:
                print('NO IMPORT (skipped):',f,n); continue
            open(f,'w').write(new); total+=n; changed.append(f)
print('sites',total,'files',len(changed))
