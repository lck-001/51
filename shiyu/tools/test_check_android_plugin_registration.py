import hashlib,struct,tempfile,unittest,zipfile,zlib
from pathlib import Path
import check_android_plugin_registration as gate

def fixture(path,stub=False,no_add=False,foreign_owner=False,wrong_proto=False,duplicate=False,missing=False):
    names=[gate.REGISTRANT,'Lio/flutter/embedding/engine/FlutterEngine;','Lio/flutter/embedding/engine/plugins/PluginRegistry;','Lio/flutter/embedding/engine/plugins/FlutterPlugin;','V','Ltest/Plugin;','Ltest/Other;','registerWith','<init>','getPlugins','add']
    n=len(names);so=112;to=so+n*4;po=to+7*4;mo=po+4*12;co=mo+4*8;dataoff=co+(3 if duplicate else 2)*32;raw=bytearray(dataoff)
    def align():
        while len(raw)%4:raw.append(0)
    def put(off,*values):struct.pack_into('<'+'I'*len(values),raw,off,*values)
    def leb(value):
        result=bytearray()
        while value>=128:result.append((value&127)|128);value>>=7
        result.append(value);return bytes(result)
    for i,value in enumerate(names):put(so+i*4,len(raw));raw.extend(leb(len(value))+value.encode()+b'\0')
    for i in range(7):put(to+i*4,i)
    align();engine_params=len(raw);raw.extend(struct.pack('<IH',1,1));align();plugin_params=len(raw);raw.extend(struct.pack('<IH',1,3));align()
    for i,(ret,args) in enumerate(((4,engine_params),(4,0),(2,0),(4,plugin_params))):put(po+i*12,4,ret,args)
    for i,(cls,proto,name) in enumerate(((6 if foreign_owner else 0,1 if wrong_proto else 0,7),(5,1,8),(1,2,9),(2,3,10))):struct.pack_into('<HHI',raw,mo+i*8,cls,proto,name)
    units=[0x000e] if stub else [0x0022,5,0x0070,1,0,0x006e,2,0]+([] if no_add else [0x0072,3,0])+[0x000e]
    code=len(raw);raw.extend(struct.pack('<HHHHII',2,1,2,0,0,len(units))+struct.pack('<'+'H'*len(units),*units));classdata=len(raw);raw.extend(bytes([0,0,1,0])+leb(0)+leb(9)+leb(code))
    put(co,6 if missing else 0,1,0xffffffff,0,0xffffffff,0,0 if missing else classdata,0);put(co+32,5,1,0xffffffff,0,0xffffffff,0,0,0)
    if duplicate:put(co+64,0,1,0xffffffff,0,0xffffffff,0,classdata,0)
    raw[:8]=b'dex\n039\0';put(32,len(raw),112,0x12345678);put(56,n,so,7,to,4,po);put(88,4,mo,3 if duplicate else 2,co,len(raw)-dataoff,dataoff);raw[12:32]=hashlib.sha1(raw[32:]).digest();put(8,zlib.adler32(raw[12:])&0xffffffff)
    with zipfile.ZipFile(path,'w') as z:z.writestr('classes.dex',raw)

class RegistrationGateTests(unittest.TestCase):
    def test_real_code_definition_signature_constructors_and_engine_registry_calls(self):
        with tempfile.TemporaryDirectory() as folder:
            p=Path(folder)/'typed-fixture.apk';fixture(p);r=gate.inspect(p,['test.Plugin'])
            self.assertTrue(r['nativeRegistrationBodyValid']);self.assertEqual(r['registrantClassDefCount'],1);self.assertEqual(r['flutterGetPluginsCallSites'],1);self.assertEqual(r['pluginRegistryAddCallSites'],1)
    def test_stub_missing_add_wrong_proto_duplicate_or_missing_report_never_pass(self):
        for kwargs in ({'missing':True},{'stub':True},{'no_add':True},{'wrong_proto':True},{'duplicate':True},{}):
            with self.subTest(kwargs=kwargs),tempfile.TemporaryDirectory() as folder:
                p=Path(folder)/'negative.apk';fixture(p,**kwargs);r=gate.inspect(p,None if not kwargs else ['test.Plugin']);self.assertFalse(r['nativeRegistrationBodyValid'])
    def test_class_data_cannot_borrow_another_classes_registerWith_method(self):
        with tempfile.TemporaryDirectory() as folder:
            p=Path(folder)/'wrong-owner.apk';fixture(p,foreign_owner=True)
            with self.assertRaisesRegex(ValueError,'declaring class mismatch'):gate.inspect(p,['test.Plugin'])
if __name__=='__main__':unittest.main()
