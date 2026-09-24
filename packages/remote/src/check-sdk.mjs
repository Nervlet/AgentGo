import {loadPi,PI_VERSION} from './pi-adapter.mjs';
try {await loadPi();process.stdout.write(JSON.stringify({sdkReady:true,expectedVersion:PI_VERSION})+'\n');}
catch(error){process.stderr.write(error.message+'\n');process.exitCode=1;}
