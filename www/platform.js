/* CLICQUE platform layer.
   Inside the Claude artifact viewer, window.claude already exists and this file does nothing.
   In the real app (Capacitor), it provides the same db / user / sample interface on top of
   Supabase (database + realtime + anonymous auth) and a Supabase Edge Function (Claude dialogue). */
(function(){
if(window.claude&&window.claude.use)return;
const C=window.CLICQUE_CONFIG||{};
let sbP=null;
let rememberAuth=localStorage.getItem('clique_remember_me')!=='no';
const authStorage={getItem:async k=>sessionStorage.getItem(k)||localStorage.getItem(k),setItem:async(k,v)=>{if(rememberAuth){localStorage.setItem(k,v);sessionStorage.removeItem(k)}else{sessionStorage.setItem(k,v);localStorage.removeItem(k)}},removeItem:async k=>{localStorage.removeItem(k);sessionStorage.removeItem(k)}};
function getSB(){if(sbP)return sbP;
const pending=(async()=>{try{
if(!window.supabase&&typeof window.__cliqueLoadSupabase==='function')await window.__cliqueLoadSupabase(2500);
if(!window.supabase||!C.SUPABASE_URL||/YOUR/.test(C.SUPABASE_URL))return null;
const sb=window.supabase.createClient(C.SUPABASE_URL,C.SUPABASE_ANON_KEY,{auth:{storage:authStorage,persistSession:true,autoRefreshToken:true,detectSessionInUrl:true}});
let s=(await sb.auth.getSession()).data.session;
if(!s){const r=await sb.auth.signInAnonymously();if(r.error)return null;s=r.data.session}
sb.__uid=s.user.id;return sb}catch(e){return null}})();
sbP=pending;pending.then(value=>{if(!value&&sbP===pending)sbP=null},()=>{if(sbP===pending)sbP=null});return pending}
const merge=(a,b)=>{const o={...a};for(const k in b){const x=b[k];o[k]=(x&&typeof x==='object'&&!Array.isArray(x)&&a&&a[k]&&typeof a[k]==='object'&&!Array.isArray(a[k]))?merge(a[k],x):x}return o};
const snapDoc=(id,data)=>Object.freeze({id,exists:data!==undefined&&data!==null,data:()=>(data===null?undefined:data),metadata:{fromCache:false,hasPendingWrites:false}});
const err=(code,message)=>({code,message});
const rid=()=>Math.random().toString(36).slice(2,10)+Date.now().toString(36);
function mkDb(sb){
const parentOf=p=>p.split('/').slice(0,-1).join('/'),idOf=p=>p.split('/').pop();
function docRef(path){return{id:idOf(path),path,
async get(){const{data,error}=await sb.from('docs').select('data').eq('path',path).maybeSingle();if(error)throw err('unavailable',error.message);return snapDoc(idOf(path),data?data.data:null)},
async create(d){const{error}=await sb.from('docs').insert({path,parent:parentOf(path),id:idOf(path),data:d});if(error)throw err('invalid_argument',error.message)},
async set(d){const{error}=await sb.from('docs').upsert({path,parent:parentOf(path),id:idOf(path),data:d});if(error)throw err('invalid_argument',error.message)},
async update(d){const s=await this.get();if(!s.exists)throw err('invalid_argument','document does not exist');await this.set(merge(s.data(),d))},
async delete(){const{error}=await sb.from('docs').delete().eq('path',path);if(error)throw err('unavailable',error.message)},
collection(sub){return colRef(path+'/'+sub)},
onSnapshot(next,error){let on=true;const emit=d=>{if(on)next(snapDoc(idOf(path),d))};
this.get().then(s=>emit(s.exists?s.data():null)).catch(e=>error&&error(e));
const ch=sb.channel('d:'+path+rid()).on('postgres_changes',{event:'*',schema:'public',table:'docs',filter:'path=eq.'+path},p=>{emit(p.eventType==='DELETE'?null:p.new.data)}).subscribe();
return()=>{on=false;sb.removeChannel(ch)}}}}
function colRef(path){
const q=(filters,ord,lim)=>({
where(f,op,v){if(op!=='=='&&op!=='===')throw err('invalid_argument','only == is supported');return q([...filters,[f,v]],ord,lim)},
orderBy(f,dir){return q(filters,[f,dir||'asc'],lim)},
limit(n){return q(filters,ord,n)},
async _fetch(){let r=sb.from('docs').select('id,data').eq('parent',path);filters.forEach(([f,v])=>{r=r.eq('data->>'+f,String(v))});if(ord)r=r.order('data->'+ord[0],{ascending:ord[1]!=='desc'});if(lim)r=r.limit(lim);const{data,error}=await r;if(error)throw err('unavailable',error.message);return data||[]},
onSnapshot(next,error){let on=true,map=new Map(),prev=new Map();
const match=d=>filters.every(([f,v])=>String(d[f])===String(v));
const view=()=>{let a=[...map.entries()].map(([id,d])=>({id,d}));if(ord)a.sort((x,y)=>(x.d[ord[0]]>y.d[ord[0]]?1:x.d[ord[0]]<y.d[ord[0]]?-1:0)*(ord[1]==='desc'?-1:1));if(lim)a=a.slice(0,lim);return a};
const emit=()=>{if(!on)return;const a=view(),cur=new Map(a.map(x=>[x.id,x.d])),ch=[];
a.forEach((x,i)=>{if(!prev.has(x.id))ch.push({type:'added',doc:snapDoc(x.id,x.d),oldIndex:-1,newIndex:i});else if(prev.get(x.id)!==x.d)ch.push({type:'modified',doc:snapDoc(x.id,x.d),oldIndex:i,newIndex:i})});
prev.forEach((d,id)=>{if(!cur.has(id))ch.push({type:'removed',doc:snapDoc(id,d),oldIndex:0,newIndex:-1})});
prev=cur;next({docs:a.map(x=>snapDoc(x.id,x.d)),size:a.length,empty:!a.length,docChanges:()=>ch,metadata:{fromCache:false,hasPendingWrites:false}})};
this._fetch().then(rows=>{rows.forEach(r=>map.set(r.id,r.data));emit()}).catch(e=>error&&error(e));
const chn=sb.channel('c:'+path+rid()).on('postgres_changes',{event:'*',schema:'public',table:'docs',filter:'parent=eq.'+path},p=>{if(p.eventType==='DELETE'){map.delete(p.old.id)}else{const r=p.new;if(match(r.data))map.set(r.id,r.data);else map.delete(r.id)}emit()}).subscribe();
return()=>{on=false;sb.removeChannel(chn)}}});
return{...q([],null,null),doc(id){return docRef(path+'/'+(id||rid()))},async add(d){const ref=docRef(path+'/'+rid());await ref.set(d);return ref},async get(){const rows=await q([],null,null)._fetch();return{docs:rows.map(r=>snapDoc(r.id,r.data)),size:rows.length,empty:!rows.length}}}}
return{doc:docRef,collection:colRef}}
function mkUser(sb){const id=sb.__uid;return{id:async()=>id,can:async()=>true,isOwner:async()=>false,canEdit:async()=>false,me:async()=>({id,name:''}),name:async()=>''}}
function mkSample(sb){
const sample=async(input)=>{const prompt=typeof input==='string'?input:input.map(m=>m.content).join('\n');
const r=await sb.functions.invoke('chat-ai',{body:{prompt}});
if(r.error){const st=r.error.context&&r.error.context.status;throw err(st===429?'rate_limited':st===401?'not_granted':'unavailable',String(r.error.message||''))}
return{text:(r.data&&r.data.text)||'',truncated:false}};
sample.json=async(input,o)=>{const r=await sample(input,o),m=r.text.match(/[\[{][\s\S]*[\]}]/);try{return JSON.parse(m?m[0]:r.text)}catch(e){throw{code:'invalid_json',message:'bad json',text:r.text}}};
return sample}
window.claude={use:async name=>{const sb=await getSB();if(!sb)return null;
if(name==='db')return mkDb(sb);if(name==='user')return mkUser(sb);if(name==='sample')return mkSample(sb);return null}};
// Private, room-scoped WebRTC signaling. Supabase RLS must verify room membership.
window.__clicqueVoice={open:async(code,onSignal)=>{const sb=await getSB();if(!sb)throw new Error('Clique voice services are not configured.');
const channel=sb.channel('clique-voice-'+String(code),{config:{private:true,broadcast:{self:false}}});
channel.on('broadcast',{event:'signal'},({payload})=>{try{onSignal&&onSignal(payload)}catch(e){}});
await new Promise((resolve,reject)=>{let done=false;const timer=setTimeout(()=>{if(!done){done=true;reject(new Error('Voice channel timed out. Apply supabase/voice-chat.sql, then retry.'))}},12000);
channel.subscribe(status=>{if(done)return;if(status==='SUBSCRIBED'){done=true;clearTimeout(timer);resolve()}else if(status==='CHANNEL_ERROR'||status==='TIMED_OUT'||status==='CLOSED'){done=true;clearTimeout(timer);reject(new Error('Could not join the protected voice channel. Apply supabase/voice-chat.sql and confirm you joined this room.'))}})});
return{send:payload=>channel.send({type:'broadcast',event:'signal',payload}),close:()=>sb.removeChannel(channel)}}};
window.__clicqueShim={mkDb,mkUser,mkSample,merge};
window.__clicqueSafety={
 submitReport:async({target,room,excerpt,reason,details=''})=>{const sb=await getSB();if(!sb)throw new Error('Clique server is not configured');const r=await sb.rpc('clique_submit_report',{p_target:target,p_room:room,p_excerpt:excerpt,p_reason:reason,p_details:details});if(r.error)throw new Error(r.error.message);return r.data},
 requestDeletion:async()=>{const sb=await getSB();if(!sb)throw new Error('Clique server is not configured');const r=await sb.rpc('clique_request_account_deletion');if(r.error)throw new Error(r.error.message);return r.data}
};
window.__clicqueAuth={
 state:async()=>{if(window.__cliqueAccountCheck)return window.__cliqueAccountCheck;const job=(async()=>{const sb=await getSB();if(!sb)throw new Error('Clique account services are not configured');const{data,error}=await sb.auth.getUser();if(error)throw error;const u=data.user;let ready=false,ageConfirmed=false,passwordSet=false;if(u&&!u.is_anonymous){const [r,a,p]=await Promise.all(['clique_is_verified_account','clique_is_age_confirmed','clique_is_password_set'].map(name=>Promise.resolve(sb.rpc(name)).catch(()=>({error:true}))));ready=!r.error&&r.data===true;ageConfirmed=!a.error&&a.data===true;passwordSet=!p.error&&p.data===true}return{user:u,anonymous:!!u?.is_anonymous,emailConfirmed:!!u?.email_confirmed_at&&!u?.is_anonymous,verified:!!u?.email_confirmed_at&&!u?.is_anonymous&&ready,email:u?.email||'',ageConfirmed,passwordSet}})();window.__cliqueAccountCheck=job;try{return await job}finally{if(window.__cliqueAccountCheck===job)window.__cliqueAccountCheck=null}},
 signUp:async({email})=>{const sb=await getSB();if(!sb)throw new Error('Clique account services are not configured');const{data,error}=await sb.auth.updateUser({email},{emailRedirectTo:location.origin+location.pathname+'?account=verified'});if(error)throw error;return data.user},
 setPassword:async password=>{const sb=await getSB();if(!sb)throw new Error('Clique account services are not configured');const{data,error}=await sb.auth.updateUser({password});if(error)throw error;const refreshed=await sb.auth.refreshSession();if(refreshed.error)throw refreshed.error;return refreshed.data.user||data.user},
 confirmAge:async()=>{const sb=await getSB();if(!sb)throw new Error('Clique account services are not configured');const{data,error}=await sb.rpc('clique_confirm_age');if(error)throw error;return data},
 signIn:async(email,password,remember)=>{rememberAuth=!!remember;localStorage.setItem('clique_remember_me',rememberAuth?'yes':'no');const sb=await getSB();if(!sb)throw new Error('Clique account services are not configured');const session=(await sb.auth.getSession()).data.session;if(session){const key='sb-'+(new URL(C.SUPABASE_URL)).hostname.split('.')[0]+'-auth-token';await authStorage.setItem(key,JSON.stringify(session))}const{data,error}=await sb.auth.signInWithPassword({email,password});if(error)throw error;return data.user},
 resend:async email=>{const sb=await getSB();if(!sb)throw new Error('Clique account services are not configured');const{error}=await sb.auth.resend({type:'email_change',email,options:{emailRedirectTo:location.origin+location.pathname+'?account=verified'}});if(error)throw error},
 resetPassword:async email=>{const sb=await getSB();if(!sb)throw new Error('Clique account services are not configured');const{error}=await sb.auth.resetPasswordForEmail(email,{redirectTo:location.origin+location.pathname+'?account=reset'});if(error)throw error},
 signOut:async()=>{const sb=await getSB();if(sb)await sb.auth.signOut({scope:'local'})},
 clearDevice:async()=>{const sb=await getSB();if(sb)await sb.auth.signOut({scope:'local'});const key='sb-'+(new URL(C.SUPABASE_URL)).hostname.split('.')[0]+'-auth-token';localStorage.removeItem(key);sessionStorage.removeItem(key);localStorage.removeItem('clique_remember_me')}
};
window.__clicqueAdmin={call:async body=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');
const r=await sb.functions.invoke('admin-config',{body});
if(r.error){let msg='';try{msg=(await r.error.context.json()).error}catch(e){}throw new Error(msg||String(r.error.message||'error'))}return r.data}};
window.__clicqueRooms={
list:async()=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc('clicque_room_list');if(r.error)throw err('unavailable',r.error.message);return r.data||[]},
preview:async code=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc('clicque_room_preview',{p_code:code});if(r.error)throw err('unavailable',r.error.message);return r.data||null},
call:async(action,code,details={})=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');
const names={join:'clicque_room_join',heartbeat:'clicque_room_heartbeat',leave:'clicque_room_leave',start:'clicque_room_start'};const fn=names[action];if(!fn)throw new Error('Unknown room action');
const args=action==='start'||action==='leave'?{p_code:code}:{p_code:code,p_name:details.name||'',p_emo:details.emo||'',p_codeword:details.code||''};
const r=await sb.rpc(fn,args);if(r.error)throw err('unavailable',r.error.message);return r.data}
};
window.__clicqueLeagues={
 pushRegister:async(token,platform)=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc('clique_push_register',{p_token:token,p_platform:platform});if(r.error)throw new Error(r.error.message)},
