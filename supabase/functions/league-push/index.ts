import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
const sb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
const env = (key: string) => Deno.env.get(key) || '';
const enc = (bytes: Uint8Array) => btoa(Array.from(bytes, b => String.fromCharCode(b)).join('')).replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'');
const json = (v: unknown) => enc(new TextEncoder().encode(JSON.stringify(v)));
const keyBytes = (pem: string) => Uint8Array.from(atob(pem.replace(/\\n/g,'\n').replace(/-----[^-]+-----|\s/g,'')), c => c.charCodeAt(0));
async function jwt(header: object, claims: object, pem: string, algorithm: 'RSA'|'EC') {
  const alg = algorithm === 'RSA' ? {name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'} : {name:'ECDSA',namedCurve:'P-256'};
  const key = await crypto.subtle.importKey('pkcs8',keyBytes(pem),alg,false,['sign']);
  const data = json(header)+'.'+json(claims);
  const signature = await crypto.subtle.sign(algorithm === 'RSA' ? 'RSASSA-PKCS1-v1_5' : {name:'ECDSA',hash:'SHA-256'},key,new TextEncoder().encode(data));
  return data+'.'+enc(new Uint8Array(signature));
}
async function googleToken() {
  const now = Math.floor(Date.now()/1000);
  const assertion = await jwt({alg:'RS256',typ:'JWT'},{iss:env('FCM_CLIENT_EMAIL'),scope:'https://www.googleapis.com/auth/firebase.messaging',aud:'https://oauth2.googleapis.com/token',iat:now,exp:now+3600},env('FCM_PRIVATE_KEY'),'RSA');
  const res = await fetch('https://oauth2.googleapis.com/token',{method:'POST',body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion})});
  if (!res.ok) throw Error('Google authorization failed');
  return (await res.json()).access_token as string;
}
const reply = (v: unknown, status=200) => Response.json(v,{status});
Deno.serve(async req => {
  if (req.method !== 'POST') return reply({error:'method'},405);
  const secret=env('LEAGUE_PUSH_WORKER_SECRET');
  if (!secret || req.headers.get('x-worker-secret')!==secret) return reply({error:'unauthorized'},401);
  if (env('LEAGUE_PUSH_ENABLED')!=='true') return reply({enabled:false});
  const {data:jobs,error}=await sb.rpc('clique_push_claim');
  if(error) return reply({error:'Queue unavailable'},500);
  let google='',apple='',sent=0,failed=0;
  for(const job of jobs||[]) {
    let result='retry';
    try {
      let response: Response;
      if(job.platform==='android') {
        google ||= await googleToken();
        response=await fetch('https://fcm.googleapis.com/v1/projects/'+encodeURIComponent(env('FCM_PROJECT_ID'))+'/messages:send',{
          method:'POST',headers:{Authorization:'Bearer '+google,'Content-Type':'application/json'},
          body:JSON.stringify({message:{token:job.token,notification:{title:'Clique league',body:job.body},data:{league_id:job.league_id}}})
        });
        if(response.status===404 && (await response.text()).includes('UNREGISTERED')) result='invalid';
      } else {
        apple ||= await jwt({alg:'ES256',kid:env('APNS_KEY_ID')},{iss:env('APNS_TEAM_ID'),iat:Math.floor(Date.now()/1000)},env('APNS_PRIVATE_KEY'),'EC');
        const host=env('APNS_SANDBOX')==='true'?'https://api.sandbox.push.apple.com':'https://api.push.apple.com';
        response=await fetch(host+'/3/device/'+encodeURIComponent(job.token),{method:'POST',headers:{
          authorization:'bearer '+apple,'apns-topic':env('APNS_BUNDLE_ID'),'apns-push-type':'alert','content-type':'application/json'},
          body:JSON.stringify({aps:{alert:{title:'Clique league',body:job.body},sound:'default'},league_id:job.league_id})});
        if(response.status===410) result='invalid';
      }
      if(response.ok) result='sent';
    } catch { /* Retry without logging device tokens or credentials. */ }
    const finish=await sb.rpc('clique_push_finish',{p_job:job.job_id,p_device:job.device_id,p_result:result});
    if(finish.error) return reply({error:'Could not record delivery',sent,failed},500);
    if(result==='sent') sent++; else failed++;
  }
  return reply({sent,failed});
});
