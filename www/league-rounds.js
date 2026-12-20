function leagueProgressBadge(status) {
 const labels={completed:'✓ Completed',automatic:'✓ Automatic',pending:'● Impending',scheduled:'○ Scheduled',inactive:'— Inactive',unknown:'— Unavailable'};
 return '<span class="league-progress '+status+'">'+labels[status]+'</span>';
}
function leaguePlayerProgress(r,m,rows) {
 if(!rows)return 'unknown';
 const d=(rows||[]).find(x=>x.round_id===r.id&&x.user_id===m.user_id);
 if(d?.completed)return d.automatic?'automatic':'completed';
 if(r.status==='scored'&&m.state==='joined'&&!d)return 'unknown';
 if(m.state!=='joined')return 'inactive';
 return r.status==='scheduled'?'scheduled':'pending';
}
async function leagueStatusProgress(id,rounds,mem) {
 const r=rounds.find(x=>x.status==='open')||[...rounds].reverse().find(x=>x.status==='scored');
 if(!r)return;
 try {
  const rows=await leagueOptionalProgress(id);
  if(LEAGUE_PICK!==id)return;
  const target=q('leagueStatusProgress');if(!target)return;
  target.innerHTML='<h3>Round '+r.round_no+' · Player progress</h3>'+
   mem.map(m=>'<div class="league-player-row"><span>'+esc(m.avatar||'😎')+' '+esc(m.display_name)+'</span>'+leagueProgressBadge(leaguePlayerProgress(r,m,rows))+'</div>').join('')+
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
  if(!r||!l)throw new Error('Round not found');
  const rule=rules.find(x=>x.round_id===rid),maker=makers.find(x=>x.round_no===r.round_no);
  const mine=mem.find(m=>m.user_id===uid),canChoose=r.status==='open'&&Date.now()<Date.parse(r.deadline)&&rule?.can_vote;
  const votes=['open','public'].includes(rule?.round_type)?await LAPI().openVotes(rid):[];
  screen(hdr('Round '+r.round_no,"leagueRounds('"+id+"')")+
   '<div class="card"><h3>'+esc(leagueRuleTitle(rule))+'</h3><p>'+esc(leagueRuleDescription(rule))+'</p>'+(rule?.rule_data?.revealed?'<p>Outcome: '+esc(rule.rule_data.effect||'')+'</p>':'')+(rule?.blocked?'<p class="league-progress pending">Your vote is blocked this round.</p>':'')+'</div>'+
   '<div class="card"><h3>Player status</h3><p class="muted">Opens '+leagueLocalTime(r.opens_at)+' · closes '+leagueLocalTime(r.deadline)+'</p>'+
   mem.map(m=>'<div class="league-player-row"><span>'+esc(m.avatar||'😎')+' '+esc(m.display_name)+(m.user_id===uid?' (you)':'')+'</span>'+leagueProgressBadge(leaguePlayerProgress(r,m,rows))+'</div>').join('')+'</div>'+
   (canChoose?'<div class="card"><h3>Your decision</h3>'+mem.filter(m=>m.state==='joined'&&m.user_id!==uid).map(m=>'<button class="btn ghost" onclick="leagueDecidePage(\''+id+'\',\''+rid+'\',\''+m.user_id+'\')">'+(l.mode==='points'?'Vote for':'Eliminate')+' '+esc(m.display_name)+'</button>').join('')+'</div>':'')+
   (votes.length?'<div class="card"><h3>Open votes</h3>'+votes.map(v=>'<p>'+esc(mem.find(m=>m.user_id===v.voter_id)?.display_name||'Player')+' → '+esc(mem.find(m=>m.user_id===v.target_id)?.display_name||'Player')+'</p>').join('')+'</div>':'')+
   (canChoose&&maker?leagueMakerForm(rid,mem,maker.target_count):'')+
   (r.status==='scored'?leagueRoundOutcome(r,mem,l.mode):'')+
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
 try {await LAPI().call('decide',{p_round:round,p_target:target});await leagueOpen(id)}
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
