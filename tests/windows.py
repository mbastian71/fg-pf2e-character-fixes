"""Turns the extension's window XML into a Lua table for fg_sim.lua. Usage: windows.py OUT.lua FILE.xml..."""
import sys
import xml.etree.ElementTree as ET


def q(s): return '"'+''.join(c if ' '<=c<='~' and c not in '"\\' else ''.join('\\%03d'%b for b in c.encode()) for c in s)+'"'


def win(out,*src):
    S={};W=[]
    for p in src:
        for e in ET.parse(p).getroot():
            if e.tag=='string': S[e.get('name')]=e.text or ''
            if e.tag=='windowclass':
                c=[]
                for x in e.find('sheetdata'):
                    if x.get('name') is None: c.append('{tag=%s,name=%s,script="",res=""}'%(q(x.tag),q('list_scroll' if x.tag=='scrollbar_list' else x.tag))); continue
                    res=[y.get('textres') for y in x.iter() if y.get('textres')]
                    c.append('{tag=%s,name=%s,script=%s,class=%s,res={%s}}'%(q(x.tag),q(x.get('name')),q(x.findtext('script') or ''),q(x.findtext('class') or ''),','.join(map(q,res))))
                W.append('[%s]={script=%s,controls={%s}}'%(q(e.get('name')),q(e.findtext('script') or ''),','.join(c)))
    open(out,'w').write('return {'+','.join(W)+'},{'+','.join(f'[{q(k)}]={q(v)}' for k,v in S.items())+'}\n')


win(*sys.argv[1:])
