import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const bridge = fileURLToPath(new URL('../bin/agy-bridge.mjs', import.meta.url));
test('cancel reaches only the owned live child and preserves activity/evidence', { skip: process.platform !== 'win32', timeout: 30000 }, async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-cancel-'));
  let child;
  try {
    const exe = path.join(root, 'fake-agy.exe');
    const source = path.join(root, 'fake.cs');
    fs.writeFileSync(source, `using System; using System.Threading;
class Fake { static void Main() {
 Console.WriteLine("{\\"event\\":\\"init\\",\\"conversation_id\\":\\"fake-cancel\\"}");
 Console.WriteLine("{\\"event\\":\\"step_update\\",\\"step_update\\":{\\"step_type\\":\\"tool\\",\\"state\\":\\"ACTIVE\\",\\"tool_name\\":\\"wait_test\\"}}");
 Console.Out.Flush(); Thread.Sleep(20000);
} }`);
    const ps = path.join(root, 'build.ps1');
    fs.writeFileSync(ps, `param($Source,$Exe)\n$ErrorActionPreference='Stop'\nAdd-Type -Path $Source -OutputAssembly $Exe -OutputType ConsoleApplication\n`);
    execFileSync('powershell.exe', ['-NoProfile','-ExecutionPolicy','Bypass','-File',ps,source,exe], { timeout:10000, windowsHide:true });
    const run = path.join(root, 'run');
    child = spawn(process.execPath, [bridge,'run','--cwd',root,'--agy',exe,'--prompt','test','--run-dir',run,'--state-dir',path.join(root,'state'),'--no-window'], { stdio:'ignore', windowsHide:true });
    const closed = new Promise(resolve => child.once('close', resolve));
    let manifest;
    for (let i=0;i<80;i++) {
      try { manifest = JSON.parse(fs.readFileSync(path.join(run,'manifest.json'))); } catch {}
      if (manifest?.currentTool === 'wait_test') break;
      await new Promise(resolve => setTimeout(resolve,100));
    }
    assert.equal(manifest?.currentTool,'wait_test');
    assert.ok(manifest.lastActivityAt);
    // Simulate a Windows reader that allows reads but temporarily prevents rename.
    const lockerScript = path.join(root,'lock.ps1');
    fs.writeFileSync(lockerScript, `param($Manifest,$Ready)\n$f=[IO.File]::Open($Manifest,'Open','Read',[IO.FileShare]::Read)\ntry { [IO.File]::WriteAllText($Ready,'ready'); Start-Sleep -Milliseconds 900 } finally { $f.Dispose() }\n`);
    const ready = path.join(root,'locked');
    const locker = spawn('powershell.exe',['-NoProfile','-ExecutionPolicy','Bypass','-File',lockerScript,path.join(run,'manifest.json'),ready],{stdio:'ignore',windowsHide:true});
    const unlocked = new Promise(resolve => locker.once('close',resolve));
    for (let i=0; i<30 && !fs.existsSync(ready); i++) await new Promise(resolve => setTimeout(resolve,100));
    assert.ok(fs.existsSync(ready),'Manifest lock acquired');
    const response = JSON.parse(execFileSync(process.execPath,[bridge,'cancel','--run-dir',run], { encoding:'utf8', windowsHide:true }));
    assert.equal(response.status,'cancel_requested');
    await closed;
    await unlocked;
    manifest = JSON.parse(fs.readFileSync(path.join(run,'manifest.json')));
    assert.equal(manifest.status,'cancelled');
    assert.equal(manifest.remoteCancelVerified,false);
    assert.ok(manifest.endedAt);
    assert.ok(fs.readFileSync(path.join(run,'events.ndjson'),'utf8').includes('wait_test'));
    assert.throws(() => execFileSync(process.execPath,[bridge,'cancel','--run-dir',run], { stdio:'pipe' }));
  } finally {
    if (child && child.exitCode === null) child.kill();
    fs.rmSync(root,{recursive:true,force:true});
  }
});
