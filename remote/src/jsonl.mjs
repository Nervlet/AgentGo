import { StringDecoder } from 'node:string_decoder';
import { RemoteError } from './errors.mjs';
export class JsonLineDecoder {
  constructor(onLine, onError, maxBytes = 1024 * 1024) { this.onLine=onLine;this.onError=onError;this.maxBytes=maxBytes;this.decoder=new StringDecoder('utf8');this.pending='';this.failed=false; }
  push(chunk) {
    if(this.failed)return;
    this.pending += this.decoder.write(chunk);
    let offset;
    while((offset=this.pending.indexOf('\n'))>=0){
      const line=this.pending.slice(0,offset);this.pending=this.pending.slice(offset+1);
      if(Buffer.byteLength(line)>this.maxBytes)return this.fail();
      if(!line.trim())continue;
      let value;try{value=JSON.parse(line);}catch{this.onError(new RemoteError('INVALID_JSON','协议消息不是有效 JSON'));continue;}
      this.onLine(value);
    }
    if(Buffer.byteLength(this.pending)>this.maxBytes)this.fail();
  }
  fail(){this.failed=true;this.pending='';this.onError(new RemoteError('FRAME_TOO_LARGE','协议消息超过大小限制'));}
}
export function sendFrame(socket,value){
  if(socket.destroyed)return;
  // A stalled phone must not stall a worker or grow daemon memory without bounds.
  if(socket.writableLength>4*1024*1024){socket.destroy();return;}
  socket.write(JSON.stringify(value)+'\n');
}
