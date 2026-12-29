"""Generate test-only default SDK implementations; never used by the plugin."""
import pathlib,re,sys
root=pathlib.Path(__file__).resolve().parent.parent
source=(root/'swaggro/native/sdk/Ashita.h').read_text()
out=['// Generated test-only stubs from the pinned, unmodified SDK.']
for name in ('IEntity','IParty','IPlayer','ITarget','IMemoryManager','IChatManager','IAshitaCore'):
    body=source.split('struct '+name+'\n{',1)[1].split('\n};',1)[0]
    out.append(f'struct {name}Stub: {name} {{')
    for line in body.splitlines():
        if not re.search(r'\bvirtual\b.*= 0;',line): continue
        method=re.sub(r'^\s*virtual\s+','',line).split('= 0;')[0].rstrip()
        result='{}' if method.startswith('void ') else '{ return {}; }'
        out.append('    '+method+' override '+result)
    out.append('};')
gui=(root/'swaggro/native/sdk/imgui.h').read_text().split('interface IGuiManager\n{',1)[1].split('\n};',1)[0]
out.append('struct IGuiManagerStub: IGuiManager {')
for line in gui.splitlines():
    if not re.search(r'\bvirtual\b.*= 0;',line): continue
    method=re.sub(r'^\s*virtual\s+(IMGUI_API\s+)?','',line).split('= 0;')[0].rstrip()
    ret=re.split(r'\s+\w+\s*\(',method,maxsplit=1)[0]
    if '&' in ret:
        result='{ check(false,"Unexpected GUI reference getter"); return *reinterpret_cast<'+ret.replace('&','')+'*>(1); }'
    else: result='{}' if method.startswith('void ') else '{ return {}; }'
    out.append('    '+method+' override '+result)
out.append('};')
pathlib.Path(sys.argv[1]).write_text('\n'.join(out)+'\n')
