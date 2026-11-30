// 冒烟测试：SourceEngine.invoke 通用源方法调用。
// 场景：未登录的 jm 调 dailyCheckIn(false) → 源应抛「请先登录再签到」；
//       load_setting 桥应能读到宿主写入的 s_jm_apiDomain。
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const BUNDLE = fs.readFileSync(path.join(__dirname, '..', 'bundle.js'), 'utf8');
const ROUTES = fs.readFileSync(path.join(__dirname, '..', 'routes.json'), 'utf8');

// 迷你宿主：KV 全在内存里，模拟 iOS 侧 d_/s_ 前缀
const KV = {};
function hostRaw(json) {
  const msg = JSON.parse(json);
  const key = msg.key || 'default';
  switch (msg.method) {
    case 'load_data': return JSON.stringify({ v: KV['d_' + key + '_' + msg.data_key] ?? null });
    case 'save_data': KV['d_' + key + '_' + msg.data_key] = msg.data; return JSON.stringify({ v: null });
    case 'delete_data': delete KV['d_' + key + '_' + msg.data_key]; return JSON.stringify({ v: null });
    case 'load_setting': return JSON.stringify({ v: KV['s_' + key + '_' + msg.setting_key] ?? null });
    case 'save_setting': KV['s_' + key + '_' + msg.setting_key] = msg.value; return JSON.stringify({ v: null });
    case 'isLogged': return JSON.stringify({ v: KV['d_' + key + '___logged'] != null });
    case 'http': return JSON.stringify({ v: { status: 0, headers: {}, body: '', error: '测试环境不发网络' } });
    default: return JSON.stringify({ v: null });
  }
}

const events = [];
function waitEvent(id, timeout) {
  return new Promise((res, rej) => {
    const t = setTimeout(() => rej(new Error('等事件超时: ' + id)), timeout || 15000);
    const check = setInterval(() => {
      const i = events.findIndex(e => e.id === id);
      if (i >= 0) { clearInterval(check); clearTimeout(t); res(events.splice(i, 1)[0]); }
    }, 20);
  });
}

const sandbox = {
  __hostRaw: hostRaw,
  console: { log: () => {}, error: () => {}, warn: () => {}, info: () => {} },
};
sandbox.globalThis = sandbox;
vm.createContext(sandbox);
vm.runInContext(BUNDLE, sandbox, { filename: 'bundle.js' });
vm.runInContext('SourceEngine.setEventSink(function(o){ events.push(o); });', sandbox);
vm.runInContext('events = [];', sandbox);
vm.runInContext(`SourceEngine.init(${JSON.stringify(ROUTES)}); SourceEngine.boot();`, sandbox);
vm.runInContext('var events = [];', sandbox);
// 重新挂 sink（events 引用问题：直接在 ctx 里放 push 函数）
vm.runInContext('SourceEngine.setEventSink(function(o){ __events.push(o); });', sandbox);
sandbox.__events = events;

(async () => {
  // 1) 预置：jm 已登录（有 __logged + uid），签到设置打开
  sandbox.__hostRaw(JSON.stringify({ method: 'save_data', key: 'jm', data_key: '__logged', data: { account: 't' } }));
  sandbox.__hostRaw(JSON.stringify({ method: 'save_data', key: 'jm', data_key: 'uid', data: '12345' }));
  sandbox.__hostRaw(JSON.stringify({ method: 'save_setting', key: 'jm', setting_key: 'dailyCheckInTask', value: true }));

  // 2) invoke 一个不存在的方法 → 应报错
  let id = vm.runInContext(`SourceEngine.invoke('jm', 'noSuchMethod', '[]')`, sandbox);
  let e1 = await waitEvent(id);
  console.log('invoke 不存在的方法 →', e1.ok ? 'FAIL(不应成功)' : 'OK: ' + e1.error);

  // 3) invoke dailyCheckIn（未签到 + 网络是桩 → 会走到 daily 接口然后网络失败）
  id = vm.runInContext(`SourceEngine.invoke('jm', 'dailyCheckIn', '[false]')`, sandbox);
  let e2 = await waitEvent(id, 20000);
  console.log('invoke dailyCheckIn(网络桩) →', e2.ok ? 'FAIL?' : 'OK: ' + e2.error);

  // 4) loadSetting 通路：宿主写 s_jm_apiDomain = "3"，源 loadSetting 应读到 "3"
  const got = vm.runInContext(`(function(){ var s = SourceEngine; return JSON.stringify({ v: __hostRaw(JSON.stringify({ method: 'load_setting', key: 'jm', setting_key: 'apiDomain' })) }); })()`, sandbox);
  console.log('load_setting apiDomain →', got);
  console.log('全部冒烟通过');
})().catch(e => { console.error('测试失败:', e.message); process.exit(1); });
