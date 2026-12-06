/** Local work only. Use one system-granted short quota per background visit. */
export interface BackgroundAllowance { id: number; duration: number; }
export interface BackgroundDriver { request(expire: () => void): BackgroundAllowance; cancel(id: number): void; }
export class BackgroundExecution {
  private disposed: boolean = false;
  private work: Set<string> = new Set<string>();
  private foregroundActive: boolean = true;
  private attempted: boolean = false;
  private allowance?: BackgroundAllowance;
  private expiresAt: number = 0;
  private timer: number = -1;
  private cleanup: number = -1;
  private cleanupId: number = -1;
  private generation: number = 0;
  private lastAllowed: boolean = true;
  private driver: BackgroundDriver;
  private changed: (allowed: boolean) => void;
  constructor(driver: BackgroundDriver, changed: (allowed: boolean) => void) {this.driver=driver;this.changed=changed;}
  allowed(): boolean { return !this.disposed && (this.foregroundActive || (this.allowance !== undefined && Date.now() < this.expiresAt)); }
  activity(id: string, active: boolean): void {
    if(this.disposed)return;
    if(active)this.work.add(id);else this.work.delete(id);
    if(!this.work.size){this.release();}
    else if(!this.foregroundActive){this.acquire();}
    this.publish();
  }
  foreground(active: boolean): void {
    if(this.disposed||this.foregroundActive===active)return;
    this.foregroundActive=active;
    if(active){this.attempted=false;this.release();}
    else if(this.work.size){this.acquire();}
    this.publish();
  }
  private acquire(): void {
    if(this.attempted||this.allowance)return;
    this.attempted=true;const generation=++this.generation;
    try {
      const allowance=this.driver.request(()=>this.expire(generation));
      if(allowance.id<0||allowance.duration<=0){if(allowance.id>=0)this.driver.cancel(allowance.id);return;}
      this.allowance=allowance; this.expiresAt=Date.now()+allowance.duration;
      this.timer=setTimeout(()=>this.expire(generation),Math.max(0,allowance.duration-6000));
    } catch (_) { this.allowance=undefined; }
  }
  private expire(generation: number): void {
    if(generation!==this.generation||!this.allowance)return;
    const id=this.allowance.id;this.allowance=undefined;
    if(this.timer!==-1)clearTimeout(this.timer);this.timer=-1;
    // The system callback leaves a short window to checkpoint and close requests.
    this.cleanupId=id;
    this.cleanup=setTimeout(()=>{this.cleanup=-1;this.cleanupId=-1;try{this.driver.cancel(id);}catch(_){}},4000);
    this.publish();
  }
  private release(): void {
    this.generation++;
    if(this.cleanup!==-1)clearTimeout(this.cleanup);this.cleanup=-1;
    if(this.cleanupId!==-1){try{this.driver.cancel(this.cleanupId);}catch(_){}this.cleanupId=-1;}
    if(this.timer!==-1)clearTimeout(this.timer);this.timer=-1;
    if(this.allowance){try{this.driver.cancel(this.allowance.id);}catch(_){}this.allowance=undefined;}
  }
  private publish(): void {const allowed=this.allowed();if(allowed!==this.lastAllowed){this.lastAllowed=allowed;this.changed(allowed);}}
  dispose(): void {this.disposed=true;this.work.clear();this.release();if(this.cleanup!==-1)clearTimeout(this.cleanup);this.cleanup=-1;}
}
