// nhentai 网页登录「会话 Cookie」模式回归（1.9.97）：
//   站点 2026-12 改版（SvelteKit）后，登录态改为服务端会话 Cookie（HttpOnly、
//   名字不再是 access_token——网页前端自己也不用 Authorization 头，纯 Cookie 会话）。
//   旧逻辑 onLoginSuccess 硬性找 access_token → 用户在网页里明明登录成功，
//   点「已完成」仍报「没有拿到登录令牌」。
// 新逻辑：jar 里有「非 Cloudflare 杂项」Cookie 即算登录成功；请求靠 jar 自动带
//   Cookie（宿主 http 桥本来就带），有 access_token 时才加 Authorization 头（双模式兼容）。
// 断言：
//   ① jar 只有 sessionid/csrftoken → loginWithCookieString 成功、__logged 写入
//   ② 收藏请求自动带会话 Cookie、且没有 Authorization 头（会话模式）
//   ③ jar 只有 cf_clearance/__cf_bm（杂项）→ 仍然报「没有拿到登录令牌」（守旧错误提示）
//   ④ jar 有 access_token → 请求带 Authorization: User <token>（旧模式不受影响）
// 用法：node test_nh_weblogin.js
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const { makeHost } = require('./host_android_sim');

const BUNDLE = fs.readFileSync(path.join(__dirname, '..', 'bundle.js'), 'utf8');
const ROUTES = fs.readFileSync(path.join(__dirname, '..', 'routes.json'), 'utf8');

const seenRequests = [];

function boot(jarSeed) {
  const httpMock = (msg) => {
    seenRequests.push({ url: msg.url, headers: msg.headers || {} });
    if (/\/favorites/.test(msg.url)) {
      return { status: 200, headers: {}, body: JSON.stringify({ result: [], num_pages: 1 }) };
    }
    return { status: 200, headers: {}, body: '{}' };
  };
  const host = makeHost({ convertMode: 'new', cookieSet: true, http: httpMock });
  for (const [hostKey, cookies] of Object.entries(jarSeed)) host.jar[hostKey] = cookies;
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
    hostKV: host.kv,
    call(name, args) {
      const id = vm.runInContext(`SourceEngine.${name}(${args.map(a => JSON.stringify(a)).join(',')})`, ctx);
      return new Promise(res => {
        waiters[id] = res;
        setTimeout(() => res({ ok: false, error: '超时' }), 8000);
      });
    },
  };
}

let pass = 0, fail = 0;
function check(name, cond, detail) {
  if (cond) { console.log('  ✓ ' + name); pass++; }
  else { console.log('  ✗ ' + name + (detail ? '\n      ' + detail : '')); fail++; }
}

