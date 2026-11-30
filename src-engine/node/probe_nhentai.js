// nhentai 源专项探测：探索页 / 搜索 / 详情 / 取图地址 / 排行榜，全链路走一遍。
// 用法：SRC_PROXY=http://127.0.0.1:7897 node node/probe_nhentai.js
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const host = require('./host_node');

const BUNDLE = fs.readFileSync(path.join(__dirname, '..', 'bundle.js'), 'utf8');
const ROUTES = fs.readFileSync(path.join(__dirname, '..', 'routes.json'), 'utf8');

const waiters = {};
function emit(o) {
  if (o.id === 'route_state') return;
  const w = waiters[o.id];
  if (w) { delete waiters[o.id]; w(o); }
}

const ctx = (() => {
  const sandbox = {
    __hostRaw: host.__hostRaw,
    prompt: (kind, payload) => {
      if (kind === '__event__') { emit(JSON.parse(payload)); return ''; }
      if (kind === '__host__') return host.__hostRaw(payload);
      return '';
    },
    console: { log() { }, error() { }, warn() { } },
    TextDecoder, TextEncoder, URL, URLSearchParams,
    setTimeout: (fn, t) => setTimeout(fn, Math.min(t || 0, 5)),
    clearTimeout, setInterval: () => 0, clearInterval: () => { },
    atob: s => Buffer.from(s, 'base64').toString('binary'),
    btoa: s => Buffer.from(s, 'binary').toString('base64'),
  };
  sandbox.globalThis = sandbox;
  const c = vm.createContext(sandbox);
  vm.runInContext(BUNDLE, c, { filename: 'bundle.js' });
  return c;
})();

function call(name, args) {
  host.setSourceKey('nhentai');
  const js = `SourceEngine.${name}(${(args || []).map(a => JSON.stringify(a)).join(',')})`;
  const id = vm.runInContext(js, ctx);
  return new Promise(res => {
    waiters[id] = res;
    setTimeout(() => { if (waiters[id]) { delete waiters[id]; res({ ok: false, error: 'timeout' }); } }, 60000);
  });
}

function brief(r, n = 3) {
  if (!r || r.error) return r;
  const comics = r.comics || [];
  return comics.slice(0, n).map(c => `${c.id} | ${(c.title || '').slice(0, 44)} | ${c.cover ? 'cover✓' : 'cover✗'} | ${c.subTitle}`);
}

async function main() {
  host.initRoute();
  vm.runInContext('SourceEngine.init(' + JSON.stringify(ROUTES) + ', null)', ctx);
  vm.runInContext('SourceEngine.boot()', ctx);

  console.log('== 源列表 ==');
  const srcs = vm.runInContext('SourceEngine.sources()', ctx);
  const nh = srcs.find(s => s.key === 'nhentai');
  console.log(' ', nh ? nh.name + ' / ' + nh.key + ' / 可网页登录=' + nh.canWebLogin : '未找到');

  console.log('== 探索页 ==');
  const ex = await call('explore', ['nhentai', 0]);
  if (!ex.ok) { console.log('  失败:', ex.error); }
  else {
    const sections = (ex.data || {}).sections || [];
    for (const s of sections) {
      console.log(`  [${s.title}] ${s.comics.length} 本`);
      for (const line of brief({ comics: s.comics }, 2)) console.log('    ', line);
    }
  }

  console.log('== 搜索（中文语言 + 周榜排序） ==');
  const se = await call('search', ['nhentai', '', JSON.stringify(['pweek-周榜', 'chinese']), 1]);
  if (!se.ok) console.log('  失败: ' + se.error);
  else { console.log('  maxPage=' + (se.data || {}).maxPage); for (const line of brief(se.data)) console.log('   ', line); }

  console.log('== 详情（拿探索页第一本） ==');
  const ex2 = await call('explore', ['nhentai', 0]);
  const first = (ex2.data || {}).sections?.[0]?.comics?.[0];
  if (!first) { console.log('  探索页没有内容，跳过详情'); return; }
  const id = first.id;
  const de = await call('detail', ['nhentai', id]);
  if (!de.ok) { console.log('  失败:', de.error); return; }
  const d = de.data || {};
  console.log(`  标题: ${(d.title || '').slice(0, 60)}`);
  console.log(`  封面: ${d.cover ? d.cover.slice(0, 60) : '✗'}`);
  console.log(`  标签组: ${Object.keys(d.tags || {}).join(', ')}`);
  const groups = d.groups || [];
  const epId = groups[0]?.items?.[0]?.id;
  console.log(`  章节: ${groups.length} 组, 首章 id=${epId}`);

  console.log('== 取图 ==');
  const pg = await call('pages', ['nhentai', id, epId]);
  if (!pg.ok) { console.log('  pages 失败:', pg.error); return; }
  const pdata = pg.data || {};
  const total = pdata.lazy ? pdata.count : (pdata.images || []).length;
  console.log(`  共 ${total} 页 (lazy=${!!pg.lazy})`);
  const firstImg = pdata.lazy
    ? (await call('pageImage', ['nhentai', id, epId, 0]))
    : { url: (pdata.images || [])[0] };
  console.log('  第 1 页:', JSON.stringify(firstImg).slice(0, 220));

  console.log('== 排行榜（日榜） ==');
  const rk = await call('rank', ['nhentai', 'ptoday', 1]);
  if (!rk.ok) console.log('  失败: ' + rk.error);
  else { console.log('  maxPage=' + (rk.data || {}).maxPage); for (const line of brief(rk.data, 2)) console.log('   ', line); }

  console.log('== 分类（语言:中文 + 总人气） ==');
  const ct = await call('invoke', ['nhentai', 'categoryComics.load', JSON.stringify(['nhentai', 'language:chinese', ['date-最新'], 1])]);
  if (!ct.ok) console.log('  分类失败: ' + ct.error);
  else console.log('  分类 maxPage=' + ((ct.data || {}).maxPage || (ct.data || {}).value?.maxPage));

  console.log('DONE');
}

main().then(() => process.exit(0)).catch(e => { console.error('FATAL', e); process.exit(1); });