pushDisable:async token=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc('clique_push_disable',{p_token:token});if(r.error)throw new Error(r.error.message)},
emailPreference:async enabled=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc('clique_email_preference',{p_enabled:enabled??null});if(r.error)throw new Error(r.error.message);return r.data},

 uid:async()=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');return sb.__uid},
 wallet:async()=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc('clique_league_wallet');if(r.error)throw new Error(r.error.message);return r.data},
 accessList:async()=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc('clique_league_access_list');if(r.error)throw new Error(r.error.message);return r.data||[]},
 setAccess:async(email,enabled)=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc('clique_league_access_set',{p_email:email,p_enabled:enabled});if(r.error)throw new Error(r.error.message)},
 setSchedule:async(id,period,timezone)=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc('clique_league_schedule_set',{p_league:id,p_period:period,p_timezone:timezone});if(r.error)throw new Error(r.error.message)},
 list:async(scope='public')=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.rpc(scope==='public'?'clique_league_public_list':'clique_league_my_list');if(r.error)throw new Error(r.error.message);return r.data||[]},
 members:async(id)=>{const sb=await getSB();const r=await sb.rpc('clique_league_player_list',{p_league:id});if(r.error)throw new Error(r.error.message);return r.data||[]},
 openVotes:async(id)=>{const sb=await getSB();const r=await sb.rpc('clique_league_open_votes',{p_round:id});if(r.error)throw new Error(r.error.message);return r.data||[]},
 rules:async(id)=>{const sb=await getSB();const r=await sb.rpc('clique_league_round_rules',{p_league:id});if(r.error)throw new Error(r.error.message);return r.data||[]},
 makers:async(id)=>{const sb=await getSB();const r=await sb.rpc('clique_league_maker_status',{p_league:id});if(r.error)throw new Error(r.error.message);return r.data||[]},
 makerChoose:async(round,targets,delta)=>{const sb=await getSB();const r=await sb.rpc('clique_league_maker_choose',{p_round:round,p_targets:targets,p_delta:delta});if(r.error)throw new Error(r.error.message)},
 progress:async(id)=>{const sb=await getSB();const r=await sb.rpc('clique_league_round_progress',{p_league:id});if(r.error)throw new Error(r.error.message);return r.data||[]},
 rounds:async(id)=>{const sb=await getSB();const r=await sb.rpc('clique_league_round_list',{p_league:id});if(r.error)throw new Error(r.error.message);return r.data||[]},
 log:async(id)=>{const sb=await getSB();const r=await sb.rpc('clique_league_log_list',{p_league:id});if(r.error)throw new Error(r.error.message);return (r.data||[]).reverse()},
 chat:async(id)=>{const sb=await getSB();const r=await sb.rpc('clique_league_chat_list',{p_league:id});if(r.error)throw new Error(r.error.message);return (r.data||[]).reverse()},
 notices:async()=>{const sb=await getSB();const r=await sb.rpc('clique_league_notices');if(r.error)throw new Error(r.error.message);return r.data||[]},
 call:async(action,args={})=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const names={create:'clique_league_create',join:'clique_league_join',start:'clique_league_start',decide:'clique_league_decide',chat:'clique_league_chat_send',forfeit:'clique_league_forfeit',invite:'clique_league_invite',inviteAI:'clique_league_invite_ai',wallet:'clique_league_wallet'},r=await sb.rpc(names[action],args);if(r.error)throw new Error(r.error.message);return r.data},
 checkout:async(mode,credits=1)=>{const sb=await getSB();if(!sb)throw new Error('Server not configured');const r=await sb.functions.invoke('clique-checkout',{body:{mode,credits,return_url:location.href}});if(r.error){let message=r.error.message||'Checkout is not configured';try{const response=r.error.context?.clone?.();if(response){const detail=await response.json();message=detail.error||detail.message||message}}catch(e){}throw new Error(message)}if(!r.data?.url)throw new Error('Checkout did not return a payment link.');location.href=r.data.url}
};
window.__clicqueShim.diag=async()=>{const out=[],C2=window.CLICQUE_CONFIG||{};
out.push({ok:!!(C2.SUPABASE_URL&&!/YOUR/.test(C2.SUPABASE_URL)&&C2.SUPABASE_ANON_KEY&&!/YOUR/.test(C2.SUPABASE_ANON_KEY)),name:'config.js has your Supabase URL and key',hint:'Open www/config.js, paste the Project URL and anon key from Supabase (Project Settings, API), then upload the www folder again.'});
out.push({ok:!!window.supabase,name:'Supabase library loaded',hint:'The library did not load. Check the internet connection or run npm run vendor.'});
const sb=await getSB();out.push({ok:!!sb,name:'Connected and signed in',hint:'In Supabase turn on Authentication, Providers, Anonymous sign-ins, and check the URL and key in config.js.'});
if(sb)for(const fn of ['chat-ai','admin-config']){let ok=false;try{const x=await sb.functions.invoke(fn,{body:{}});const st=x.error&&x.error.context&&x.error.context.status;ok=!x.error||(typeof st==='number'&&st!==404)}catch(e){ok=false}
out.push({ok,name:'Function '+fn+' is deployed '+(fn==='chat-ai'?'(AI chat)':'(developer settings)'),hint:'Run: supabase functions deploy '+fn})}
return out};
})();

