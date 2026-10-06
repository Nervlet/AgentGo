import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

function fixture(sizes=[30000,6000]) {
  const decoded=[],released=[];
  const module=loadEts('entry/src/main/ets/core/agent/local/LocalImagePreview.ets',{
    '@kit.ArkTS':{util:{Base64Helper:class {
      decodeSync(value){return new Uint8Array(Buffer.from(value,'base64'));}
      encodeToStringSync(value){return Buffer.from(value).toString('base64');}
    }}},
    '@kit.ImageKit':{image:{
      createImageSource(){return {getImageInfo:async()=>({size:{width:1200,height:800}}),
        createPixelMap:async options=>{decoded.push(JSON.parse(JSON.stringify(options.desiredSize)));return {release:async()=>released.push('pixels')};},
        release:async()=>released.push('source')};},
      createImagePacker(){return {packing:async()=>new Uint8Array(sizes.shift()).buffer,release:async()=>released.push('packer')};}
    }}
  });
  return {...module,decoded,released};
}
test('native previews preserve screenshot aspect ratio, shrink to the wire budget and release decoded pixels',async()=>{
  const f=fixture(),data=Buffer.alloc(50000).toString('base64'),ref='durable-7-0:1',offsets=[];
  const result=await f.localImagePreview(ref,async offset=>{
    offsets.push(offset);const nextOffset=Math.min(data.length,offset+32000);
    return {detailRef:ref,field:'output',text:data.slice(offset,nextOffset),mimeType:'image/png',nextOffset,hasMore:nextOffset<data.length};
  });
  assert.deepEqual(offsets,[0,32000,64000]);
  assert.deepEqual(f.decoded,[{width:256,height:171},{width:128,height:85}]);
  assert.deepEqual(f.released,['pixels','pixels','packer','source']);
  assert.equal(result.field,'thumbnail');assert.equal(result.mimeType,'image/jpeg');
  assert.ok(result.text.length<=24*1024);assert.equal(result.nextOffset,result.text.length);
});
test('native image reads reject mixed or stuck pages before decoding',async()=>{
  const f=fixture(),ref='durable-7-0:1';
  await assert.rejects(f.localImagePreview(ref,async()=>({detailRef:ref,field:'output',text:'',mimeType:'image/png',nextOffset:0,hasMore:true})),/响应无效/);
  await assert.rejects(f.localImagePreview(ref,async()=>({detailRef:'durable-8-0:1',field:'output',text:'AAAA',mimeType:'image/png',nextOffset:4,hasMore:false})),/响应无效/);
  assert.deepEqual(f.decoded,[]);
});
