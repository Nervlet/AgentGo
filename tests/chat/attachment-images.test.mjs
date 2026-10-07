import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
const id = '11111111-1111-4111-a111-111111111111';
const file = (patch = {}) => ({ id, name: 'photo.dat', size: 8, target: 'machine', transferred: 8, status: 'ready',
  remotePath: '/home/dev/.nervlet-attachments/upload/photo.dat', error: '', ...patch });
const plain = value => JSON.parse(JSON.stringify(value));
const png = Uint8Array.from([137,80,78,71,13,10,26,10]);
test('image recognition follows bytes for PNG JPEG GIF and WebP and rejects HEIC and extensions alone', () => {
  for (const [bytes, mime] of [[png,'image/png'], [[255,216,255,224],'image/jpeg'],
    [Buffer.from('GIF89a'),'image/gif'], [Buffer.from('GIF87a'),'image/gif'],
    [Buffer.from('RIFF1234WEBP'),'image/webp']]) assert.equal(model.attachmentImageMimeType(Uint8Array.from(bytes)),mime);
  for (const bytes of [[], [255,216], Buffer.from('image.png'), Buffer.from('0000ftypheic')])
    assert.equal(model.attachmentImageMimeType(Uint8Array.from(bytes)), '');
});
test('vision input contains remote paths only, enforces sizes and upload target, and preserves ordinary files', () => {
  const picture = file({mimeType:'image/png',localPath:'/app/chat-attachments/'+id});
  assert.deepEqual(plain(model.attachmentImageInputs([picture,file({name:'notes.txt'})],'machine')),
    [{path:picture.remotePath,mimeType:'image/png'}]);
  assert.match(model.attachmentPrompt('',[picture]), /^Please review the images I attached/);
  assert.ok(model.attachmentPrompt('',[picture]).includes(picture.remotePath));
  assert.throws(()=>model.attachmentImageInputs([picture],'different'), /机器/);
  assert.throws(()=>model.attachmentImageInputs([file({mimeType:'image/png',status:'uploading'})]), /上传/);
  assert.throws(()=>model.attachmentImageInputs([file({mimeType:'image/png',size:model.MAX_IMAGE_SIZE+1})]), /20 MB/);
  assert.throws(()=>model.attachmentImageInputs([file({mimeType:'image/png',size:model.MAX_IMAGE_SIZE}),file({mimeType:'image/jpeg',size:model.MAX_IMAGE_SIZE})]), /32 MB/);
  assert.deepEqual(plain(model.attachmentImageInputs([file({name:'notes.txt'})])), []);
});
test('image metadata survives draft copies and acknowledgement removes only the accepted image', () => {
  const picture = file({mimeType:'image/png',localPath:'/app/chat-attachments/'+id});
  assert.equal(model.validAttachment(picture),true);
  assert.deepEqual(plain(model.copyAttachment(picture)),picture);
  assert.equal(model.validAttachment(file({mimeType:'image/heic'})),false);
  assert.equal(model.validAttachment(file({mimeType:'image/png',localPath:'/app/private/file'})),false);
  assert.equal(model.acceptAttachmentPrompt('',[picture],model.attachmentPrompt('',[picture])).attachments.length,0);
});
function pickerHarness(bytes) {
  const files = new Map([['content://photo',Uint8Array.from(bytes)]]), handles = new Map(), removed=[], closed=[];
  let next=0, photoOptions;
  const fileIo = { OpenMode:{READ_ONLY:1}, async open(path){if(!files.has(path))throw Error('missing'); const fd=++next;handles.set(fd,path);return {fd};},
    async close(handle){closed.push(handle.fd);handles.delete(handle.fd);}, async stat(value){const content=files.get(typeof value==='number'?handles.get(value):value);return {size:content.length,isFile:()=>true};},
    async access(){return true;}, async read(fd,buffer,{offset,length}){const content=files.get(handles.get(fd)).slice(offset,offset+length);new Uint8Array(buffer).set(content);return content.length;},
    async copyFile(fd,path){files.set(path,files.get(handles.get(fd)).slice());},async unlink(path){removed.push(path);files.delete(path);} };
  const {AttachmentFiles}=loadEts('entry/src/main/ets/features/chat/service/AttachmentFiles.ets',{
    '@kit.CoreFileKit':{fileIo,fileUri:{FileUri:class {name='misleading.txt';}},picker:{DocumentViewPicker:class {async select(){return ['document'];}}}},
    '@kit.ArkTS':{util:{generateRandomUUID:()=>id}},
    '@kit.MediaLibraryKit':{photoAccessHelper:{PhotoViewMIMETypes:{IMAGE_TYPE:'image'},PhotoViewPicker:class {async select(options){photoOptions=options;return {photoUris:['content://photo']};}}}},
    '../../../core/workspace/TaskAttachment':model,'../../../core/ssh/SshCommandSession':{},'../../../core/ssh/SshExecChannel':{},
    '../../../core/ssh/SshCore':{},'../../../core/ssh/KnownHostsStore':{},'../../../core/credentials/CredentialRuntime':{},'./AttachmentTransfer':{}
  });
  return {service:new AttachmentFiles({filesDir:'/app'}),files,handles,removed,closed,photoOptions:()=>photoOptions};
}
test('photo picker uses image-only system selection and preparation copies bytes without decoding into App state',async()=>{
  const h=pickerHarness(png);
  assert.deepEqual(plain(await h.service.selectImages(2)),['content://photo']);
  assert.deepEqual(plain(h.photoOptions()),{MIMEType:'image',maxSelectNumber:2});
  const value=await h.service.prepare('content://photo','machine',true);
  assert.equal(value.mimeType,'image/png');assert.equal(value.name,'misleading.txt');
  assert.equal(value.localPath,'/app/chat-attachments/'+id);assert.deepEqual(h.files.get(value.localPath),png);
  assert.equal(h.handles.size,0);assert.equal(Object.hasOwn(value,'data'),false);
});
test('unsupported photos fail visibly and release copied files, while documents still accept ordinary files',async()=>{
  const h=pickerHarness(Buffer.from('0000ftypheic'));
  await assert.rejects(h.service.prepare('content://photo','machine',true),/暂不支持 HEIC/);
  assert.equal(h.handles.size,0);assert.equal(h.files.has('/app/chat-attachments/'+id),false);
  const document=await h.service.prepare('content://photo','machine');
  assert.equal(document.mimeType,undefined);assert.equal(document.localPath,undefined);
  await assert.rejects(h.service.selectImages(0),/10/);
});

