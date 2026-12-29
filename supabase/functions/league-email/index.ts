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
      const kind = body.startsWith('One hour left') ? 'hour'
        : body.startsWith('Ten minutes left') ? 'minutes'
        : body.startsWith('Rankings are updated') ? 'rankings'
        : body.includes('is now open') ? 'open' : 'update';
      const copy = {
        hour: ['One hour left', 'Your voting window closes in one hour. Make your choice before time runs out.', 'Cast your vote'],
        minutes: ['10 minutes left', 'Your voting window closes in 10 minutes. Head to your league to vote.', 'Cast your vote'],
        rankings: ['The rankings are ready', 'The latest results are in. See where everyone stands.', 'View standings'],
        open: ['Your round is open', body, 'Go to your league'],
        update: ['League update', body, 'View your league']
      }[kind];
      const subject = 'Clique | ' + copy[0];
      const escapeHtml = (s: string) => s.replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c] || c));
      const url = 'https://pokemoneur.github.io/Clicque-/';
      const html = `<!doctype html><html><body style="margin:0;background:#f1f0fa;font-family:Arial,Helvetica,sans-serif;color:#191831">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding:28px 12px">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border:1px solid #dedcf0;border-radius:18px">
      <tr><td style="background:#39256b;color:#ffffff;padding:24px 28px;border-radius:18px 18px 0 0">
      <span style="font-size:25px;font-weight:bold;letter-spacing:3px">CLIQUE</span><br>
      <span style="font-size:12px;color:#e3ddff;letter-spacing:2px">LEAGUE NOTIFICATIONS</span></td></tr>
      <tr><td style="padding:28px"><p style="margin:0 0 8px;color:#6842bd;font-size:12px;font-weight:bold;letter-spacing:2px">LEAGUE UPDATE</p>
      <h1 style="font-size:28px;line-height:1.2;margin:0 0 14px;color:#191831">${escapeHtml(copy[0])}</h1>
      <p style="font-size:16px;line-height:1.6;margin:0 0 24px;color:#42405a">${escapeHtml(copy[1])}</p>
      <table role="presentation" cellpadding="0" cellspacing="0"><tr><td bgcolor="#653de3" style="border-radius:10px">
      <a href="${url}" style="display:inline-block;padding:15px 24px;color:#ffffff;text-decoration:none;font-weight:bold;font-size:16px">${escapeHtml(copy[2])}</a></td></tr></table>
      <p style="font-size:13px;line-height:1.5;color:#686579;margin:22px 0 0">If the button doesn’t open, visit <a href="${url}" style="color:#5733bc">Clique</a>.</p></td></tr>
      <tr><td style="padding:18px 28px;border-top:1px solid #e5e3ef;color:#686579;font-size:12px;line-height:1.6">You received this because league email reminders are enabled. Manage them in Clique under Settings.</td></tr>
      </table></td></tr></table></body></html>`;
      const boundary = 'clique_alternative_v1';
      const plain = [copy[0], '', copy[1], '', url, '', 'Manage email reminders in Clique Settings.'].join('\r\n');
      const raw = encode([
        'From: Clique <archangelproductions0@gmail.com>', `To: ${recipient}`, `Subject: ${subject}`,
        'MIME-Version: 1.0', `Content-Type: multipart/alternative; boundary="${boundary}"`, '',
        '--' + boundary, 'Content-Type: text/plain; charset=UTF-8', 'Content-Transfer-Encoding: 8bit', '', plain,
        '--' + boundary, 'Content-Type: text/html; charset=UTF-8', 'Content-Transfer-Encoding: 8bit', '', html,
        '--' + boundary + '--', ''
      ].join('\r\n'));
      const res = await fetch('https://gmail.googleapis.com/gmail/v1/users/me/messages/send', { method: 'POST', headers: { Authorization: `Bearer ${access_token}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ raw }) });
      ok = res.ok;
    } catch { /* Retry without recording recipient or credentials in logs. */ }
    const finished = await sb.rpc('clique_email_finish', { p_id: job.notification_id, p_success: ok });
    if (ok) sent++; else failed++;
    if (finished.error) return reply({ error: 'Could not record delivery', sent, failed }, 500);
  }
  return reply({ sent, failed });
});