(async () => {
  console.log('[1] 会话 Cookie 模式：jar 只有 sessionid/csrftoken（无 access_token）→ 登录成功');
  const e1 = boot({ 'nhentai.net': [{ name: 'sessionid', value: 'sess-abc' }, { name: 'csrftoken', value: 'csrf-xyz' }] });
  const r1 = await e1.call('loginWithCookieString', ['nhentai', 'https://nhentai.net/login/', 'sessionid=sess-abc; csrftoken=csrf-xyz']);
  check('loginWithCookieString 成功', r1.ok === true, JSON.stringify(r1).slice(0, 200));

  console.log('[2] 会话模式下收藏请求自动带 Cookie、无 Authorization 头');
  seenRequests.length = 0;
  const f1 = await e1.call('favorites', ['nhentai', 1]);
  console.log('    favorites 返回:', JSON.stringify(f1).slice(0, 160));
  const favReq = seenRequests.find(r => /\/favorites/.test(r.url));
  check('请求发出', !!favReq);
  check('带会话 Cookie', !!favReq && /sessionid=sess-abc/.test(favReq.headers.Cookie || ''), JSON.stringify(favReq && favReq.headers));
  check('没有 Authorization 头', !!favReq && !favReq.headers.Authorization);

  console.log('[3] jar 只有 Cloudflare 杂项 Cookie → 仍报「没有拿到登录令牌」');
  const e2 = boot({ 'nhentai.net': [{ name: 'cf_clearance', value: 'zzz' }, { name: '__cf_bm', value: 'yyy' }] });
  const r2 = await e2.call('loginWithCookieString', ['nhentai', 'https://nhentai.net/login/', 'cf_clearance=zzz; __cf_bm=yyy']);
  check('错误提示保持', r2.ok === false && /没有拿到登录令牌/.test(r2.error || ''), JSON.stringify(r2).slice(0, 200));

  console.log('[4] 旧模式兼容：jar 有 access_token → 请求带 Authorization: User <token>');
  const e3 = boot({
    'nhentai.net': [
      { name: 'access_token', value: 'tok-123' },
      { name: 'refresh_token', value: 'ref-456' },
    ],
  });
  const r3 = await e3.call('loginWithCookieString', ['nhentai', 'https://nhentai.net/login/', 'access_token=tok-123; refresh_token=ref-456']);
  check('登录成功', r3.ok === true, JSON.stringify(r3).slice(0, 200));
  seenRequests.length = 0;
  await e3.call('favorites', ['nhentai', 1]);
  const favReq3 = seenRequests.find(r => /\/favorites/.test(r.url));
  check('Authorization: User tok-123', !!favReq3 && favReq3.headers.Authorization === 'User tok-123', JSON.stringify(favReq3 && favReq3.headers));

  console.log('[5] 纯登录模式：未登录时内容入口全部拦截');
  // 全新环境（无 jar 无 __logged）：explore / search / detail 应报「请先登录」
  const e4 = boot({});
  const ex = await e4.call('explore', ['nhentai', 0]);
  check('explore 未登录被拦', ex.ok === false && /请先登录 nhentai/.test(ex.error || ''), JSON.stringify(ex).slice(0, 160));
  const se = await e4.call('search', ['nhentai', 'test', '[]', 1]);
  check('search 未登录被拦', se.ok === false && /请先登录 nhentai/.test(se.error || ''), JSON.stringify(se).slice(0, 160));
  const de = await e4.call('detail', ['nhentai', '123']);
  check('detail 未登录被拦', de.ok === false && /请先登录 nhentai/.test(de.error || ''), JSON.stringify(de).slice(0, 160));

  console.log('[6] 登录后（jar 有会话 Cookie + __logged）explore 放行');
  const e5 = boot({ 'nhentai.net': [{ name: 'sessionid', value: 'sess-ok' }] });
  await e5.call('loginWithCookieString', ['nhentai', 'https://nhentai.net/login/', 'sessionid=sess-ok']);
  const ex5 = await e5.call('explore', ['nhentai', 0]);
  // explore 放行（走到 searchApi，mock 返回 200 + 空 body → parseList 报「返回了非 JSON」也算放行——不再被登录拦）
  check('explore 不再被登录拦截', !(ex5.ok === false && /请先登录/.test(ex5.error || '')), JSON.stringify(ex5).slice(0, 160));

  console.log('[7] 直存副本兜底：jar 空 + d_<key>___webviewCookie 有值 → tokens() 回退读副本');
  const e6 = boot({});
  // 模拟 WebLoginView 直存（key 规则：d_<key>___webviewCookie，三下划线——1.9.102 少写一个下划线导致兜底失效，1.9.103 修复）
  e6.hostKV['d_nhentai___webviewCookie'] = 'access_token=copy-token; refresh_token=copy-ref'
  e6.hostKV['d_nhentai___logged'] = { at: 1, account: 'webview' }
  seenRequests.length = 0
  const fav6 = await e6.call('favorites', ['nhentai', 1])
  const favReq6 = seenRequests.find(r => /\/favorites/.test(r.url))
  check('tokens() 从副本取到令牌（Authorization: User copy-token）', !!favReq6 && favReq6.headers.Authorization === 'User copy-token', JSON.stringify(favReq6 && favReq6.headers))
  check('favorites 正常返回（不被登录拦截）', fav6.ok === true, JSON.stringify(fav6).slice(0, 160));

  console.log(`结果：通过 ${pass}，失败 ${fail}`);
  process.exit(fail ? 1 : 0);
})();
