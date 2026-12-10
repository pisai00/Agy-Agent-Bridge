// Parse unified Git output without interpreting file content as HTML.
function gitPath(value) {
  if (!value.startsWith('"')) return value;
  const bytes=[];
  for(let i=1;i<value.length-1;i++) {
    if(value[i]==='\\') {
      const octal=value.slice(i+1).match(/^[0-7]{1,3}/);
      if(octal){bytes.push(parseInt(octal[0],8));i+=octal[0].length;continue;}
      const c=value[++i]; bytes.push(...new TextEncoder().encode(({n:'\n',t:'\t',r:'\r',b:'\b',f:'\f',v:'\v',a:'\x07'})[c]??c));
    } else {
      const cp=value.codePointAt(i), c=String.fromCodePoint(cp);
      bytes.push(...new TextEncoder().encode(c));if(cp>65535)i++;
    }
  }
  return new TextDecoder().decode(new Uint8Array(bytes));
}
export function parseDiff(patch='',status=[]) {
  const files=[];let file,oldLine=0,newLine=0,inHunk=false;
  for(const line of patch.split('\n')) {
    if(line.startsWith('diff --git ')) {
      const raw=line.slice(11), split=raw.lastIndexOf(' b/');
      const quoted=raw.match(/ ("b\/.*")$/);
      const name=quoted?gitPath(quoted[1]).slice(2):split>=0?raw.slice(split+3):raw;
      file={name,kind:'Modified',added:0,removed:0,lines:[]};files.push(file);inHunk=false;continue;
    }
    if(!file)continue;
    const hunk=line.match(/^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/);
    if(hunk){oldLine=+hunk[1];newLine=+hunk[2];inHunk=true;file.lines.push({kind:'hunk',text:line});continue;}
    if(inHunk) {
      if(line.startsWith('+')){file.added++;file.lines.push({kind:'add',newLine:newLine++,text:line.slice(1)});}
      else if(line.startsWith('-')){file.removed++;file.lines.push({kind:'remove',oldLine:oldLine++,text:line.slice(1)});}
      else if(line.startsWith(' '))file.lines.push({kind:'context',oldLine:oldLine++,newLine:newLine++,text:line.slice(1)});
      else if(line.startsWith('\\'))file.lines.push({kind:'meta',text:line});
      continue;
    }
    if(line.startsWith('new file mode'))file.kind='Added';
    if(line.startsWith('deleted file mode'))file.kind='Deleted';
    if(line.startsWith('rename from ')){file.kind='Renamed';file.previousName=gitPath(line.slice(12));}
    if(line.startsWith('rename to '))file.name=gitPath(line.slice(10));
    if(line.startsWith('+++ ')&&line.slice(4)!=='/dev/null')file.name=gitPath(line.slice(4)).slice(2);
    if(line.startsWith('--- ')&&file.kind==='Deleted')file.name=gitPath(line.slice(4)).slice(2);
    if(/^(Binary files|GIT binary patch|old mode|new mode|similarity index)/.test(line))file.lines.push({kind:'meta',text:line});
  }
  for(const entry of status)if(entry.startsWith('?? '))files.push({name:entry.slice(3),kind:'Untracked',added:0,removed:0,lines:[]});
  return files;
}
