function leagueProgressBadge(status) {
 const labels={completed:'✓ Completed',automatic:'✓ Automatic',pending:'● Pending',scheduled:'○ Scheduled',inactive:'— Inactive',unknown:'— Unavailable'};
 return '<span class="league-progress '+status+'">'+labels[status]+'</span>';
}
function leaguePlayerProgress(r,m,rows) {
 if(!rows&&r.decision_target&&m.user_id===window.__leagueBoardUid)return 'completed';
 if(!rows)return 'unknown';
 const d=(rows||[]).find(x=>x.round_id===r.id&&x.user_id===m.user_id);
 if(d?.completed)return d.automatic?'automatic':'completed';
 if(r.status==='scored'&&m.state==='joined'&&!d)return 'unknown';
 if(m.state!=='joined')return 'inactive';
 return r.status==='scheduled'?'scheduled':'pending';
}
function leaguePlayerBoard(r,mem,rows) {
 const ranked=[...mem].sort((a,b)=>(a.placement||999)-(b.placement||999)||b.score-a.score);
 const completed=ranked.filter(m=>['completed','automatic'].includes(leaguePlayerProgress(r,m,rows))).length;
 return '<div class="league-live-board"><div class="league-live-heading">● '+(r.status==='open'?'LIVE':r.status==='scored'?'ROUND LOG':'STANDINGS')+(r.round_no?' · ROUND '+r.round_no:'')+' · '+(rows?completed+'/'+mem.length:mem.length+' PLAYERS')+'</div><div class="league-live-grid">'+
 ranked.map((m,i)=>{
  const status=leaguePlayerProgress(r,m,rows);
  return '<div class="league-live-player '+status+'"><span class="league-live-rank">#'+(m.placement||i+1)+'</span><div class="league-live-avatar">'+esc(m.avatar||'😎')+'</div><strong>'+esc(m.display_name)+'</strong><span class="league-live-score">'+Number(m.score||0)+' pts</span>'+leagueProgressBadge(status)+'</div>';
 }).join('')+'</div></div>';
}
async function leagueStatusProgress(id,rounds,mem) {
 const r=rounds.find(x=>x.status==='open')||[...rounds].reverse().find(x=>x.status==='scored');
 if(!r){
  const target=q('leagueStatusProgress');
  if(target)target.innerHTML=leaguePlayerBoard({round_no:0,status:'scheduled'},mem,null);
  return;
 }
 const board=q('leagueStatusProgress');
 if(board)board.innerHTML=leaguePlayerBoard(r,mem,null);
 try {
  window.__leagueBoardUid=await LAPI().uid();
  const rows=await leagueOptionalProgress(id);
  if(LEAGUE_PICK!==id)return;
  const target=q('leagueStatusProgress');if(!target)return;
  clearInterval(window.__leagueBoardTimer);
  window.__leagueBoardTimer=setInterval(async()=>{
   if(!target.isConnected||LEAGUE_PICK!==id){clearInterval(window.__leagueBoardTimer);return}
   const latest=await leagueOptionalProgress(id);
   if(latest&&target.isConnected){
    const board=target.querySelector('.league-live-board');
    if(board)board.outerHTML=leaguePlayerBoard(r,mem,latest);
   }
  },15000);
  const last=[...rounds].filter(x=>x.status==='scored').sort((a,b)=>b.round_no-a.round_no)[0];
  const snapshot=last?await leagueStandingChanges(last.id):null;
  if(!target.isConnected||LEAGUE_PICK!==id)return;
  target.innerHTML=leaguePlayerBoard(r,mem,rows)+
   (last?'<div class="league-latest-outcome"><h3>Latest round outcome</h3>'+leagueDetailedOutcome(last,mem,null,snapshot)+'</div>':'')+
   (!rows?'<p class="muted">Player progress could not be loaded. Refresh to try again.</p>':'')+
   '<h3>Recent round log</h3>'+[...rounds].filter(x=>x.status==='scored'||x.status==='open').sort((a,b)=>b.round_no-a.round_no).slice(0,5).map(x=>{
    if(!rows)return '<p><b>Round '+x.round_no+'</b> · Progress unavailable</p>';
    const finished=mem.filter(m=>['completed','automatic'].includes(leaguePlayerProgress(x,m,rows))).map(m=>esc(m.display_name));
    return '<p><b>Round '+x.round_no+'</b> · '+(finished.join(', ')||'No decisions recorded yet')+'</p>';
   }).join('');
 }catch(e){const target=q('leagueStatusProgress');if(target)target.textContent='Player progress is unavailable. Please refresh later.'}
}
async function leagueRounds(id) {
 try {
  const [rounds,mem,rows,rules]=await Promise.all([LAPI().rounds(id),LAPI().members(id),leagueOptionalProgress(id),LAPI().rules(id)]);
  const visible=rounds.filter(r=>r.status==='open'||r.status==='scored');
  screen(hdr('League rounds',"leagueOpen('"+id+"')")+
   '<div class="card"><p class="muted">Only open and completed rounds are shown.</p></div>'+
   (!visible.length?'<p class="muted">No rounds have opened yet.</p>':'')+
   [...visible].sort((a,b)=>b.round_no-a.round_no).map(r=>{
    const done=rows?mem.filter(m=>['completed','automatic'].includes(leaguePlayerProgress(r,m,rows))).length:null;
    return '<div class="card"><h3>Round '+r.round_no+' · '+esc(leagueRuleTitle(rules.find(x=>x.round_id===r.id)))+' · '+esc(r.status==='scored'?'Complete':r.status==='open'?'Open':'Scheduled')+'</h3><p class="muted">'+leagueLocalTime(r.opens_at)+' – '+leagueLocalTime(r.deadline)+'</p><p>'+(done===null?'Player progress unavailable':done+'/'+mem.length+' player decisions recorded')+'</p><button class="btn ghost" onclick="leagueRoundPage(\''+id+'\',\''+r.id+'\')">View round</button></div>';
   }).join('')+'<button class="btn ghost" onclick="leagueOpen(\''+id+'\')">Back to status</button>');
 }catch(e){alert(e.message)}
}
async function leagueRoundPage(id,rid) {
 try {
  const [rounds,mem,rows,uid,ls,rules,makers]=await Promise.all([LAPI().rounds(id),LAPI().members(id),leagueOptionalProgress(id),LAPI().uid(),LAPI().list('current'),LAPI().rules(id),LAPI().makers(id)]);
  const r=rounds.find(x=>x.id===rid),l=ls.find(x=>x.id===id);
  window.__leagueBoardUid=uid;
  if(!r||!l)throw new Error('Round not found');
  const rule=rules.find(x=>x.round_id===rid),maker=makers.find(x=>x.round_no===r.round_no);
  const mine=mem.find(m=>m.user_id===uid),voted=!!r.decision_target,canChoose=r.status==='open'&&Date.now()<Date.parse(r.deadline)&&rule?.can_vote&&!voted;
  const votes=['open','public'].includes(rule?.round_type)?await LAPI().openVotes(rid):[];
  screen(hdr('Round '+r.round_no,"leagueRounds('"+id+"')")+
   leagueRoundIntro(r,rule,canChoose,voted)+
   leaguePlayerBoard(r,mem,rows)+'<p class="league-deadline">◷ Voting closes <strong>'+leagueLocalTime(r.deadline)+'</strong></p>'+
   (voted?'<div class="league-receipt"><strong>✓ Vote recorded</strong><p>Your choice is final. Check back after '+leagueLocalTime(r.deadline)+' for the next update.</p></div>':'')+
   (canChoose?leagueVotePanel(id,rid,mem.filter(m=>m.state==='joined'&&m.user_id!==uid),l.mode):'')+
   (votes.length?'<div class="card"><h3>Open votes</h3>'+votes.map(v=>'<p>'+esc(mem.find(m=>m.user_id===v.voter_id)?.display_name||'Player')+' → '+esc(mem.find(m=>m.user_id===v.target_id)?.display_name||'Player')+'</p>').join('')+'</div>':'')+
   (canChoose&&maker?leagueMakerForm(rid,mem,maker.target_count):'')+
   (r.status==='scored'?leagueDetailedOutcome(r,mem,l.mode,await leagueStandingChanges(r.id)):'' )+
   '<button class="btn" onclick="leagueOpen(\''+id+'\')">Done · Back to status</button>');
 }catch(e){alert(e.message)}
}
function leagueMakerForm(rid,mem,count) {
 return '<div class="card"><h3>Gamemaker choice</h3><p>Select '+count+' players and a point change.</p>'+
  mem.filter(m=>m.state==='joined').map(m=>'<label><input type="checkbox" class="maker-target" value="'+esc(m.user_id)+'"> '+esc(m.display_name)+'</label>').join('')+
  '<select id="makerDelta">'+[-3,-2,-1,1,2,3].map(n=>'<option value="'+n+'">'+(n>0?'+':'')+n+'</option>').join('')+'</select>'+
  '<button class="btn" onclick="leagueMakerSubmit(\''+rid+'\','+count+')">Save Gamemaker choice</button></div>';
}
async function leagueMakerSubmit(rid,count) {
 const targets=[...document.querySelectorAll('.maker-target:checked')].map(x=>x.value);
 if(targets.length!==count){alert('Select exactly '+count+' players.');return}
 try {await LAPI().makerChoose(rid,targets,+q('makerDelta').value);alert('Choice saved.')}
 catch(e){alert(e.message)}
}
async function leagueDecidePage(id,round,target) {
 try {
  await LAPI().call('decide',{p_round:round,p_target:target});
  const uid=await LAPI().uid(),rounds=await LAPI().rounds(id),saved=rounds.find(r=>r.id===round);
  if(saved?.decision_target!==target)throw new Error('Your vote could not be confirmed. Please reopen the round and try again.');
  window.__leagueBoardUid=uid;
  await leagueOpen(id);
 }
 catch(e){alert(e.message)}
}
const LEAGUE_RULES={
 opening:['Opening Vote','Vote for a player. The top three earn 5, 3 and 1 points.'],
 secret:['Secret Vote','Votes stay hidden until the round closes.'],
 open:['Open Vote','Votes are visible to the league as they are submitted.'],
 double_points:['Double Points Vote','The top three earn 10, 6 and 2 points.'],
 mystery:['Mystery Vote','The most voted player gains 5 points, loses 5 points or misses the next vote. The outcome is hidden until voting closes.'],
 stall:['Stall Vote','The top three vote recipients cannot vote in the next round.'],
 double_vote:['Double Vote','The winner earns points and gets a vote worth 3 or 5 in the next round.'],
 five_bonus:['5 Point Vote','The most voted player gains or loses 5 points.'],
 ai_fate:['AI Fate Vote','AI decides whether the standings leader gains points, loses points or misses the next vote.'],
 gamemaker:['Gamemaker Vote','The most voted player chooses who gains or loses 1, 2 or 3 points next round.'],
 killcard:['Killcard','One or two selected players choose who is eliminated.'],
 public:['Public Vote','Votes are revealed to the group.'],
 chain:['Save Chain','Players save one another in a chain. The last unsaved player is eliminated.'],
 clock:['Beat the Clock','Reach agreement or a random player is eliminated.'],
 wheel:['The Wheel','Chance chooses who leaves.'],
 verdict:['AI Verdict','AI chooses a player to eliminate.'],
 nomA:['Group Nominates, AI Decides','Players nominate candidates and AI chooses between the top two.'],
 nomB:['AI Nominates, Group Decides','AI nominates two candidates and players vote.'],
 ghostA:['Ghosts Decide','Players nominate candidates and eliminated players decide.'],
 ghostB:['Ghost Nominations','Eliminated players nominate candidates and active players decide.'],
 ghostV:['Ghost Vote','Only eliminated players vote.'],
 jury:['Mixed Jury','Two groups are selected from active players, eliminated players and AI.'],
 global:['Global Vote','Active players, eliminated players and AI vote.']
};
function leagueRuleTitle(rule){return LEAGUE_RULES[rule?.round_type]?.[0]||'Round vote'}
function leagueRuleDescription(rule){return LEAGUE_RULES[rule?.round_type]?.[1]||'Choose another player.'}
async function leagueOptionalProgress(id) {
 try {return await LAPI().progress(id)} catch(e){return null}
}

