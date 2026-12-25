// Invoke from a server-side scheduler with X-Worker-Secret.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

const sb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
const reply = (data: unknown, status = 200) => Response.json(data, { status });
const encode = (s: string) => {
  const bytes = new TextEncoder().encode(s);
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
};
const equal = (a: string, b: string) => {
  let diff = a.length ^ b.length;
  for (let i = 0; i < Math.max(a.length, b.length); i++) diff |= (a.charCodeAt(i) || 0) ^ (b.charCodeAt(i) || 0);
  return diff === 0;
};
Deno.serve(async (req) => {
  if (req.method !== 'POST') return reply({ error: 'method' }, 405);
  const secret = Deno.env.get('LEAGUE_EMAIL_WORKER_SECRET') || '';
  if (!secret || !equal(req.headers.get('x-worker-secret') || '', secret)) return reply({ error: 'unauthorized' }, 401);
  if (Deno.env.get('LEAGUE_EMAIL_ENABLED') !== 'true') return reply({ enabled: false });
  const { data: savedRefresh, error: vaultError } = await sb.rpc('clique_get_gmail_refresh');
  const client = Deno.env.get('GOOGLE_CLIENT_ID'), key = Deno.env.get('GOOGLE_CLIENT_SECRET'), refresh = savedRefresh || Deno.env.get('GOOGLE_REFRESH_TOKEN');
  if (vaultError) return reply({ error: 'Gmail vault unavailable' }, 503);
  if (!client || !key || !refresh) return reply({ error: 'Gmail OAuth not configured' }, 503);
  const tokenRes = await fetch('https://oauth2.googleapis.com/token', { method: 'POST', body: new URLSearchParams({ client_id: client, client_secret: key, refresh_token: refresh, grant_type: 'refresh_token' }) });
  if (!tokenRes.ok) return reply({ error: 'Gmail authorization failed' }, 502);
  const { access_token } = await tokenRes.json();
  const profile = await fetch('https://openidconnect.googleapis.com/v1/userinfo', { headers: { Authorization: `Bearer ${access_token}` } });
  if (!profile.ok) return reply({ error: 'Gmail identity unavailable' }, 502);
  const identity = await profile.json();
  if (!identity.email_verified || identity.email?.toLowerCase() !== 'archangelproductions0@gmail.com') return reply({ error: 'Unexpected Gmail account' }, 403);
  const { data: jobs, error } = await sb.rpc('clique_email_claim');
  if (error) return reply({ error: 'Queue unavailable' }, 500);
  let sent = 0, failed = 0;
  for (const job of jobs || []) {
    let ok = false;
    try {
      const recipient = String(job.recipient || '');
      if (!/^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/.test(recipient)) throw new Error('Invalid recipient');
      const body = String(job.body).replace(/[\r\n]+/g, ' ').slice(0, 1000);
      const subject = body.startsWith('One hour left') ? 'Clique - one hour left to vote'
        : body.startsWith('Ten minutes left') ? 'Clique - ten minutes left to vote'
        : body.startsWith('Rankings are updated') ? 'Clique - league rankings updated'
        : body.includes('is now open') ? 'Clique - your round is open' : 'Clique league update';
      const raw = encode(['From: Clique <archangelproductions0@gmail.com>', `To: ${recipient}`, `Subject: ${subject}`, 'Content-Type: text/plain; charset=UTF-8', '', body, '', 'Open Clique to view your league and change email preferences.', 'https://pokemoneur.github.io/Clicque-/'].join('\r\n'));
      const res = await fetch('https://gmail.googleapis.com/gmail/v1/users/me/messages/send', { method: 'POST', headers: { Authorization: `Bearer ${access_token}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ raw }) });
      ok = res.ok;
    } catch { /* Retry without recording recipient or credentials in logs. */ }
    const finished = await sb.rpc('clique_email_finish', { p_id: job.notification_id, p_success: ok });
    if (ok) sent++; else failed++;
    if (finished.error) return reply({ error: 'Could not record delivery', sent, failed }, 500);
  }
  return reply({ sent, failed });
});
