import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createTaskWorktree, validateTaskWorktree, readTaskDiff } from '../bin/worktree.mjs';
import { createController } from '../experimental/mcp-widget/controller.mjs';
const bridge=fileURLToPath(new URL('../bin/agy-bridge.mjs',import.meta.url));
const git=(cwd,...args)=>execFileSync('git',['-C',cwd,...args],{encoding:'utf8',windowsHide:true});

test('isolated CLI run/resume preserves original dirty files and task base; diff includes commits and staged/unstaged edits', {skip:process.platform!=='win32',timeout:30000},()=>{
 const temp=fs.mkdtempSync(path.join(os.tmpdir(),'agy-worktree-test-'));
 const repo=path.join(temp,'source repo');fs.mkdirSync(repo);
 let wt;
 try {
  git(repo,'init');git(repo,'config','core.autocrlf','false');git(repo,'config','user.name','Test');git(repo,'config','user.email','test@example.invalid');
  fs.writeFileSync(path.join(repo,'tracked.txt'),'base\n');git(repo,'add','.');git(repo,'commit','-m','base');
  fs.writeFileSync(path.join(repo,'tracked.txt'),'original dirty\n');fs.writeFileSync(path.join(repo,'private.env'),'not copied');
  const cs=path.join(temp,'fake.cs'),exe=path.join(temp,'fake.exe');
  fs.writeFileSync(cs,`using System; using System.IO; class Fake { static void Main() {
    File.AppendAllText("tracked.txt","turn\\n");
    Console.WriteLine("{\\"event\\":\\"init\\",\\"conversation_id\\":\\"fake-worktree\\"}");
    Console.WriteLine("{\\"event\\":\\"result\\",\\"result\\":{\\"status\\":\\"SUCCESS\\",\\"conversation_id\\":\\"fake-worktree\\"}}");
  } }`);
  const build=path.join(temp,'build.ps1');fs.writeFileSync(build,'param($Source,$Exe)\n$ErrorActionPreference="Stop"\nAdd-Type -Path $Source -OutputAssembly $Exe -OutputType ConsoleApplication\n');
  execFileSync('powershell.exe',['-NoProfile','-ExecutionPolicy','Bypass','-File',build,cs,exe],{windowsHide:true});
  const run1=path.join(temp,'run1'),run2=path.join(temp,'run2');
  const call=args=>execFileSync(process.execPath,[bridge,...args,'--no-window','--agy',exe,'--state-dir',path.join(temp,'state')],{encoding:'utf8',stdio:['ignore','pipe','pipe'],timeout:15000});
  call(['run','--cwd',repo,'--worktree','--prompt','literal first','--run-dir',run1]);
  const first=JSON.parse(fs.readFileSync(path.join(run1,'manifest.json')));wt=first.worktree;
  assert.equal(first.status,'process_completed');assert.equal(wt.sourceDirty,true);
  assert.equal(fs.readFileSync(path.join(repo,'tracked.txt'),'utf8'),'original dirty\n');
  assert.equal(fs.existsSync(path.join(wt.path,'private.env')),false);
  assert.equal(fs.readFileSync(path.join(first.cwd,'tracked.txt'),'utf8'),'base\nturn\n');
  call(['resume','--from-run',run1,'--prompt','literal followup','--run-dir',run2]);
  const second=JSON.parse(fs.readFileSync(path.join(run2,'manifest.json')));
  assert.deepEqual(second.worktree,wt);assert.equal(second.cwd,first.cwd);
  assert.equal(fs.readFileSync(path.join(first.cwd,'tracked.txt'),'utf8'),'base\nturn\nturn\n');
  assert.equal(fs.readFileSync(path.join(run2,'prompt.txt'),'utf8'),'literal followup');
  git(wt.path,'add','tracked.txt');git(wt.path,'commit','-m','candidate');
  fs.appendFileSync(path.join(wt.path,'tracked.txt'),'staged\n');git(wt.path,'add','tracked.txt');fs.appendFileSync(path.join(wt.path,'tracked.txt'),'unstaged\n');
  fs.writeFileSync(path.join(wt.path,'new.txt'),'untracked contents not rendered');
  const diff=readTaskDiff(second);
  for(const token of ['+turn','+staged','+unstaged'])assert.ok(diff.patch.includes(token));
  assert.ok(diff.status.includes('?? new.txt'));assert.ok(!diff.patch.includes('untracked contents'));
  const cliDiff=JSON.parse(execFileSync(process.execPath,[bridge,'diff','--run-dir',run2],{encoding:'utf8'}));assert.equal(cliDiff.patch,diff.patch);
  const controller=createController('--run-dir',run2);
  assert.deepEqual(controller.snapshot().worktree,wt);
  assert.equal(controller.diff({runId:second.runId}).patch,diff.patch);
  assert.throws(()=>controller.diff({runId:'stale-run'}),/selected run changed/);
  assert.throws(()=>call(['resume','--from-run',run2,'--cwd',temp,'--prompt','wrong','--run-dir',path.join(temp,'wrong')]),/recorded worktree/);
  git(wt.path,'switch','-c','codex/test-wrong-branch');assert.throws(()=>validateTaskWorktree(wt,second.cwd),/branch changed/);git(wt.path,'switch',wt.branch);
  assert.equal(fs.readFileSync(path.join(repo,'tracked.txt'),'utf8'),'original dirty\n');
 } finally {
  if(wt){
   const allowed=path.join(os.homedir(),'.codex','worktrees')+path.sep;
   assert.ok(path.resolve(wt.path).startsWith(allowed));
   // Only this disposable synthetic fixture is removed; product code never cleans worktrees.
   git(repo,'worktree','remove','--force',wt.path);fs.rmdirSync(path.dirname(wt.path));
  }
  assert.ok(path.resolve(temp).startsWith(path.resolve(os.tmpdir())+path.sep));fs.rmSync(temp,{recursive:true,force:true});
 }
});

test('worktree refuses non-Git workspaces and invalid bases without creating a task',()=>{
 const temp=fs.mkdtempSync(path.join(os.tmpdir(),'agy-invalid-base-'));
 try{
  assert.throws(()=>createTaskWorktree(temp),/Git/);
  git(temp,'init');
  assert.throws(()=>createTaskWorktree(temp,'not-a-commit'),/Git/);
 }finally{assert.ok(path.resolve(temp).startsWith(path.resolve(os.tmpdir())+path.sep));fs.rmSync(temp,{recursive:true,force:true});}
});
