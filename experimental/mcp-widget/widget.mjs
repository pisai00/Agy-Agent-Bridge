import { App } from '@modelcontextprotocol/ext-apps';
const app = new App({ name: 'AGY Task', version: '0.2.0' });
const $ = s => document.querySelector(s);
const thread = $('#thread'), message = $('#message');
let revision, snapshot, busy = false, acting = false, connected = false, request;
const drafts = new Map();
function fitHost(context = app.getHostContext()) {
  const dims = context?.containerDimensions;
  const height = dims?.height ?? (context?.displayMode === 'inline' ? Math.min(dims?.maxHeight ?? 640, 640) : undefined);
  if (Number.isFinite(height) && height > 0) document.documentElement.style.setProperty('--panel-height', `${height}px`);
  else document.documentElement.style.removeProperty('--panel-height');
}
app.onhostcontextchanged = () => fitHost();
function element(tag, text, className) { const el = document.createElement(tag); if (text !== undefined) el.textContent = text; if (className) el.className = className; return el; }
function controls() {
  $('#send').disabled = !connected || busy || acting || !snapshot?.controls?.canResume || !message.value.trim();
  $('#cancel').disabled = !connected || busy || acting || !snapshot?.controls?.canCancel;
  $('#cancel').textContent = snapshot?.controls?.cancelling ? 'Cancelling…' : 'Cancel task';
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
  snapshot = data;
  $('#status').textContent = `${data.controls?.cancelling ? 'cancelling' : data.status.replaceAll('_',' ')} · ${data.cards.filter(c=>c.kind==='tool').length} tools`;
  $('#connection').textContent = `Updated ${new Date(data.readAt).toLocaleTimeString()}${data.warnings ? ' · Some malformed events skipped' : ''}`;
  $('#session').textContent = data.conversationId || data.runId;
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
      article.append(element('header',card.kind==='user'?'You / Coordinator':'AGY'),element('div',card.text,'message'));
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
try {await app.connect();fitHost();connected=true;$('#refresh').disabled=false;controls();await update();}
catch(e){$('#connection').textContent=`Host connection failed: ${e.message}`;}
setInterval(()=>{if(document.visibilityState==='visible'&&$('#live').checked)update();},2000);