function leagueRoundIntro(r,rule,canChoose,voted) {
 const state=voted?'Vote recorded':r.status==='scored'?'Results ready':canChoose?'Voting open':'Round information';
 return '<section class="league-round-intro"><div class="league-round-eyebrow"><span>◆ ROUND '+Number(r.round_no)+'</span><span class="league-round-pill">'+state+'</span></div>'+
 '<h2>'+esc(leagueRuleTitle(rule))+'</h2><p>'+esc(leagueRuleDescription(rule))+'</p>'+
 (rule?.rule_data?.revealed?'<div class="league-round-outcome"><b>Outcome</b> · '+esc(rule.rule_data.effect||'')+'</div>':'')+
 (rule?.blocked?'<div class="league-round-outcome">Your vote is blocked this round.</div>':'')+
 '</section>';
}
function leagueVotePanel(id,rid,players,mode) {
 return '<section class="league-vote-panel"><div class="league-vote-kicker">YOUR TURN</div><h3>Choose a player</h3><p>Select one player below. Your vote is final once submitted.</p><div class="league-vote-grid">'+
 players.map(m=>'<button class="league-vote-option" onclick="leagueDecidePage(\''+id+'\',\''+rid+'\',\''+m.user_id+'\')"><span class="league-vote-avatar">'+esc(m.avatar||'😎')+'</span><span class="league-vote-name">'+esc(m.display_name)+'<small>'+(mode==='points'?'Vote for player':'Eliminate player')+'</small></span><span class="league-vote-arrow" aria-hidden="true">›</span></button>').join('')+
 '</div></section>';
}

