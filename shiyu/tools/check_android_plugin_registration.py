"""Execution-free APK DEX class_defs regression for Flutter plugin registration."""
import argparse,hashlib,json,struct,sys,zipfile,zlib
from pathlib import Path
REGISTRANT='Lio/flutter/plugins/GeneratedPluginRegistrant;'
def u32(raw,offset):return struct.unpack_from('<I',raw,offset)[0]
def table(raw,offset,count,width):
    if not 0<=offset<=len(raw) or not 0<=count<=1000000 or offset+count*width>len(raw):raise ValueError('DEX table bounds')
def leb(raw,offset):
    value=0
    for index in range(5):
        if offset>=len(raw):raise ValueError('DEX uleb bounds')
        octet=raw[offset];offset+=1;value|=(octet&127)<<(7*index)
        if octet<128:return value,offset
    raise ValueError('DEX uleb overflow')
def code_refs(raw,offset,types,methods):
    table(raw,offset,1,16);count=u32(raw,offset+12);table(raw,offset+16,count,2)
    units=struct.unpack_from('<'+'H'*count,raw,offset+16);i=0;calls=[];created=[]
    while i<count:
        op=units[i]&255
        if op==0:
            kind=units[i]>>8
            if kind==0:width=1
            elif kind==1:width=4+units[i+1]*2
            elif kind==2:width=2+units[i+1]*4
            elif kind==3:width=4+(units[i+1]*(units[i+2]|units[i+3]<<16)+1)//2
            else:raise ValueError('DEX payload kind')
        elif op in (3,6,9,0x14,0x17,0x1b,0x24,0x25,0x26,0x2a,0x2b,0x2c) or 0x6e<=op<=0x72 or 0x74<=op<=0x78 or op in (0xfc,0xfd):width=3
        elif op in (2,5,8,0x13,0x15,0x16,0x19,0x1a,0x1c,0x1f,0x20,0x22,0x23,0x29,0xfe,0xff) or 0x2d<=op<=0x3d or 0x44<=op<=0x6d or 0x90<=op<=0xaf or 0xd0<=op<=0xe2:width=2
        elif op==0x18:width=5
        elif op in (0xfa,0xfb):width=4
        elif 1<=op<=0x12 or op in (0x1d,0x1e,0x21,0x27,0x28) or 0x7b<=op<=0x8f or 0xb0<=op<=0xcf:width=1
        else:raise ValueError('unsupported standard DEX opcode '+hex(op))
        if i+width>count:raise ValueError('DEX truncated instruction')
        if op==0x22:created.append(types[units[i+1]])
        if 0x6e<=op<=0x72 or 0x74<=op<=0x78:calls.append(methods[units[i+1]])
        i+=width
    return dict(instructionCodeUnits=count,newInstanceTypes=created,invokedMethods=calls)
def dex(raw):
    if not(raw[:4]==b'dex\n' and raw[7]==0 and raw[4:7].isdigit() and u32(raw,32)==len(raw) and u32(raw,36)==112 and u32(raw,40)==0x12345678):raise ValueError('DEX header')
    if hashlib.sha1(raw[32:]).digest()!=raw[12:32] or zlib.adler32(raw[12:])&0xffffffff!=u32(raw,8):raise ValueError('DEX signature/checksum')
    ns,so=u32(raw,56),u32(raw,60);nt,to=u32(raw,64),u32(raw,68);np,po=u32(raw,72),u32(raw,76);nm,mo=u32(raw,88),u32(raw,92);nc,co=u32(raw,96),u32(raw,100)
    for off,count,width in ((so,ns,4),(to,nt,4),(po,np,12),(mo,nm,8),(co,nc,32)):table(raw,off,count,width)
    strings=[]
    for i in range(ns):
        off=u32(raw,so+i*4);start=off
        for _ in range(5):
            if off>=len(raw):raise ValueError('DEX string bounds')
            octet=raw[off];off+=1
            if octet<128:break
        else:raise ValueError('DEX uleb128')
        end=raw.index(b'\0',off);strings.append(raw[off:end].decode('utf-8','replace'))
    types=[]
    for i in range(nt):
        index=u32(raw,to+4*i)
        if index>=ns:raise ValueError('DEX type string index')
        types.append(strings[index])
    protos=[]
    for i in range(np):
        result=u32(raw,po+i*12+4);params=u32(raw,po+i*12+8)
        if result>=nt:raise ValueError('DEX return type index')
        parameters=[]
        if params:
            size=u32(raw,params);table(raw,params+4,size,2)
            for index in struct.unpack_from('<'+'H'*size,raw,params+4):
                if index>=nt:raise ValueError('DEX parameter type index')
                parameters.append(types[index])
        protos.append('('+''.join(parameters)+')'+types[result])
    classes=[];registrant_data=0
    for i in range(nc):
        index=u32(raw,co+32*i)
        if index>=nt:raise ValueError('DEX class type index')
        classes.append(types[index])
        if types[index]==REGISTRANT:registrant_data=u32(raw,co+32*i+24)
    refs=[];methods=[]
    for i in range(nm):
        cls,proto,name=struct.unpack_from('<HHI',raw,mo+8*i)
        if cls>=nt or name>=ns or proto>=np:raise ValueError('DEX method index')
        methods.append(dict(declaringClass=types[cls],name=strings[name],descriptor=protos[proto],methodIdIndex=i))
        if strings[name]=='registerWith':refs.append({'declaringClass':types[cls],'name':'registerWith','descriptor':protos[proto],'methodIdIndex':i})
    body=None;defined=[]
    if registrant_data:
        off=registrant_data;counts=[]
        for _ in range(4):value,off=leb(raw,off);counts.append(value)
        for _ in range(counts[0]+counts[1]):_,off=leb(raw,off);_,off=leb(raw,off)
        for count in counts[2:]:
            index=0
            for _ in range(count):
                delta,off=leb(raw,off);index+=delta;flags,off=leb(raw,off);code,off=leb(raw,off)
                if index>=len(methods):raise ValueError('DEX encoded method index')
                if methods[index]['declaringClass']!=REGISTRANT:raise ValueError('class_data method declaring class mismatch')
                if methods[index]['name']=='registerWith':
                    defined.append({**methods[index],'accessFlags':flags,'codeOffset':code})
                    if methods[index]['descriptor']=='(Lio/flutter/embedding/engine/FlutterEngine;)V' and flags&0x509==9 and code:body=code_refs(raw,code,types,methods)
    return {'registrantBody':body,'registrantClassCount':classes.count(REGISTRANT),'registrantDefinedMethods':defined,'classCount':nc,'classDefs':classes,'registerWithMethodIds':refs,'registrantTypeIdPresent':REGISTRANT in types,'registrantStringPresent':REGISTRANT in strings or 'io.flutter.plugins.GeneratedPluginRegistrant' in strings}
