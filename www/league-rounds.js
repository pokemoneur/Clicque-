function leagueProgressBadge(status) {
 const labels={completed:'✓ Completed',automatic:'✓ Automatic',pending:'● Impending',scheduled:'○ Scheduled',inactive:'— Inactive'};
 return '<span class="league-progress '+status+'">'+labels[status]+'</span>';
}
function leaguePlayerProgress(r,m,rows) {
 const d=rows.find(x=>x.round_id===r.id&&x.user_id===m.user_id);
 if(d?.completed)return d.automatic?'automatic':'completed';
 if(m.state!=='joined')return 'inactive';
 return r.status==='scheduled'?'scheduled':'pending';
}
async function leagueStatusProgress(id,rounds,mem) {
 const r=rounds.find(x=>x.status==='open')||[...rounds].reverse().find(x=>x.status==='scored');
 if(!r)return;
 try {
  const rows=await LAPI().progress(id);
  if(LEAGUE_PICK!==id)return;
  const target=q('leagueStatusProgress');if(!target)return;
  target.innerHTML='<h3>Round '+r.round_no+' · Player progress</h3>'+
   mem.map(m=>'<div class="league-player-row"><span>'+esc(m.avatar||'😎')+' '+esc(m.display_name)+'</span>'+leagueProgressBadge(leaguePlayerProgress(r,m,rows))+'</div>').join('')+
   '<h3>Recent round log</h3>'+[...rounds].filter(x=>x.status==='scored'||x.status==='open').sort((a,b)=>b.round_no-a.round_no).slice(0,5).map(x=>{
    const finished=mem.filter(m=>['completed','automatic'].includes(leaguePlayerProgress(x,m,rows))).map(m=>esc(m.display_name));
    return '<p><b>Round '+x.round_no+'</b> · '+(finished.join(', ')||'No decisions recorded yet')+'</p>';
   }).join('');
 }catch(e){const target=q('leagueStatusProgress');if(target)target.textContent='Player progress is unavailable. Please refresh later.'}
}
async function leagueRounds(id) {
 try {
  const [rounds,mem,rows]=await Promise.all([LAPI().rounds(id),LAPI().members(id),LAPI().progress(id)]);
  screen(hdr('League rounds',"leagueOpen('"+id+"')")+
   '<div class="card"><p class="muted">Select a round to see everyone’s progress.</p></div>'+
   [...rounds].sort((a,b)=>a.round_no-b.round_no).map(r=>{
    const done=mem.filter(m=>['completed','automatic'].includes(leaguePlayerProgress(r,m,rows))).length;
    return '<div class="card"><h3>Round '+r.round_no+' · '+esc(r.status==='scored'?'Complete':r.status==='open'?'Open':'Scheduled')+'</h3><p class="muted">'+leagueLocalTime(r.opens_at)+' – '+leagueLocalTime(r.deadline)+'</p><p>'+done+'/'+mem.length+' player decisions recorded</p><button class="btn ghost" onclick="leagueRoundPage(\''+id+'\',\''+r.id+'\')">View round</button></div>';
   }).join('')+'<button class="btn ghost" onclick="leagueOpen(\''+id+'\')">Back to status</button>');
 }catch(e){alert(e.message)}
}
async function leagueRoundPage(id,rid) {
 try {
  const [rounds,mem,rows,uid,ls]=await Promise.all([LAPI().rounds(id),LAPI().members(id),LAPI().progress(id),LAPI().uid(),LAPI().list('current')]);
  const r=rounds.find(x=>x.id===rid),l=ls.find(x=>x.id===id);
  if(!r||!l)throw new Error('Round not found');
  const mine=mem.find(m=>m.user_id===uid),canChoose=r.status==='open'&&Date.now()<Date.parse(r.deadline)&&mine?.state==='joined';
  screen(hdr('Round '+r.round_no,"leagueRounds('"+id+"')")+
   '<div class="card"><h3>Player status</h3><p class="muted">Opens '+leagueLocalTime(r.opens_at)+' · closes '+leagueLocalTime(r.deadline)+'</p>'+
   mem.map(m=>'<div class="league-player-row"><span>'+esc(m.avatar||'😎')+' '+esc(m.display_name)+(m.user_id===uid?' (you)':'')+'</span>'+leagueProgressBadge(leaguePlayerProgress(r,m,rows))+'</div>').join('')+'</div>'+
   (canChoose?'<div class="card"><h3>Your decision</h3>'+mem.filter(m=>m.state==='joined'&&m.user_id!==uid).map(m=>'<button class="btn ghost" onclick="leagueDecidePage(\''+id+'\',\''+rid+'\',\''+m.user_id+'\')">'+(l.mode==='points'?'Vote for':'Eliminate')+' '+esc(m.display_name)+'</button>').join('')+'</div>':'')+
   (r.status==='scored'?leagueRoundOutcome(r,mem,l.mode):'')+
   '<button class="btn" onclick="leagueOpen(\''+id+'\')">Done · Back to status</button>');
 }catch(e){alert(e.message)}
}
async function leagueDecidePage(id,round,target) {
 try {await LAPI().call('decide',{p_round:round,p_target:target});await leagueOpen(id)}
 catch(e){alert(e.message)}
}
