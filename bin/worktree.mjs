import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';

function git(cwd,args,{bounded=false}={}) {
  const r=spawnSync('git',['-c','core.fsmonitor=false','-C',cwd,...args],{encoding:'utf8',windowsHide:true,timeout:15000,maxBuffer:1024*1024,env:{...process.env,GIT_OPTIONAL_LOCKS:'0'}});
  if(bounded && r.error?.code==='ENOBUFS')return {text:(r.stdout||'').slice(0,1024*1024),truncated:true};
  if(r.error || r.status!==0)throw new Error(`Git ${args[0]} failed: ${r.error?.message || r.stderr?.trim() || r.status}`);
  return bounded?{text:r.stdout,truncated:false}:r.stdout.trim();
}
const real = p => fs.realpathSync.native(p);
function inside(root,p) {const rel=path.relative(root,p);return !path.isAbsolute(rel)&&rel!=='..'&&!rel.startsWith('..'+path.sep);}
export function createTaskWorktree(sourceCwd,base='HEAD') {
  const sourceRepo=real(git(sourceCwd,['rev-parse','--show-toplevel']));
  sourceCwd=real(sourceCwd);
  if(!inside(sourceRepo,sourceCwd))throw new Error('Workspace must be inside its Git repository.');
  const baseCommit=git(sourceRepo,['rev-parse','--verify','--end-of-options',`${base}^{commit}`]);
  const sourceDirty=!!git(sourceRepo,['status','--porcelain']);
  const id=crypto.randomUUID();
  const branch=`codex/agy-${id}`;
  const parent=path.join(os.homedir(),'.codex','worktrees',`agy-${id}`);
  const worktreePath=path.join(parent,path.basename(sourceRepo));
  fs.mkdirSync(parent,{recursive:true});
  git(sourceRepo,['worktree','add','-b',branch,worktreePath,baseCommit]);
  const cwd=path.join(worktreePath,path.relative(sourceRepo,sourceCwd));
  const metadata={sourceRepo,sourceCwd,path:real(worktreePath),branch,baseCommit,sourceDirty,createdAt:new Date().toISOString()};
  // Retain the branch and worktree even if later execution/setup fails.
  if(!fs.existsSync(cwd))throw new Error(`Workspace subdirectory is absent at the selected base. Worktree retained at ${worktreePath}`);
  return {cwd:real(cwd),worktree:metadata};
}
export function validateTaskWorktree(worktree,cwd) {
  if(!worktree?.path || !worktree.sourceRepo || !/^[0-9a-f]{40,64}$/.test(worktree.baseCommit||''))throw new Error('Invalid worktree metadata.');
  const target=real(worktree.path);
  if(target!==real(git(target,['rev-parse','--show-toplevel'])))throw new Error('Worktree was replaced or moved.');
  if(real(git(target,['rev-parse','--path-format=absolute','--git-common-dir']))!==real(git(worktree.sourceRepo,['rev-parse','--path-format=absolute','--git-common-dir'])))throw new Error('Worktree belongs to another repository.');
  const listed=git(worktree.sourceRepo,['worktree','list','--porcelain','-z']).split('\0').filter(x=>x.startsWith('worktree ')).flatMap(x=>{try{return [real(x.slice(9))];}catch{return [];}});
  if(!listed.includes(target))throw new Error('Worktree is no longer registered.');
  if(git(target,['symbolic-ref','--short','HEAD'])!==worktree.branch)throw new Error('Worktree branch changed; inspect it before resuming.');
  if(!inside(target,real(cwd)))throw new Error('Run directory escaped its worktree.');
  return target;
}
export function readTaskDiff(manifest) {
  if(!manifest.worktree)throw new Error('This run does not use an isolated worktree.');
  const root=validateTaskWorktree(manifest.worktree,manifest.cwd);
  const patch=git(root,['diff','--no-ext-diff','--no-textconv','--no-color',manifest.worktree.baseCommit,'--'],{bounded:true});
  const status=git(root,['status','--porcelain=v1','-z','--untracked-files=all'],{bounded:true});
  const summary=git(root,['diff','--no-ext-diff','--no-textconv','--stat',manifest.worktree.baseCommit,'--'],{bounded:true});
  return {worktree:manifest.worktree,patch:patch.text,summary:summary.text,status:status.text.split('\0').filter(Boolean),truncated:patch.truncated||status.truncated||summary.truncated,readAt:new Date().toISOString(),note:'Tracked changes are compared with the task base, including commits, staged and unstaged edits. Untracked files are listed only. This is a live snapshot, not acceptance evidence.'};
}
