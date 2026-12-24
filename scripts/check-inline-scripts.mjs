import { readFile } from 'node:fs/promises';

const html = await readFile('www/index.html', 'utf8');
let count = 0;
for (const match of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
  if (/\bsrc\s*=/.test(match[1])) continue;
  new Function(match[2]);
  count++;
}
if (!count) throw new Error('No inline app script was found.');
console.log(`Inline JavaScript syntax passed (${count} script).`);

