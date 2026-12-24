import { mkdir, writeFile } from 'node:fs/promises';
import { dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const games = {
  genshin: { url: 'https://game8.co/games/Genshin-Impact/archives/304759' },
  wuwa: { url: 'https://game8.co/games/Wuthering-Waves/archives/453149' }
};
const output = fileURLToPath(new URL('../data.json', import.meta.url));

function decode(value) {
  return String(value || '').replace(/&nbsp;/gi, ' ').replace(/&amp;/gi, '&').replace(/&quot;/gi, '"').replace(/&#39;|&apos;/gi, "'").replace(/&#(\d+);/g, (_, n) => String.fromCharCode(Number(n))).replace(/&#x([\da-f]+);/gi, (_, n) => String.fromCharCode(parseInt(n, 16)));
}
function clean(value) { return decode(String(value || '').replace(/<[^>]+>/g, ' ')).replace(/\s+/g, ' ').trim(); }
function parseCodes(html) {
  const activeStart = html.search(/<h2[^>]*>\s*.*?(?:Active|Redeemable).*?Codes/i);
  const pastStart = html.search(/<h2[^>]*>\s*(?:List of )?Past (?:Redeem|Promo).*?Codes|<h2[^>]*>\s*Expired .*?Codes/i);
  const activeHtml = activeStart >= 0 ? html.slice(activeStart, pastStart > activeStart ? pastStart : undefined) : html;
  const pastHtml = pastStart >= 0 ? html.slice(pastStart) : '';
  const active = [...activeHtml.matchAll(/<input[^>]+class=['"][^'"]*clipboard[^'"]*['"][^>]+value=['"]([^'"]+)['"]/gi)].map(match => clean(match[1]).toUpperCase());
  const expired = [];
  for (const row of pastHtml.matchAll(/<tr[^>]*>([\s\S]*?)<\/tr>/gi)) {
    const bold = row[1].match(/<b[^>]*>([\s\S]*?)<\/b>/i);
    const span = row[1].match(/<span[^>]*>([\s\S]*?)<\/span>/i);
    const code = clean(bold?.[1] || span?.[1]).toUpperCase();
    if (code && /^[A-Z0-9][A-Z0-9_-]{2,}$/.test(code) && !expired.includes(code)) expired.push(code);
  }
  return { active: [...new Set(active)], expired };
}
async function updateGame(config) {
  try {
    const response = await fetch(config.url, { headers: { 'User-Agent': 'villin-lol-code-watch/1.0' } });
    if (!response.ok) throw new Error(`Game8 returned ${response.status}`);
    return { ...parseCodes(await response.text()), updatedAt: new Date().toISOString(), source: config.url, error: null };
  } catch (error) {
    return { active: [], expired: [], updatedAt: new Date().toISOString(), source: config.url, error: error.message };
  }
}
const data = {};
for (const [name, config] of Object.entries(games)) data[name] = await updateGame(config);
await mkdir(dirname(output), { recursive: true });
await writeFile(output, JSON.stringify(data, null, 2) + '\n', 'utf8');
for (const [name, value] of Object.entries(data)) console.log(`${name}: ${value.active.length} active, ${value.expired.length} expired${value.error ? ` (${value.error})` : ''}`);
