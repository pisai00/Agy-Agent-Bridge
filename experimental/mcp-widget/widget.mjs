import { App } from '@modelcontextprotocol/ext-apps';
import { parseDiff } from './diff.mjs';
const app = new App({ name: 'AGY Task', version: '0.2.0' });
const $ = s => document.querySelector(s);
const thread = $('#thread'), message = $('#message');
let revision, snapshot, busy = false, acting = false, connected = false, request;
const drafts = new Map();
let diffView = false, diffBusy = false;
let diffFiles=[], selectedFile;
function selectFile(name) {
  selectedFile=name;
  for(const button of $('#diff-files').children)button.setAttribute('aria-pressed',String(button.dataset.file===name));
  const file=diffFiles.find(f=>f.name===name);
  $('#diff-output').replaceChildren();
  $('#diff-filename').textContent=file?.name || 'Changes';
  $('#diff-kind').textContent=file ? `${file.kind}${file.previousName ? ` · from ${file.previousName}` : ''}` : '';
  if(!file)return;
  if(!file.lines.length){$('#diff-output').append(element('div',file.kind==='Untracked'?'Untracked file · Content is not included in this preview.':'No text changes · Metadata-only change.','empty'));return;}
  // Keep large patches responsive. The CLI still provides the bounded raw patch.
  for(const line of file.lines.slice(0,4000)) {
    const row=element('div',undefined,`diff-line ${line.kind}`);
    row.append(element('span',line.oldLine??'','line-number'),element('span',line.newLine??'','line-number'),element('span',line.kind==='add'?'+':line.kind==='remove'?'-':'','line-sign'),element('span',line.text,'line-code'));
    $('#diff-output').append(row);
  }
  if(file.lines.length>4000)$('#diff-output').append(element('div','Preview limited to 4,000 lines for this file. Use CLI diff to inspect more.','empty'));
  $('#diff-output').scrollTop=0;
}
function renderDiff(data) {
  diffFiles=parseDiff(data.patch,data.status);$('#diff-files').replaceChildren();
  for(const file of diffFiles) {
    const button=element('button',undefined,'diff-file');button.type='button';button.dataset.file=file.name;
    button.append(element('span',file.name,'file-name'),element('span',file.kind,'file-kind'));
    const counts=element('span',undefined,'file-counts');
    if(file.kind!=='Untracked')counts.append(element('span',`+${file.added}`,'added-count'),element('span',`−${file.removed}`,'removed-count'));
    button.append(counts);button.addEventListener('click',()=>selectFile(file.name));$('#diff-files').append(button);
  }
  $('#diff-total').textContent=`${diffFiles.length} changed ${diffFiles.length===1?'file':'files'}`;
  $('#diff-info').textContent=data.truncated?'Partial output: use Git for the full diff.':'';
  $('#refresh-diff').title=`Last updated ${new Date(data.readAt).toLocaleTimeString()} · Compared with task start`;
  selectFile(diffFiles.some(f=>f.name===selectedFile)?selectedFile:diffFiles[0]?.name);
  if(!diffFiles.length)$('#diff-output').append(element('div',data.truncated?'Preview incomplete. Inspect changes with Git.':'No changes since this task started.','empty'));
}
function showView(diff) {
  diffView=diff; $('#thread').hidden=diff; $('#diff-panel').hidden=!diff;
  $('#composer').hidden=diff;document.body.classList.toggle('diff-mode',diff);
  $('#show-chat').setAttribute('aria-pressed',String(!diff));
  $('#show-diff').setAttribute('aria-pressed',String(diff));
}
async function loadDiff() {
  if(diffBusy || !snapshot?.worktree) return;
  const runId=snapshot.runId; diffBusy=true; $('#refresh-diff').disabled=true;
  $('#diff-info').textContent='Reading worktree changes…';$('#diff-panel').setAttribute('aria-busy','true');
  try {
    const result=await app.callServerTool({name:'read_agy_diff',arguments:{runId}});
    if(result.isError)throw new Error(result.content?.[0]?.text || 'Diff unavailable');
    if(snapshot.runId!==runId)return;
    renderDiff(result.structuredContent);
  } catch(e) {if(snapshot.runId===runId)$('#diff-info').textContent=`Could not load changes: ${e.message}`;}
  finally {diffBusy=false;$('#refresh-diff').disabled=false;$('#diff-panel').setAttribute('aria-busy','false');}
}
$('#show-chat').addEventListener('click',()=>showView(false));
$('#show-diff').addEventListener('click',()=>{showView(true);void loadDiff();});
$('#refresh-diff').addEventListener('click',loadDiff);
function fitHost(context = app.getHostContext()) {
  const dims = context?.containerDimensions;
  const height = dims?.height ?? (context?.displayMode === 'inline' ? Math.min(dims?.maxHeight ?? 640, 640) : undefined);
  if (Number.isFinite(height) && height > 0) document.documentElement.style.setProperty('--panel-height', `${height}px`);
  else document.documentElement.style.removeProperty('--panel-height');
}
app.onhostcontextchanged = () => fitHost();
async function expandOnOpen() {
  const context = app.getHostContext();
  if (context?.displayMode === 'fullscreen' || !context?.availableDisplayModes?.includes('fullscreen')) return;
  try {
    // The host chooses the expanded surface (a right-side app tab in Codex).
    // Request once per mount; refreshes must not reopen a panel the user closed.
    await app.requestDisplayMode({ mode: 'fullscreen' }, { timeout: 5000 });
    fitHost();
  } catch {
    // Hosts may require a user gesture; retain the working inline panel.
  }
}
function element(tag, text, className) { const el = document.createElement(tag); if (text !== undefined) el.textContent = text; if (className) el.className = className; return el; }
function controls() {
  $('#send').disabled = !connected || busy || acting || !snapshot?.controls?.canResume || !message.value.trim();
  $('#cancel').disabled = !connected || busy || acting || !snapshot?.controls?.canCancel;
  $('#cancel').textContent = snapshot?.controls?.cancelling ? '…' : '■';
  const cancelLabel=snapshot?.controls?.cancelling ? 'Cancelling task' : 'Cancel task';
  $('#cancel').title=cancelLabel;$('#cancel').setAttribute('aria-label',cancelLabel);
  $('#send').textContent = snapshot?.controls?.pending ? 'Starting…' : 'Send to AGY ↑';
}
function display(result) {
  if (result.isError) throw new Error(result.content?.find(c=>c.type==='text')?.text || 'Request failed');
  const data = result.structuredContent;
  if (!data?.cards) throw new Error('No transcript snapshot received');
  if (snapshot && snapshot.conversationId !== data.conversationId) {
    drafts.set(snapshot.conversationId, message.value);
    message.value = drafts.get(data.conversationId) || '';
  }
  if(snapshot?.runId!==data.runId){diffFiles=[];selectedFile=undefined;$('#diff-files').replaceChildren();$('#diff-output').replaceChildren();$('#diff-filename').textContent='Changes';$('#diff-kind').textContent='';$('#diff-total').textContent='';$('#diff-info').textContent='Select Refresh diff to read changes.';}
  snapshot = data;
  $('#show-diff').disabled=!data.worktree;
  $('#workspace').hidden=!data.worktree;
  $('#workspace-summary').textContent=data.worktree ? 'Worktree details' : '';
  $('#workspace-details').textContent=data.worktree ? `${data.worktree.branch}\n${data.worktree.path}\nBase ${data.worktree.baseCommit.slice(0,12)}${data.worktree.sourceDirty ? '\nOriginal uncommitted changes were not copied.' : ''}` : '';
  if(!data.worktree && diffView)showView(false);
  const state=data.controls?.cancelling ? 'cancelling' : data.status;
  const labels={process_completed:'Completed',running:'Running',waiting:'Waiting',launching:'Starting',cancelled:'Cancelled',cancelling:'Stopping',interrupted:'Interrupted',process_failed:'Failed'};
  $('#status').textContent=labels[state] || state.replaceAll('_',' ');
  $('#status').title=`${state.replaceAll('_',' ')} · ${data.cards.filter(c=>c.kind==='tool').length} tools`;
  $('#connection').textContent = data.warnings ? 'Some conversation events could not be read.' : '';
  $('#refresh').title = `Refresh task · Last updated ${new Date(data.readAt).toLocaleTimeString()}`;
  if (data.controls?.error) $('#notice').textContent = data.controls.error;
  controls();
  if (revision === data.revision) return;
  const follow = thread.scrollHeight - thread.scrollTop - thread.clientHeight < 70;
  const open = new Set([...thread.querySelectorAll('details[open]')].map(d=>d.dataset.key));
  const fragment = document.createDocumentFragment();
  for (const card of data.cards) {
    if (card.kind === 'agent' && !card.text) continue;
    const article = element('article',undefined,card.kind);
    if (card.kind === 'tool') {
      const details = element('details',undefined,'tool'); details.dataset.key=card.id; details.open=open.has(card.id) || card.state==='ACTIVE';
      details.append(element('summary',`${card.state==='ACTIVE' ? '◌' : '✓'} ${card.title} · ${card.state || 'pending'}`));
      if (card.parameters !== undefined) details.append(element('pre',typeof card.parameters==='string'?card.parameters:JSON.stringify(card.parameters,null,2)));
      if (card.output) details.append(element('pre',typeof card.output==='string'?card.output:JSON.stringify(card.output,null,2)));
      if (card.error) details.append(element('pre',JSON.stringify(card.error),'error'));
      article.append(details);
    } else {
      if(card.kind!=='user')article.append(element('header','AGY'));
      article.append(element('div',card.text,'message'));
    }
    fragment.append(article);
  }
  if (!data.cards.length) fragment.append(element('div','Waiting for an AGY task…','empty'));
  thread.replaceChildren(fragment); revision=data.revision;
  if(follow) thread.scrollTop=thread.scrollHeight;
}
async function update() {
  if (!connected || busy || acting) return;
  busy=true; controls();
  try { display(await app.callServerTool({name:'refresh_agy_transcript',arguments:{}})); }
  catch(e) { $('#connection').textContent=`Refresh failed: ${e.message}`; }
  finally { busy=false; controls(); }
}
async function action(name,args) {
  if (acting || busy) return false;
  acting=true; controls(); $('#notice').textContent='';
  try { display(await app.callServerTool({name,arguments:args})); return true; }
  catch(e) { $('#notice').textContent=e.message; return false; }
  finally { acting=false; controls(); }
}
$('#composer').addEventListener('submit',async e=>{
  e.preventDefault(); if ($('#send').disabled) return;
  const text=message.value, runId=snapshot.runId;
  if (!request || request.text!==text || request.runId!==runId) request={text,runId,requestId:crypto.randomUUID()};
  if(await action('resume_agy_task',request)) { if(message.value===text) message.value=''; request=null; controls(); }
});
message.addEventListener('input',controls);
message.addEventListener('keydown',e=>{if(e.key==='Enter'&&(e.ctrlKey||e.metaKey)){e.preventDefault();$('#composer').requestSubmit();}});
$('#cancel').addEventListener('click',()=>action('cancel_agy_task',{runId:snapshot.runId}));
$('#refresh').addEventListener('click',update);
app.ontoolresult=result=>{try{display(result);}catch(e){$('#notice').textContent=e.message;}};
try {await app.connect();fitHost();connected=true;$('#refresh').disabled=false;controls();void expandOnOpen();await update();}
catch(e){$('#connection').textContent=`Host connection failed: ${e.message}`;}
setInterval(()=>{if(document.visibilityState==='visible'&&$('#live').checked)update();},2000);
