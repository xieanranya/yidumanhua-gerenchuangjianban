// 收藏错误翻译回归（1.9.95）：
//   ① 站点返回 "error xxx" 这类非 JSON 文本时，JSC 的 JSON.parse 抛
//      「JSON Parse error: Unexpected identifier "error"」——旧版 run() 原样透传，
//      详情页顶栏就是一行红色英文，用户看不懂；
//      新版必须翻译成中文指导话术（归类 badjson）。
//   ② 源自己写的中文错误（如「nhentai 返回了非 JSON 数据」）必须原样保留，不被覆盖。
//   ③ sources() 必须带 canFavorites 字段（「我的」收藏管理页靠它过滤支持收藏的源）。
// 断言方式：旧行为必须失败、新行为必须成功。
// 用法：node test_favorite_errmsg.js
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const { makeHost } = require('./host_android_sim');

const BUNDLE = fs.readFileSync(path.join(__dirname, '..', 'bundle.js'), 'utf8');
const ROUTES = fs.readFileSync(path.join(__dirname, '..', 'routes.json'), 'utf8');

function boot() {
  const host = makeHost({ convertMode: 'new', cookieSet: true, http: () => ({ status: 200, headers: {}, body: '{}' }) });
  const waiters = {};
  const sandbox = {
    __hostRaw: host.__hostRaw,
    prompt: (kind, payload) => {
      if (kind === '__event__') {
        const o = JSON.parse(payload);
        if (o.id !== 'route_state' && waiters[o.id]) { waiters[o.id](o); delete waiters[o.id]; }
        return '';
      }
      if (kind === '__host__') return host.__hostRaw(payload);
      return '';
    },
    console: { log: () => { }, error: () => { }, warn: () => { } },
    TextDecoder, TextEncoder, URL, URLSearchParams,
    setTimeout: (fn, t) => setTimeout(fn, Math.min(t || 0, 5)),
    clearTimeout, setInterval: () => 0, clearInterval: () => { },
    atob: s => Buffer.from(s, 'base64').toString('binary'),
    btoa: s => Buffer.from(s, 'binary').toString('base64'),
  };
  sandbox.globalThis = sandbox;
  const ctx = vm.createContext(sandbox);
  vm.runInContext(BUNDLE, ctx, { filename: 'bundle.js' });
  vm.runInContext('SourceEngine.init(' + JSON.stringify(ROUTES) + ', null)', ctx);
  vm.runInContext('SourceEngine.setEventSink(function(o){ prompt("__event__", JSON.stringify(o)); })', ctx);
  vm.runInContext('SourceEngine.boot()', ctx);
  return {
    ctx,
    call(name, args) {
      const id = vm.runInContext(`SourceEngine.${name}(${args.map(a => JSON.stringify(a)).join(',')})`, ctx);
      return new Promise(res => {
        waiters[id] = res;
        setTimeout(() => res({ ok: false, error: '超时' }), 8000);
      });
    },
  };
}

// 三个假源（register 只认代码里第一个 ComicSource 子类，必须分开注册）：
// ErrSrc 抛 JSC 原生英文解析错误；CnSrc 抛源自己写的中文错误；NoFavSrc 没有 favorites。
const FAKE_ERR = `
class ErrSrc extends ComicSource {
  name = '错误源'; key = 'errsrc'; version = '1.0.0';
  favorites = {
    loadComics: async () => [ { id: '1', title: 'x' } ],
    addOrDelFavorite: async () => {
      throw new SyntaxError('JSON Parse error: Unexpected identifier "error"');
    },
  };
  comic = {};
}
true;
`;
const FAKE_CN = `
class CnSrc extends ComicSource {
  name = '中文源'; key = 'cnsrc'; version = '1.0.0';
  favorites = {
    loadComics: async () => { throw new Error('nhentai 返回了非 JSON 数据'); },
    addOrDelFavorite: async () => true,
  };
  comic = {};
}
true;
`;
const FAKE_NOFAV = `
class NoFavSrc extends ComicSource {
  name = '无收藏源'; key = 'nofavsrc'; version = '1.0.0';
  comic = {};
}
true;
`;

let pass = 0, fail = 0;
function check(name, cond, detail) {
  if (cond) { console.log('  ✓ ' + name); pass++; }
  else { console.log('  ✗ ' + name + (detail ? '\n      ' + detail : '')); fail++; }
}

(async () => {
  const e = boot();
  vm.runInContext(`SourceEngine.register('errsrc', ${JSON.stringify(FAKE_ERR)})`, e.ctx);
  vm.runInContext(`SourceEngine.register('cnsrc', ${JSON.stringify(FAKE_CN)})`, e.ctx);
  vm.runInContext(`SourceEngine.register('nofavsrc', ${JSON.stringify(FAKE_NOFAV)})`, e.ctx);

  console.log('[1] 收藏抛 JSC 原生 JSON 解析错误 → run() 收口翻译');
  const r1 = await e.call('addFavorite', ['errsrc', '123', true]);
  console.log('    error =', r1.error, '| code =', r1.code);
  check('英文解析错误被翻译成中文', r1.ok === false && /站点返回了异常数据/.test(r1.error || ''), JSON.stringify(r1).slice(0, 200));
  check('界面不再出现英文原文', !/JSON Parse error/.test(r1.error || ''));
  check('归类为 badjson', r1.code === 'badjson');

  console.log('[2] 源自己写的中文错误原样保留');
  const r2 = await e.call('favorites', ['cnsrc', 1]);
  console.log('    error =', r2.error);
  check('中文错误不被覆盖', r2.ok === false && /nhentai 返回了非 JSON 数据/.test(r2.error || ''), JSON.stringify(r2).slice(0, 200));

  console.log('[3] sources() 带 canFavorites（收藏管理页过滤用）');
  const srcs = vm.runInContext('SourceEngine.sources()', e.ctx);
  const byKey = {};
  for (const s of srcs) byKey[s.key] = s;
  check('有 favorites.loadComics 的源 canFavorites = true', byKey.errsrc && byKey.errsrc.canFavorites === true && byKey.cnsrc && byKey.cnsrc.canFavorites === true);
  check('没有 favorites 的源 canFavorites = false', byKey.nofavsrc && byKey.nofavsrc.canFavorites === false);

  console.log('[4] account() 带 canFavorites（账号页收藏入口判断，1.9.93 起一直漏传）');
  const acc = await e.call('account', ['errsrc']);
  check('account() canFavorites = true', (acc.data && acc.data.canFavorites === true), JSON.stringify(acc).slice(0, 200));

  console.log(`结果：通过 ${pass}，失败 ${fail}`);
  process.exit(fail ? 1 : 0);
})();
