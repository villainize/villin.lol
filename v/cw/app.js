const source = { genshin: { name: 'Genshin Impact', color: 'genshin' }, wuwa: { name: 'Wuthering Waves', color: 'wuwa' } };
let currentGame = 'genshin';
let allData = {};
const $ = selector => document.querySelector(selector);
const esc = value => String(value ?? '').replace(/[&<>"']/g, char => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[char]));

function formatDate(value) {
  if (!value) return 'No update recorded yet';
  return `Updated ${new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(value))}`;
}
function formatShortDate(value) {
  if (!value) return 'Not available';
  return new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(value));
}
function renderList(target, codes, expired = false) {
  target.innerHTML = codes.length ? codes.map(code => `<div class="code-row"><code>${esc(code)}</code>${expired ? '' : `<button class="copy" data-code="${esc(code)}">Copy</button>`}</div>`).join('') : '<div class="empty">No codes in this list right now.</div>';
}
function render() {
  const data = allData[currentGame] || { active: [], expired: [], updatedAt: null, error: null };
  document.body.dataset.game = currentGame;
  $('#activeCount').textContent = data.active.length;
  $('#expiredCount').textContent = data.expired.length;
  renderList($('#activeList'), data.active);
  renderList($('#expiredList'), data.expired, true);
  $('#updatedLabel').textContent = formatDate(data.updatedAt);
  $('#checkedText').textContent = formatDate(data.updatedAt);
  $('#statusText').textContent = data.error ? 'Game8 update had an issue' : `${source[currentGame].name} codes are up to date`;
  $('.status-dot').classList.toggle('error', Boolean(data.error));
  $('#genshinUpdated').textContent = formatShortDate(allData.genshin?.updatedAt);
  $('#wuwaUpdated').textContent = formatShortDate(allData.wuwa?.updatedAt);
  const refreshTimes = [allData.genshin?.updatedAt, allData.wuwa?.updatedAt].filter(Boolean).map(value => new Date(value).getTime());
  $('#refreshStatus').textContent = refreshTimes.length ? `Last refreshed ${formatShortDate(new Date(Math.min(...refreshTimes)).toISOString())}` : 'No refresh recorded yet';
  $$('.game-tab').forEach(button => button.classList.toggle('active', button.dataset.game === currentGame));
}
function $$(selector) { return [...document.querySelectorAll(selector)]; }
async function load() {
  try { const response = await fetch('./data.json', { cache: 'no-store' }); allData = await response.json(); render(); }
  catch { $('#statusText').textContent = 'Could not load code data'; $('.status-dot').classList.add('error'); }
}
$$('.game-tab').forEach(button => button.addEventListener('click', () => { currentGame = button.dataset.game; render(); }));
$('#activeList').addEventListener('click', event => { const button = event.target.closest('[data-code]'); if (!button) return; navigator.clipboard?.writeText(button.dataset.code); button.textContent = 'Copied'; setTimeout(() => { button.textContent = 'Copy'; }, 1200); });
load();
setInterval(load, 15 * 60 * 1000);
