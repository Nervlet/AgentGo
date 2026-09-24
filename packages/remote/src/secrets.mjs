// Credentials never become tool environment or stored event metadata.
export function redact(value, secret) {
  if (typeof value === 'string') return secret ? value.split(secret).join('[redacted]') : value;
  if (Array.isArray(value)) return value.map(item => redact(item, secret));
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([key,item])=>[key,redact(item,secret)]));
  return value;
}
export class SecretSafeText {
  constructor(secret, emit) { this.secret=secret;this.emit=emit;this.pending=''; }
  push(delta) { this.pending=redact(this.pending+delta,this.secret);const count=this.pending.length-Math.max(0,this.secret.length-1);if(count>0){this.emit(this.pending.slice(0,count));this.pending=this.pending.slice(count);} }
  flush() {if(this.pending)this.emit(redact(this.pending,this.secret));this.pending='';}
}
