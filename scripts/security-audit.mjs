import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';

const failures = [];
const sourceFiles = [];
const textExtensions = new Set(['.js', '.mjs', '.ts', '.html', '.json', '.sql', '.toml', '.md', '.yml', '.yaml', '.env']);
const secretPatterns = [
  ['Stripe secret key', /\bsk_(?:live|test)_[A-Za-z0-9]{24,}\b/g],
  ['OpenAI secret key', /\bsk-(?:proj|live|test)-[A-Za-z0-9_-]{24,}\b/g],
  ['Anthropic secret key', /\bsk-ant-[A-Za-z0-9_-]{24,}\b/g],
  ['GitHub token', /\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,})\b/g],
  ['AWS access key', /\bAKIA[0-9A-Z]{16}\b/g],
  ['Google API key', /\bAIza[0-9A-Za-z_-]{35}\b/g],
  ['private key', /-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/g],
];

async function walk(dir) {
  for (const entry of await readdir(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      if (!['node_modules', '.git', 'browser-upload'].includes(entry.name)) await walk(full);
    } else if (textExtensions.has(path.extname(entry.name).toLowerCase())) {
      sourceFiles.push(full);
    }
  }
}
for (const root of ['www', 'supabase', 'scripts', '.github']) {
  try { await walk(root); } catch (error) { if (error.code !== 'ENOENT') throw error; }
}

for (const file of sourceFiles) {
  const contents = await readFile(file, 'utf8');
  for (const [label, pattern] of secretPatterns) {
    pattern.lastIndex = 0;
    if (pattern.test(contents)) failures.push(`${label} pattern found in ${file}`);
  }
  const jwtPattern = /\beyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b/g;
  for (const match of contents.matchAll(jwtPattern)) {
    try {
      const payload = JSON.parse(Buffer.from(match[0].split('.')[1], 'base64url').toString('utf8'));
      if (payload.role !== 'anon') failures.push(`Non-public Supabase/JWT credential found in ${file}`);
    } catch { failures.push(`Unrecognized JWT-shaped value found in ${file}`); }
  }
}

const read = (file) => readFile(file, 'utf8');
const [admin, chat, checkout, schema, roomSecurity] = await Promise.all([
  read('supabase/functions/admin-config/index.ts'),
  read('supabase/functions/chat-ai/index.ts'),
  read('supabase/functions/clique-checkout/index.ts'),
  read('supabase/schema.sql'),
  read('supabase/room-security.sql'),
]);
if (!admin.includes('charlesniagnebiz@gmail.com') || !admin.includes('Deno.env.get("DEV_PASSCODE")') || !admin.includes('safeEqual')) failures.push('Developer endpoint is missing an owner, server-passcode, or constant-time comparison guard');
if (!chat.includes('sb.auth.getUser(token)')) failures.push('AI chat endpoint does not verify the caller session');
if (!/PAYMENTS_ENABLED\s*=\s*false/.test(checkout)) failures.push('League checkout is not explicitly paused');
if (/create policy\s+"docs read"[\s\S]{0,180}?using\s*\(\s*true\s*\)/i.test(schema)) failures.push('Base schema still grants blanket reads of room documents');
if (!roomSecurity.includes('clicque_room_is_member') || !roomSecurity.includes('clicque_room_preview')) failures.push('Room member access policy or safe preview RPC is missing');

if (failures.length) {
  for (const failure of failures) console.error(`SECURITY CHECK FAILED: ${failure}`);
  process.exitCode = 1;
} else {
  console.log(`Security checks passed. Scanned ${sourceFiles.length} source files; no embedded server credentials found.`);
}