async function leagueStandingChanges(id) {
 try { const sb=await getSB(); const r=await sb.rpc('clique_league_standing_changes',{p_round:id}); return r.error?null:r.data; } catch {return null}
}
function leagueDetailedOutcome(r,mem,mode,snapshot) {
 const before=snapshot?.before, after=snapshot?.after;
 if(!Array.isArray(before)||!Array.isArray(after)) return '<div class="card"><b>Round '+Number(r.round_no)+' results</b>'+((Array.isArray(r.result?.podium)?r.result.podium:[]).map((id,i)=>'<p>'+(['🥇','🥈','🥉'][i]||'•')+' '+esc(mem.find(m=>m.user_id===id)?.display_name||'Player')+'</p>').join(''))+'<p class="muted">Historical rank and point changes were not recorded for this round.</p></div>';
 const rows=[...after].sort((a,b)=>a.rank-b.rank).map(a=>{
  const b=before.find(x=>x.id===a.id),m=mem.find(x=>x.user_id===a.id);
  if(!b)return '';
  const delta=a.score-b.score,move=b.rank-a.rank;
  const name=a.display_name||m?.display_name||'Player';
  const change=move>0?'↑ Up '+move:move<0?'↓ Down '+(-move):'— Unchanged';
  return '<div class="league-change-row"><div><strong>'+esc(name)+'</strong><small>#'+b.rank+' → #'+a.rank+' · '+change+(a.state==='eliminated'&&b.state!=='eliminated'?' · Eliminated':'')+'</small></div><b class="'+(delta<0?'loss':delta>0?'gain':'')+'">'+(delta>0?'+':'')+delta+' pts</b></div>';
 }).join('');
 return '<section class="league-round-intro"><div class="league-round-eyebrow">ROUND '+Number(r.round_no)+' · RESULTS</div><h2>Standings changes</h2><p>Points and positions compared with the start of this round.</p></section><div class="card">'+rows+'</div>';
}
