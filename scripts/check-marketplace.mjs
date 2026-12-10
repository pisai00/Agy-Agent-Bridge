import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
const repo=fileURLToPath(new URL('../',import.meta.url));
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'agy-marketplace-profile-'));
const codex=process.argv[2];
if(!codex)throw new Error('Usage: node scripts/check-marketplace.mjs <codex-executable>');
const env={...process.env,CODEX_HOME:profile};
const run=args=>execFileSync(codex,args,{env,cwd:repo,encoding:'utf8',timeout:60000});
try {
 console.log(run(['plugin','marketplace','add',repo,'--json']));
 console.log(run(['plugin','add','agy-bridge@agy-bridge-marketplace','--json']));
 const listed=run(['plugin','list','--marketplace','agy-bridge-marketplace','--json']);
 assert.ok(listed.includes('agy-bridge'));
 console.log(listed);
 console.log('PASS: local marketplace discovery and installation in isolated Codex profile.');
} finally {
 assert.ok(path.resolve(profile).startsWith(path.resolve(os.tmpdir())+path.sep));fs.rmSync(profile,{recursive:true,force:true});
}
