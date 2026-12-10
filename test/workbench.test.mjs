import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {spawn, execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
const viewer = fileURLToPath(new URL('../bin/viewer.ps1',import.meta.url));
const delay = ms => new Promise(resolve=>setTimeout(resolve,ms));
async function until(fn) { for(let i=0;i<100;i++){if(fn())return; await delay(100);} throw new Error('Workbench condition timed out'); }
test('one workbench routes another run, keeps separate drafts, and restores after restart', {skip:process.platform!=='win32',timeout:35000}, async()=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agy-window-'));
 const state=path.join(root,'state');
 const a=path.join(root,'a'), b=path.join(root,'b');
 const harness=path.join(root,'harness.ps1');
 let child;
 try {
  for(const [dir,cid] of [[a,'chat-a'],[b,'chat-b']]) {
   fs.mkdirSync(dir);
   fs.writeFileSync(path.join(dir,'manifest.json'),JSON.stringify({runId:cid,conversationId:cid,cwd:root,status:'process_completed'}));
   fs.writeFileSync(path.join(dir,'prompt.txt'),cid);
  }
  fs.writeFileSync(harness, `param($Viewer,$RunA,$RunB,$StateRoot,$Root,$Mode)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework
$script:TestStage=0
$script:CheckTimer=New-Object Windows.Threading.DispatcherTimer
$script:CheckTimer.Interval=[TimeSpan]::FromMilliseconds(600)
$script:CheckTimer.Add_Tick({
 try {
  if ($null -eq $script:Window -or -not $script:Window.IsLoaded) { return }
  if ($Mode -eq 'restore') {
   if ($script:ComposerInput.Text -cne ('Draft A '+[char]0x4E2D+[Environment]::NewLine+'  $(literal)')) { throw 'Draft not restored on restart' }
   [IO.File]::WriteAllText((Join-Path $Root 'restored'),'yes')
   $script:CheckTimer.Stop(); $script:Window.Close(); return
  }
  if ($script:TestStage -eq 0) {
   $script:ComposerInput.Text='Draft A '+[char]0x4E2D+[Environment]::NewLine+'  $(literal)'
   Switch-RunDirectory $RunB
   if ($script:ComposerInput.Text -ne '') { throw 'Draft leaked into another chat' }
   $script:ComposerInput.Text='Draft B'
   Switch-RunDirectory $RunA
   if ($script:ComposerInput.Text -cne ('Draft A '+[char]0x4E2D+[Environment]::NewLine+'  $(literal)')) { throw 'Draft A lost on switch' }
   [IO.File]::WriteAllText((Join-Path $Root 'ready'),'yes')
   $script:TestStage=1
  }
  if (Test-Path -LiteralPath (Join-Path $Root 'close')) {
   if ($script:ComposerInput.Text -ne 'Draft B') { throw 'Routed chat lost Draft B' }
   $script:CheckTimer.Stop(); $script:Window.Close()
  }
 } catch { [IO.File]::WriteAllText((Join-Path $Root 'error'),($_|Out-String)); $script:CheckTimer.Stop(); $script:Window.Close() }
})
$script:CheckTimer.Start()
. $Viewer -RunDir $RunA -StateRoot $StateRoot
`);
  const launch=mode=>spawn('powershell.exe',['-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',harness,viewer,a,b,state,root,mode],{windowsHide:true,stdio:'pipe'});
  child=launch('first');
  let errors=''; child.stderr.on('data',x=>errors+=x);
  const closed=new Promise(resolve=>child.once('close',resolve));
  await until(()=>fs.existsSync(path.join(root,'ready'))||fs.existsSync(path.join(root,'error')));
  assert.ok(!fs.existsSync(path.join(root,'error')),fs.existsSync(path.join(root,'error'))?fs.readFileSync(path.join(root,'error'),'utf8'):errors);
  const owner=JSON.parse(fs.readFileSync(path.join(state,'window.json')));
  const response=execFileSync('powershell.exe',['-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',viewer,'-RunDir',b,'-StateRoot',state],{encoding:'utf8',timeout:10000,windowsHide:true});
  assert.match(response,/existing AGY Workbench/);
  await until(()=>{try {const now=JSON.parse(fs.readFileSync(path.join(state,'window.json')));return now.pid===owner.pid&&path.basename(now.runDir)==='b';}catch{return false;}});
  fs.writeFileSync(path.join(root,'close'),'yes');
  assert.equal(await closed,0,errors);
  assert.ok(!fs.existsSync(path.join(root,'error')));
  child=launch('restore');
  assert.equal(await new Promise(resolve=>child.once('close',resolve)),0);
  assert.ok(fs.existsSync(path.join(root,'restored')));
 } finally {
  if(child&&child.exitCode===null)child.kill();
  fs.rmSync(root,{recursive:true,force:true});
 }
});
