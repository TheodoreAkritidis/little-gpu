import re,sys,collections,pathlib
src=pathlib.Path(sys.argv[1]); out=pathlib.Path(sys.argv[2])
def strip(t): return re.sub(r'//[^\n]*|/\*.*?\*/','',t,flags=re.S)
def ports(mod):
    t=strip((src/f'{mod}.sv').read_text())
    hdr=t[t.index('module'):t.index(');')]
    return {m.group(2):m.group(1) for m in re.finditer(r'^\s*(input|output)\b.*?(\w+)\s*(?:\[[^\]]*\]\s*)*,?\s*$',hdr,re.M)}
core=strip((src/'core.sv').read_text())
coreports={k:v for k,v in ports('core').items() if k not in('clk','reset')}
SKIP={'i','s','m','t'}|set(re.findall(r'parameter\s+(\w+)',core))
W={}
for m in re.finditer(r'^\s*(?:input|output)?\s*(?:wire|reg)\s*(\[[^\]]*\])?\s*(\w+)\s*((?:\[[^\]]*\]\s*)*)[,;]?',core,re.M):
    pk,n,up=m.groups()
    w=pk.strip('[]').replace(' ','') if pk else ''
    w='1 bit' if not w or w=='0:0' else re.sub(r'^(.*)-1:0$',r'\1 bits',w).replace(':0',' bits+1') if not re.fullmatch(r'(\d+):0',w) else f'{int(w.split(":")[0])+1} bits'
    if up.strip(): w+=' × '+re.sub(r'^\[(.*)-1:0\]$',r'\1',up.strip()).replace('THREADS_PER_BLOCK','threads')
    w={'threads bits':'1 bit × threads'}.get(w.replace('THREADS_PER_BLOCK','threads'),w)
    if '$clog2' in w: w='3 bits'  # $clog2(THREADS_PER_BLOCK)+1 with the default 4 threads
    W[n]=w.replace('THREADS_PER_BLOCK','threads').replace('PROGRAM_MEM_DATA_BITS','16').replace('PROGRAM_MEM_ADDR_BITS','8').replace('DATA_MEM_DATA_BITS','8').replace('DATA_MEM_ADDR_BITS','8')
drv=collections.defaultdict(set); snk=collections.defaultdict(set)
for m in re.finditer(r'\b(\w+)\s*(?:#\s*\((?:[^()]|\([^()]*\))*\))?\s*(\w+)\s*\(((?:\s*\.\w+\s*\((?:[^()]|\([^()]*\))*\)\s*,?)+)\s*\);',core):
    mod,inst,conns=m.groups()
    if not (src/f'{mod}.sv').exists(): continue
    p=ports(mod); name=mod
    for pm in re.finditer(r'\.(\w+)\s*\(((?:[^()]|\([^()]*\))*)\)',conns):
        port,expr=pm.groups()
        if port in('clk','reset'): continue
        expr=re.sub(r'\[[^\]]*\]','',expr)
        for net in set(re.findall(r'[A-Za-z_]\w*',expr))-SKIP:
            (drv if p.get(port)=='output' else snk)[net].add(name)
for n,d in coreports.items():
    (drv if d=='input' else snk)[n].add('core_in' if d=='input' else 'core_out')
edges=collections.defaultdict(list)
for net in set(drv)|set(snk):
    ds=drv.get(net) or {'core_logic'}; ss=snk.get(net) or {'core_logic'}
    for a in ds:
        for b in ss:
            if a!=b: edges[(a,b)].append(net)
lab={'core_in':'core inputs','core_out':'core outputs','core_logic':'core.sv glue logic<br/>(shared mem, stats)'}
L=['flowchart LR']
for n in sorted({x for e in edges for x in e}):
    L.append(f'  {n}{'(["'+lab[n]+'"])' if n in lab else '["'+n+'"]'}')
for (a,b),nets in sorted(edges.items()):
    L.append(f'  {a} -->|"{"<br/>".join(f"{n} ({W[n]})" if n in W else n for n in sorted(nets))}"| {b}')
out.write_text('\n'.join(L)+'\n'); print(len(edges),'edges')