test('restoring image drafts removes only known generated tail references and preserves prose and ordinary files',()=>{
 const picture=file({mimeType:'image/png'}),note=file({name:'notes.txt',remotePath:'/work/notes.txt'});
 const imageInputs=model.attachmentImageInputs([picture]);const draft='原文保持\n第二行  ';
 const prompt=model.attachmentPrompt(draft,[picture,note]);
 assert.equal(model.attachmentDraftFromPrompt(prompt,imageInputs),model.attachmentPrompt(draft,[note]));
 assert.equal(model.attachmentDraftFromPrompt(model.attachmentPrompt(draft,[picture]),imageInputs),draft.trim());
 assert.equal(model.attachmentDraftFromPrompt(prompt,[]),prompt);
 assert.equal(model.attachmentDraftFromPrompt(prompt,[{path:'/different.png',mimeType:'image/png'}]),prompt);
 for(const modified of [prompt+'\n我在末尾添加的文字',prompt+'\n'+JSON.stringify({name:'manual',path:picture.remotePath,note:'keep'}),
  '正文里提到了 '+picture.remotePath,JSON.stringify({name:'photo',path:picture.remotePath})])
  assert.equal(model.attachmentDraftFromPrompt(modified,imageInputs),modified);
});
test('repeated fork or queue restoration does not grow image footers and removing the chip removes its generated reference',()=>{
 const picture=file({mimeType:'image/png'}),images=model.attachmentImageInputs([picture]);
 const original=model.attachmentPrompt('分析这张图',[picture]);let prompt=original;
 for(let i=0;i<5;i++)prompt=model.attachmentPrompt(model.attachmentDraftFromPrompt(prompt,images),[picture]);
 assert.equal(prompt,original);
 const edited=model.attachmentDraftFromPrompt(prompt,images);
 assert.equal(model.attachmentPrompt(edited,[]),'分析这张图');
});