def inspect(path,expected_native=None):
    p=Path(path);members=[];all_classes=set()
    with zipfile.ZipFile(p) as z:
        names=sorted(x for x in z.namelist() if x.startswith('classes') and x.endswith('.dex') and '/' not in x)
        if not names:raise ValueError('No DEX members')
        for name in names:
            raw=z.read(name);facts=dex(raw);all_classes.update(facts['classDefs']);members.append(dict(member=name,sha256=hashlib.sha256(raw).hexdigest(),classCount=facts['classCount'],registrantDefined=REGISTRANT in facts['classDefs'],registrantTypeIdPresent=facts['registrantTypeIdPresent'],registrantStringPresent=facts['registrantStringPresent'],registerWithMethodIds=facts['registerWithMethodIds'],registrantBody=facts['registrantBody'],registrantClassCount=facts['registrantClassCount'],registrantDefinedMethods=facts['registrantDefinedMethods'],pluginClassDefs=sorted(x for x in facts['classDefs'] if x.startswith(('Lio/flutter/plugins/','Lcom/tekartik/sqflite/')))))
    bodies=[m['registrantBody'] for m in members if m['registrantBody'] is not None]
    expected={'L'+x.replace('.','/')+';' for x in expected_native or []}
    constructors={r['declaringClass'] for body in bodies for r in body['invokedMethods'] if r['name']=='<init>'}
    created={t for body in bodies for t in body['newInstanceTypes']}
    calls=[r for body in bodies for r in body['invokedMethods']]
    getters=[r for r in calls if r['declaringClass']=='Lio/flutter/embedding/engine/FlutterEngine;' and r['name']=='getPlugins' and r['descriptor']=='()Lio/flutter/embedding/engine/plugins/PluginRegistry;']
    additions=[r for r in calls if r['declaringClass']=='Lio/flutter/embedding/engine/plugins/PluginRegistry;' and r['name']=='add' and r['descriptor']=='(Lio/flutter/embedding/engine/plugins/FlutterPlugin;)V']
    class_count=sum(m['registrantClassCount'] for m in members)
    exact_defs=[r for m in members for r in m['registrantDefinedMethods'] if r['declaringClass']==REGISTRANT and r['descriptor']=='(Lio/flutter/embedding/engine/FlutterEngine;)V' and r['accessFlags']&0x509==9 and r['codeOffset']]
    native_ok=class_count==1 and len(exact_defs)==1 and len(bodies)==1 and bool(expected) and expected==constructors==created and expected.issubset(all_classes) and len(getters)==len(expected) and len(additions)==len(expected)
    return dict(registrantClassDefCount=class_count,exactPublicStaticRegisterWithDefinitions=exact_defs,flutterGetPluginsCallSites=len(getters),pluginRegistryAddCallSites=len(additions),nativePluginConstructorRefs=sorted(constructors),nativeRegistrationBodyValid=native_ok,expectedNativePluginClasses=sorted(expected),apk=str(p),apkSha256=hashlib.sha256(p.read_bytes()).hexdigest(),dexMembers=members,registrantClassDefined=REGISTRANT in all_classes,registrantRegisterWithMethodId=any(r['declaringClass']==REGISTRANT for m in members for r in m['registerWithMethodIds']),targetExecuted=False)
def main():
    parser=argparse.ArgumentParser();parser.add_argument('apks',nargs='+');parser.add_argument('--output');parser.add_argument('--generator-report',required=True);a=parser.parse_args();expected=json.loads(Path(a.generator_report).read_bytes())['nativePluginClasses'] if a.generator_report else None;results=[inspect(p,expected) for p in a.apks]
    if a.output:Path(a.output).write_text(json.dumps(results,indent=2)+'\n',encoding='utf-8')
    for r in results:print(json.dumps({'apk':r['apk'],'sha256':r['apkSha256'],'registrantClassDefined':r['registrantClassDefined'],'registrantRegisterWithMethodId':r['registrantRegisterWithMethodId'],'nativeRegistrationBodyValid':r['nativeRegistrationBodyValid'],'dexClasses':sum(m['classCount'] for m in r['dexMembers'])}))
    return 0 if all(r['registrantClassDefined'] and r['registrantRegisterWithMethodId'] and r['nativeRegistrationBodyValid'] for r in results) else 1
if __name__=='__main__':raise SystemExit(main())
