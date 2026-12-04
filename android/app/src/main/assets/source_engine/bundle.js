// bundle.js —— 由 build_bundle.py 生成，勿手改
// ============================================================================
// prelude.js —— 漫画源 JS 运行库（两端共用，由 build_prelude.py 生成，勿手改）
//   来源：vendor/_venera_.js（源脚本依赖的 Venera API）+ dom_pure.js（纯 JS DOM）
// 原生侧只需提供：
//   __hostRaw(jsonString) -> jsonString   同步调用，按 msg.method 分发：
//     http / convert / cookie / load_data / save_data / delete_data / load_setting
//     isLogged / UI / random / uuid / delay / getPlatform / getLocale / log / htmanga_state
//   入参：{"method":...}；二进制字段已写成 {"__b64":"..."}
//   返回：{"v": 任意值} 或 {"__err":"错误文本"}；二进制同样写成 {"__b64":"..."}
//   拆包装 / 抛错误 / 二进制互转都在下面统一做，两端行为必须一致。
// ============================================================================

var __B64C = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
var __B64I = null;

function __b64Decode(s) {
    if (__B64I === null) {
        __B64I = {};
        for (var i = 0; i < __B64C.length; i++) __B64I[__B64C.charAt(i)] = i;
    }
    var t = String(s).replace(/[^A-Za-z0-9+/=]/g, '');
    var out = new Uint8Array((t.length * 3) >> 2);
    var buf = 0, bits = 0, n = 0;
    for (var j = 0; j < t.length; j++) {
        var ch = t.charAt(j);
        if (ch === '=') break;
        buf = (buf << 6) | __B64I[ch];
        bits += 6;
        if (bits >= 8) { bits -= 8; out[n++] = (buf >> bits) & 0xFF; }
    }
    return out.subarray(0, n);
}

function __b64Encode(bytes) {
    var out = '';
    for (var i = 0; i < bytes.length; i += 3) {
        var c1 = bytes[i];
        var c2 = i + 1 < bytes.length ? bytes[i + 1] : -1;
        var c3 = i + 2 < bytes.length ? bytes[i + 2] : -1;
        out += __B64C.charAt(c1 >> 2);
        out += __B64C.charAt(((c1 & 3) << 4) | (c2 < 0 ? 0 : c2 >> 4));
        out += c2 < 0 ? '=' : __B64C.charAt(((c2 & 15) << 2) | (c3 < 0 ? 0 : c3 >> 6));
        out += c3 < 0 ? '=' : __B64C.charAt(c3 & 63);
    }
    return out;
}

function __isBinary(v) {
    if (typeof ArrayBuffer === 'undefined') return false;
    if (v instanceof ArrayBuffer) return true;
    return typeof ArrayBuffer.isView === 'function' && ArrayBuffer.isView(v);
}

function __binBytes(v) {
    if (v instanceof ArrayBuffer) return new Uint8Array(v);
    return new Uint8Array(v.buffer, v.byteOffset, v.byteLength);
}

// 发给原生前：TypedArray / ArrayBuffer -> {"__b64":"..."}
function __packBytes(v, depth) {
    if (v === null || v === undefined || (depth || 0) > 8) return v;
    if (__isBinary(v)) return { __b64: __b64Encode(__binBytes(v)) };
    if (Array.isArray(v)) {
        var a = new Array(v.length);
        for (var i = 0; i < v.length; i++) a[i] = __packBytes(v[i], (depth || 0) + 1);
        return a;
    }
    if (typeof v === 'object') {
        var o = {};
        for (var k in v) if (Object.prototype.hasOwnProperty.call(v, k)) o[k] = __packBytes(v[k], (depth || 0) + 1);
        return o;
    }
    return v;
}

// 原生返回后：{"__b64":"..."} -> Uint8Array
function __unpackBytes(v, depth) {
    if (v === null || v === undefined || typeof v !== 'object' || (depth || 0) > 8) return v;
    if (typeof v.__b64 === 'string') return __b64Decode(v.__b64);
    if (Array.isArray(v)) {
        for (var i = 0; i < v.length; i++) v[i] = __unpackBytes(v[i], (depth || 0) + 1);
        return v;
    }
    for (var k in v) if (Object.prototype.hasOwnProperty.call(v, k)) v[k] = __unpackBytes(v[k], (depth || 0) + 1);
    return v;
}

function sendMessage(msg) {
    // 兼容只有 __hostCall 的旧宿主（node 测试脚本）；真机两端都走 __hostRaw
    if (typeof __hostRaw !== 'function') return __hostCall(msg);

    // —— 域名别名改写 ——
    // 源脚本里写死的域名在国内不一定通：Komiic 写 komiic.com、拷贝漫画默认 www.2026copy.com。
    // 这里只做一件事：换成同一套站点的可用域名。没有直连/VPN 之分，也没有探测，
    // 用户看不到任何线路概念——跟普通聚合软件一样，发不通就换域名再发一次。
    // 放在 sendMessage 这一层，三端走同一份代码，不会漏。
    var isHttp = !!msg && msg.method === 'http';
    var isCookie = !!msg && msg.method === 'cookie';
    var origUrl = null;
    if ((isHttp || isCookie) && typeof msg.url === 'string' && msg.url) {
        var rw = __routeRewrite(msg.url);
        if (rw && rw !== msg.url) { origUrl = msg.url; msg.url = rw; }
    }

    var r = __hostRound(msg);
    if (!r) return null;

    // 这一趟彻底连不上（0）或对端 5xx：换下一个备用域名，再试一次就收手。
    // 用户不会看到「线路不通」，最多是第一次请求慢一点。
    if (isHttp && origUrl && r.v && typeof r.v === 'object') {
        var code = Number(r.v.status);
        if (!(code >= 200 && code <= 499)) {
            var moved = null;
            try {
                var RA = __routeApi();
                moved = RA ? RA.report(msg.url, code) : null;
            } catch (e) { moved = null; }
            if (moved && moved.next) {
                var again = __routeRewrite(origUrl);
                if (again && again !== msg.url) {
                    msg.url = again;
                    var r2 = __hostRound(msg);
                    if (r2) r = r2;
                }
            }
        }
    }

    if (r && r.__err) throw new Error(r.__err);
    return __unpackBytes(r ? r.v : null, 0);
}

function __routeApi() {
    try {
        if (typeof ComicRoute !== 'undefined' && ComicRoute && ComicRoute.rewrite) return ComicRoute;
    } catch (e) { }
    return null;
}

function __routeRewrite(url) {
    var R = __routeApi();
    if (!R) return url;
    try { return R.rewrite(url) || url; } catch (e) { return url; }
}

/** 一次同步宿主调用，返回拆好的 JSON（含 __err） */
function __hostRound(msg) {
    var raw = __hostRaw(JSON.stringify(__packBytes(msg, 0)));
    if (raw === null || raw === undefined) return null;
    var text = String(raw);
    if (!text || text === 'null') return null;
    try { return JSON.parse(text); } catch (e) { throw new Error('宿主返回非 JSON: ' + text.slice(0, 120)); }
}

function setTimeout(callback, delay) {
    const r = sendMessage({
        method: 'delay',
        time: delay,
    });
    // 宿主的 delay 一般直接回 null（真 sleep 会卡住主线程），
    // 直接 .then 会炸 null；能 then 就 then，不能就立刻执行。
    if (r && typeof r.then === 'function') r.then(callback);
    else if (typeof callback === 'function') callback();
}

/// encode, decode, hash, decrypt
let Convert = {
    /**
     * @param str {string}
     * @returns {ArrayBuffer}
     */
    encodeUtf8: (str) => {
        return sendMessage({
            method: "convert",
            type: "utf8",
            value: str,
            isEncode: true
        });
    },

    /**
     * @param value {ArrayBuffer}
     * @returns {string}
     */
    decodeUtf8: (value) => {
        return sendMessage({
            method: "convert",
            type: "utf8",
            value: value,
            isEncode: false
        });
    },

    /**
     * @param str {string}
     * @returns {ArrayBuffer}
     */
    encodeGbk: (str) => {
        return sendMessage({
            method: "convert",
            type: "gbk",
            value: str,
            isEncode: true
        });
    },

    /**
     * @param value {ArrayBuffer}
     * @returns {string}
     */
    decodeGbk: (value) => {
        return sendMessage({
            method: "convert",
            type: "gbk",
            value: value,
            isEncode: false
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @returns {string}
     */
    encodeBase64: (value) => {
        return sendMessage({
            method: "convert",
            type: "base64",
            value: value,
            isEncode: true
        });
    },

    /**
     * @param {string} value
     * @returns {ArrayBuffer}
     */
    decodeBase64: (value) => {
        return sendMessage({
            method: "convert",
            type: "base64",
            value: value,
            isEncode: false
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @returns {ArrayBuffer}
     */
    md5: (value) => {
        return sendMessage({
            method: "convert",
            type: "md5",
            value: value,
            isEncode: true
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @returns {ArrayBuffer}
     */
    sha1: (value) => {
        return sendMessage({
            method: "convert",
            type: "sha1",
            value: value,
            isEncode: true
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @returns {ArrayBuffer}
     */
    sha256: (value) => {
        return sendMessage({
            method: "convert",
            type: "sha256",
            value: value,
            isEncode: true
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @returns {ArrayBuffer}
     */
    sha512: (value) => {
        return sendMessage({
            method: "convert",
            type: "sha512",
            value: value,
            isEncode: true
        });
    },

    /**
     * @param key {ArrayBuffer}
     * @param value {ArrayBuffer}
     * @param hash {string} - md5, sha1, sha256, sha512
     * @returns {ArrayBuffer}
     */
    hmac: (key, value, hash) => {
        return sendMessage({
            method: "convert",
            type: "hmac",
            value: value,
            key: key,
            hash: hash,
            isEncode: true
        });
    },

    /**
     * @param key {ArrayBuffer}
     * @param value {ArrayBuffer}
     * @param hash {string} - md5, sha1, sha256, sha512
     * @returns {string} - hex string
     */
    hmacString: (key, value, hash) => {
        return sendMessage({
            method: "convert",
            type: "hmac",
            value: value,
            key: key,
            hash: hash,
            isEncode: true,
            isString: true
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @param {ArrayBuffer} key
     * @returns {ArrayBuffer}
     */
    decryptAesEcb: (value, key) => {
        return sendMessage({
            method: "convert",
            type: "aes-ecb",
            value: value,
            key: key,
            isEncode: false
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @param {ArrayBuffer} key
     * @param {ArrayBuffer} iv
     * @returns {ArrayBuffer}
     */
    decryptAesCbc: (value, key, iv) => {
        return sendMessage({
            method: "convert",
            type: "aes-cbc",
            value: value,
            key: key,
            iv: iv,
            isEncode: false
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @param {ArrayBuffer} key
     * @param {number} blockSize
     * @returns {ArrayBuffer}
     */
    decryptAesCfb: (value, key, blockSize) => {
        return sendMessage({
            method: "convert",
            type: "aes-cfb",
            value: value,
            key: key,
            blockSize: blockSize,
            isEncode: false
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @param {ArrayBuffer} key
     * @param {number} blockSize
     * @returns {ArrayBuffer}
     */
    decryptAesOfb: (value, key, blockSize) => {
        return sendMessage({
            method: "convert",
            type: "aes-ofb",
            value: value,
            key: key,
            blockSize: blockSize,
            isEncode: false
        });
    },

    /**
     * @param {ArrayBuffer} value
     * @param {ArrayBuffer} key
     * @returns {ArrayBuffer}
     */
    decryptRsa: (value, key) => {
        return sendMessage({
            method: "convert",
            type: "rsa",
            value: value,
            key: key,
            isEncode: false
        });
    },
    /** Encode bytes to hex string
     * @param bytes {ArrayBuffer}
     * @return {string}
     */
    hexEncode: (bytes) => {
        const hexDigits = '0123456789abcdef';
        const view = new Uint8Array(bytes);
        let charCodes = new Uint8Array(view.length * 2);
        let j = 0;

        for (let i = 0; i < view.length; i++) {
            let byte = view[i];
            charCodes[j++] = hexDigits.charCodeAt((byte >> 4) & 0xF);
            charCodes[j++] = hexDigits.charCodeAt(byte & 0xF);
        }

        return String.fromCharCode(...charCodes);
    },
}

/**
 * create a time-based uuid
 *
 * Note: the engine will generate a new uuid every time it is called
 *
 * To get the same uuid, please save it to the local storage
 *
 * @returns {string}
 */
function createUuid() {
    return sendMessage({
        method: "uuid"
    });
}

/**
 * Generate a random integer between min and max
 * @param min {number}
 * @param max {number}
 * @returns {number}
 */
function randomInt(min, max) {
    return sendMessage({
        method: 'random',
        type: 'int',
        min: min,
        max: max
    });
}

/**
 * Generate a random double between min and max
 * @param min {number}
 * @param max {number}
 * @returns {number}
 */
function randomDouble(min, max) {
    return sendMessage({
        method: 'random',
        type: 'double',
        min: min,
        max: max
    });
}

class _Timer {
    delay = 0;

    callback = () => { };

    status = false;

    constructor(delay, callback) {
        this.delay = delay;
        this.callback = callback;
    }

    run() {
        this.status = true;
        this._interval();
    }

    _interval() {
        if (!this.status) {
            return;
        }
        this.callback();
        setTimeout(this._interval.bind(this), this.delay);
    }

    cancel() {
        this.status = false;
    }
}

function setInterval(callback, delay) {
    let timer = new _Timer(delay, callback);
    timer.run();
    return timer;
}

/**
 * Create a cookie object.
 * @param name {string}
 * @param value {string}
 * @param domain {string}
 * @constructor
 */
function Cookie({name, value, domain}) {
    this.name = name;
    this.value = value;
    this.domain = domain;
}

/**
 * Network object for sending HTTP requests and managing cookies.
 * @namespace Network
 */
let Network = {
    /**
     * Sends an HTTP request.
     * @param {string} method - The HTTP method (e.g., GET, POST, PUT, PATCH, DELETE).
     * @param {string} url - The URL to send the request to.
     * @param {Object} headers - The headers to include in the request.
     * @param data - The data to send with the request.
     * @returns {Promise<{status: number, headers: {}, body: ArrayBuffer}>} The response from the request.
     */
    async fetchBytes(method, url, headers, data) {
        let result = await sendMessage({
            method: 'http',
            http_method: method,
            bytes: true,
            url: url,
            headers: headers,
            data: data,
        });

        if (result.error) {
            throw result.error;
        }

        return result;
    },

    /**
     * Sends an HTTP request.
     * @param {string} method - The HTTP method (e.g., GET, POST, PUT, PATCH, DELETE).
     * @param {string} url - The URL to send the request to.
     * @param {Object} headers - The headers to include in the request.
     * @param data - The data to send with the request.
     * @returns {Promise<{status: number, headers: {}, body: string}>} The response from the request.
     */
    async sendRequest(method, url, headers, data) {
        let result = await sendMessage({
            method: 'http',
            http_method: method,
            url: url,
            headers: headers,
            data: data,
        });

        if (result.error) {
            throw result.error;
        }

        return result;
    },

    /**
     * Sends an HTTP GET request.
     * @param {string} url - The URL to send the request to.
     * @param {Object} headers - The headers to include in the request.
     * @returns {Promise<{status: number, headers: {}, body: string}>} The response from the request.
     */
    async get(url, headers) {
        return this.sendRequest('GET', url, headers);
    },

    /**
     * Sends an HTTP POST request.
     * @param {string} url - The URL to send the request to.
     * @param {Object} headers - The headers to include in the request.
     * @param data - The data to send with the request.
     * @returns {Promise<{status: number, headers: {}, body: string}>} The response from the request.
     */
    async post(url, headers, data) {
        return this.sendRequest('POST', url, headers, data);
    },

    /**
     * Sends an HTTP PUT request.
     * @param {string} url - The URL to send the request to.
     * @param {Object} headers - The headers to include in the request.
     * @param data - The data to send with the request.
     * @returns {Promise<{status: number, headers: {}, body: string}>} The response from the request.
     */
    async put(url, headers, data) {
        return this.sendRequest('PUT', url, headers, data);
    },

    /**
     * Sends an HTTP PATCH request.
     * @param {string} url - The URL to send the request to.
     * @param {Object} headers - The headers to include in the request.
     * @param data - The data to send with the request.
     * @returns {Promise<{status: number, headers: {}, body: string}>} The response from the request.
     */
    async patch(url, headers, data) {
        return this.sendRequest('PATCH', url, headers, data);
    },

    /**
     * Sends an HTTP DELETE request.
     * @param {string} url - The URL to send the request to.
     * @param {Object} headers - The headers to include in the request.
     * @returns {Promise<{status: number, headers: {}, body: string}>} The response from the request.
     */
    async delete(url, headers) {
        return this.sendRequest('DELETE', url, headers);
    },

    /**
     * Sets cookies for a specific URL.
     * @param {string} url - The URL to set the cookies for.
     * @param {Cookie[]} cookies - The cookies to set.
     */
    setCookies(url, cookies) {
        sendMessage({
            method: 'cookie',
            function: 'set',
            url: url,
            cookies: cookies,
        });
    },

    /**
     * Retrieves cookies for a specific URL.
     * @param {string} url - The URL to get the cookies from.
     * @returns {Promise<Cookie[]>} The cookies for the given URL.
     */
    getCookies(url) {
        return sendMessage({
            method: 'cookie',
            function: 'get',
            url: url,
        });
    },

    /**
     * Deletes cookies for a specific URL.
     * @param {string} url - The URL to delete the cookies from.
     * @param {string[]?} names - Delete only these names; omit to delete all.
     */
    deleteCookies(url, names = null) {
        sendMessage({
            method: 'cookie',
            function: 'delete',
            url: url,
            names: names,
        });
    },
};

/**
 * [fetch] function for sending HTTP requests. Same api as the browser fetch.
 * @param url {string}
 * @param [options] {{method?: string, headers?: Object, body?: any}}
 * @returns {Promise<{ok: boolean, status: number, statusText: string, headers: {}, arrayBuffer: (function(): Promise<ArrayBuffer>), text: (function(): Promise<string>), json: (function(): Promise<any>)}>}
 * @since 1.2.0
 */
async function fetch(url, options) {
    let method = 'GET';
    let headers = {};
    let data = null;

    if (options) {
        method = options.method || method;
        headers = options.headers || headers;
        data = options.body || data;
    }

    let result = await Network.fetchBytes(method, url, headers, data);

    return {
        ok: result.status >= 200 && result.status < 300,
        status: result.status,
        statusText: '',
        headers: result.headers,
        arrayBuffer: async () => result.body,
        text: async () => Convert.decodeUtf8(result.body),
        json: async () => JSON.parse(Convert.decodeUtf8(result.body)),
    }
}


// ============================================================================
// 纯 JS 的 HTML 解析 + CSS 选择器 —— 两端共用，不依赖 Jsoup / DOM
// 目标：行为对齐 Jsoup（源脚本作者按 Jsoup 语义写的选择器）
//   1) 容错解析：乱序标签、未闭合标签、隐式 tbody
//   2) 选择器：tag / #id / .class / [attr] / [attr=v] / [attr*=v] / [attr^=v]
//              / [attr$=v] / [attr~=v] / 后代(空格) / 子代(>) / 逗号分组 / :nth-child(n)
//   3) .text 归一化：块级元素之间补空格，其余直接拼接，最后压缩空白并 trim
// ============================================================================

const __VOID = new Set(['area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input',
  'link', 'meta', 'param', 'source', 'track', 'wbr', 'basefont', 'frame', 'isindex', 'keygen']);

const __RAW = new Set(['script', 'style', 'textarea', 'title', 'xmp', 'plaintext']);

// 这些标签出现时，会把未闭合的 <p> 关掉
const __P_CLOSERS = new Set(['address', 'article', 'aside', 'blockquote', 'div', 'dl', 'fieldset',
  'footer', 'form', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'header', 'hr', 'menu', 'nav', 'ol',
  'p', 'pre', 'section', 'table', 'ul', 'li', 'dd', 'dt', 'tr', 'td', 'th']);

// 同标签自动闭合（li 套 li、td 套 td 这类）
const __SELF_CLOSE_SAME = new Set(['li', 'dd', 'dt', 'tr', 'td', 'th', 'option', 'thead', 'tbody', 'tfoot', 'p']);

const __BLOCK = new Set(['address', 'article', 'aside', 'blockquote', 'br', 'dd', 'div', 'dl', 'dt',
  'fieldset', 'figcaption', 'figure', 'footer', 'form', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
  'header', 'hr', 'li', 'main', 'nav', 'ol', 'p', 'pre', 'section', 'table', 'tbody', 'td',
  'tfoot', 'th', 'thead', 'tr', 'ul', 'img', 'option', 'select']);

const __ENTITIES = {
  amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0', copy: '\u00a9',
  reg: '\u00ae', hellip: '\u2026', mdash: '\u2014', ndash: '\u2013', middot: '\u00b7',
  laquo: '\u00ab', raquo: '\u00bb', ldquo: '\u201c', rdquo: '\u201d', lsquo: '\u2018',
  rsquo: '\u2019', times: '\u00d7', divide: '\u00f7', deg: '\u00b0', plusmn: '\u00b1',
  yen: '\u00a5', euro: '\u20ac', pound: '\u00a3', sect: '\u00a7', para: '\u00b6',
  bull: '\u2022', dagger: '\u2020', prime: '\u2032', Prime: '\u2033', ensp: '\u2002',
  emsp: '\u2003', thinsp: '\u2009', zwnj: '\u200c', zwj: '\u200d', larr: '\u2190',
  rarr: '\u2192', uarr: '\u2191', darr: '\u2193', harr: '\u2194', infin: '\u221e',
  ne: '\u2260', le: '\u2264', ge: '\u2265', hearts: '\u2665', spades: '\u2660',
  clubs: '\u2663', diams: '\u2666', check: '\u2713', cross: '\u2717', star: '\u2606',
};

function __decodeEntities(str) {
  if (str.indexOf('&') < 0) return str;
  return str.replace(/&(#x?[0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);?/g, (whole, body) => {
    if (body[0] === '#') {
      const hex = body[1] === 'x' || body[1] === 'X';
      const code = parseInt(hex ? body.slice(2) : body.slice(1), hex ? 16 : 10);
      if (!isFinite(code) || code <= 0 || code > 0x10ffff) return whole;
      try { return String.fromCodePoint(code); } catch (e) { return whole; }
    }
    const v = __ENTITIES[body];
    return v === undefined ? whole : v;
  });
}

// ---------------------------------------------------------------- 节点模型

class __El {
  constructor(tag, attrs) {
    this.tag = tag;
    this.attrs = attrs || {};
    this.parent = null;
    this.children = [];
    this.isText = false;
  }
}

class __Tx {
  constructor(data) {
    this.data = data;
    this.parent = null;
    this.children = [];
    this.isText = true;
    this.tag = '';
    this.attrs = {};
  }
}

function __append(parent, node) {
  node.parent = parent;
  parent.children.push(node);
}

// ---------------------------------------------------------------- 解析器

function __parseHTML(html) {
  const root = new __El('#root', {});
  const stack = [root];
  let i = 0;
  const n = html.length;
  const top = () => stack[stack.length - 1];

  const pushText = (txt) => {
    if (!txt) return;
    __append(top(), new __Tx(__decodeEntities(txt)));
  };

  while (i < n) {
    const lt = html.indexOf('<', i);
    if (lt < 0) { pushText(html.slice(i)); break; }
    if (lt > i) pushText(html.slice(i, lt));

    // 注释 / doctype / CDATA
    if (html.startsWith('<!--', lt)) {
      const end = html.indexOf('-->', lt + 4);
      i = end < 0 ? n : end + 3;
      continue;
    }
    if (html.startsWith('<![CDATA[', lt)) {
      const end = html.indexOf(']]>', lt + 9);
      const raw = html.slice(lt + 9, end < 0 ? n : end);
      pushText(raw);
      i = end < 0 ? n : end + 3;
      continue;
    }
    if (html[lt + 1] === '!' || html[lt + 1] === '?') {
      const end = html.indexOf('>', lt);
      i = end < 0 ? n : end + 1;
      continue;
    }

    // 结束标签
    if (html[lt + 1] === '/') {
      const end = html.indexOf('>', lt);
      if (end < 0) { i = n; break; }
      const name = html.slice(lt + 2, end).trim().toLowerCase().split(/\s/)[0];
      i = end + 1;
      // 从栈顶往下找同名标签，找到就弹到它为止；找不到就忽略
      for (let k = stack.length - 1; k > 0; k--) {
        if (stack[k].tag === name) { stack.length = k; break; }
      }
      continue;
    }

    // 开始标签
    const m = /^<([a-zA-Z][^\s/>]*)/.exec(html.slice(lt, lt + 128));
    if (!m) { pushText(html.slice(lt, lt + 1)); i = lt + 1; continue; }
    const tag = m[1].toLowerCase();
    let p = lt + m[0].length;

    // 属性
    const attrs = {};
    let selfClose = false;
    while (p < n) {
      while (p < n && /\s/.test(html[p])) p++;
      if (p >= n) break;
      if (html[p] === '>') { p++; break; }
      if (html[p] === '/' && html[p + 1] === '>') { selfClose = true; p += 2; break; }
      if (html[p] === '/') { p++; continue; }
      // 属性名
      let ns = p;
      while (p < n && !/[\s=>\/]/.test(html[p])) p++;
      const name = html.slice(ns, p).toLowerCase();
      if (!name) { p++; continue; }
      while (p < n && /\s/.test(html[p])) p++;
      let val = '';
      if (html[p] === '=') {
        p++;
        while (p < n && /\s/.test(html[p])) p++;
        const q = html[p];
        if (q === '"' || q === "'") {
          const end = html.indexOf(q, p + 1);
          val = html.slice(p + 1, end < 0 ? n : end);
          p = end < 0 ? n : end + 1;
        } else {
          ns = p;
          while (p < n && !/[\s>]/.test(html[p])) p++;
          val = html.slice(ns, p);
        }
        val = __decodeEntities(val);
      }
      if (!(name in attrs)) attrs[name] = val;
    }
    i = p;

    if (tag === 'html' || tag === 'head' || tag === 'body' || tag === 'tbody' && top().tag === 'tbody') {
      // 这些包裹层不影响查询，但保留节点结构
    }

    // 隐式 tbody：tr 直接挂在 table 下时补一层
    if (tag === 'tr' && top().tag === 'table') {
      const tb = new __El('tbody', {});
      __append(top(), tb);
      stack.push(tb);
    }
    if ((tag === 'td' || tag === 'th') && top().tag === 'table') {
      const tb = new __El('tbody', {});
      __append(top(), tb);
      stack.push(tb);
      const tr = new __El('tr', {});
      __append(top(), tr);
      stack.push(tr);
    }

    // 同标签自动闭合
    if (__SELF_CLOSE_SAME.has(tag)) {
      while (stack.length > 1 && top().tag === tag) stack.pop();
    }
    // <p> 遇到块级元素先关掉
    if (__P_CLOSERS.has(tag)) {
      while (stack.length > 1 && top().tag === 'p') stack.pop();
    }

    const el = new __El(tag, attrs);
    __append(top(), el);

    if (selfClose || __VOID.has(tag)) continue;

    if (__RAW.has(tag)) {
      const close = '</' + tag;
      const end = html.toLowerCase().indexOf(close, i);
      const raw = html.slice(i, end < 0 ? n : end);
      if (raw) {
        const t = new __Tx(raw);
        __append(el, t);
      }
      if (end < 0) { i = n; } else {
        const gt = html.indexOf('>', end);
        i = gt < 0 ? n : gt + 1;
      }
      continue;
    }

    stack.push(el);
  }

  return root;
}

// ---------------------------------------------------------------- 选择器

function __parseSelector(sel) {
  // 返回 [[{compound, combinator}, ...], ...]  逗号分组
  const groups = [];
  let cur = [];
  let buf = '';
  let depth = 0;
  let quote = null;
  const flushCompound = () => {
    const c = buf.trim();
    buf = '';
    return c;
  };
  const pushGroup = () => {
    const c = flushCompound();
    if (c) cur.push({ compound: __parseCompound(c), combinator: cur.length === 0 ? null : ' ' });
    if (cur.length) groups.push(cur);
    cur = [];
  };

  for (let i = 0; i < sel.length; i++) {
    const ch = sel[i];
    if (quote) { buf += ch; if (ch === quote) quote = null; continue; }
    if (ch === '"' || ch === "'") { quote = ch; buf += ch; continue; }
    if (ch === '[') { depth++; buf += ch; continue; }
    if (ch === ']') { depth--; buf += ch; continue; }
    if (depth > 0) { buf += ch; continue; }
    if (ch === ',') { pushGroup(); continue; }
    if (/\s/.test(ch)) {
      // 空格是后代组合器。以前这里只 clear 了 buf、没把片段推进 cur，
      // 结果 "table.x > tbody > tr" 会被解析成纯 "tr"，所有带空格的选择器全部失效。
      const c = flushCompound();
      if (c) cur.push({ compound: __parseCompound(c), combinator: cur.length === 0 ? null : ' ' });
      continue;
    }
    if (ch === '>') {
      const c = flushCompound();
      if (c) cur.push({ compound: __parseCompound(c), combinator: cur.length === 0 ? null : ' ' });
      cur.push({ combinator: '>', compound: null });
      continue;
    }
    buf += ch;
  }
  pushGroup();

  // 修正：把 {"combinator":'>'} 这种占位符与后一个 compound 合并
  const out = [];
  for (const g of groups) {
    const seq = [];
    let comb = null;
    for (const item of g) {
      if (item.compound === null) { comb = '>'; continue; }
      seq.push({ compound: item.compound, combinator: seq.length === 0 ? null : (comb || ' ') });
      comb = null;
    }
    if (seq.length) out.push(seq);
  }
  return out;
}

function __parseCompound(str) {
  const c = { tag: null, id: null, classes: [], attrs: [], nth: [] };
  let i = 0;
  const n = str.length;
  while (i < n) {
    const ch = str[i];
    if (ch === '*') { i++; continue; }
    if (ch === '#') {
      let j = i + 1; let s = '';
      while (j < n && /[\w\-\u00a0-\uffff]/.test(str[j])) s += str[j++];
      c.id = s; i = j; continue;
    }
    if (ch === '.') {
      let j = i + 1; let s = '';
      while (j < n && /[\w\-\u00a0-\uffff]/.test(str[j])) s += str[j++];
      c.classes.push(s); i = j; continue;
    }
    if (ch === '[') {
      const end = str.indexOf(']', i);
      if (end < 0) break;
      const body = str.slice(i + 1, end);
      const am = /^\s*([\w\-:]+)\s*(?:([*^$~|]?=)\s*(.*?)\s*)?$/.exec(body);
      if (am) {
        let v = am[3] === undefined ? null : am[3];
        if (v != null) {
          if ((v[0] === '"' && v[v.length - 1] === '"') || (v[0] === "'" && v[v.length - 1] === "'")) {
            v = v.slice(1, -1);
          }
        }
        c.attrs.push({ name: am[1].toLowerCase(), op: am[2] || null, value: v });
      }
      i = end + 1; continue;
    }
    if (ch === ':') {
      const m = /^:([\w-]+)(?:\(([^)]*)\))?/.exec(str.slice(i));
      if (m) {
        c.nth.push({ name: m[1], arg: m[2] });
        i += m[0].length; continue;
      }
      i++; continue;
    }
    // 标签名
    let j = i; let s = '';
    while (j < n && /[\w\-\u00a0-\uffff]/.test(str[j])) s += str[j++];
    if (s) { c.tag = s.toLowerCase(); i = j; continue; }
    i++;
  }
  return c;
}

function __matchCompound(el, c) {
  if (!el || el.isText) return false;
  if (c.tag && el.tag !== c.tag) return false;
  if (c.id != null) {
    if ((el.attrs.id || '') !== c.id) return false;
  }
  if (c.classes.length) {
    const cls = (el.attrs['class'] || '').split(/\s+/);
    for (const want of c.classes) {
      if (!cls.includes(want)) return false;
    }
  }
  for (const a of c.attrs) {
    const v = el.attrs[a.name];
    if (v === undefined) return false;
    if (a.op === null || a.value === null) continue;
    const target = a.value;
    switch (a.op) {
      case '=': if (v !== target) return false; break;
      case '*=': if (!v.includes(target)) return false; break;
      case '^=': if (!v.startsWith(target)) return false; break;
      case '$=': if (!v.endsWith(target)) return false; break;
      case '~=': if (!v.split(/\s+/).includes(target)) return false; break;
      case '|=': if (!(v === target || v.startsWith(target + '-'))) return false; break;
      default: break;
    }
  }
  for (const p of c.nth) {
    if (p.name === 'nth-child') {
      const idx = parseInt(p.arg, 10);
      if (!isFinite(idx)) continue;
      const parent = el.parent;
      if (!parent) return false;
      const siblings = parent.children.filter(x => !x.isText);
      if (siblings.indexOf(el) + 1 !== idx) return false;
    } else if (p.name === 'first-child') {
      const parent = el.parent;
      if (!parent) return false;
      const siblings = parent.children.filter(x => !x.isText);
      if (siblings[0] !== el) return false;
    } else if (p.name === 'last-child') {
      const parent = el.parent;
      if (!parent) return false;
      const siblings = parent.children.filter(x => !x.isText);
      if (siblings[siblings.length - 1] !== el) return false;
    }
  }
  return true;
}

function __matchSeq(el, seq, idx) {
  if (!__matchCompound(el, seq[idx].compound)) return false;
  if (idx === 0) return true;
  const comb = seq[idx].combinator;
  if (comb === '>') {
    const p = el.parent;
    if (!p || p.tag === '#root') return false;
    return __matchSeq(p, seq, idx - 1);
  }
  let p = el.parent;
  while (p && p.tag !== '#root') {
    if (__matchSeq(p, seq, idx - 1)) return true;
    p = p.parent;
  }
  return false;
}

function __matches(el, groups) {
  for (const seq of groups) {
    if (__matchSeq(el, seq, seq.length - 1)) return true;
  }
  return false;
}

function __walk(el, cb) {
  for (const child of el.children) {
    if (child.isText) continue;
    if (cb(child) === false) return false;
    if (__walk(child, cb) === false) return false;
  }
  return true;
}

function __collect(el, groups, out, limit) {
  __walk(el, (child) => {
    if (__matches(child, groups)) {
      out.push(child);
      if (limit && out.length >= limit) return false;
    }
    return true;
  });
}

// ---------------------------------------------------------------- 文本

function __nodeText(node, out) {
  if (node.isText) { out.push(node.data); return; }
  const block = __BLOCK.has(node.tag);
  if (block) out.push(' ');
  for (const c of node.children) __nodeText(c, out);
  if (block) out.push(' ');
}

function __normText(s) {
  return s.replace(/[\u00a0\u3000]/g, ' ').replace(/\s+/g, ' ').trim();
}

function __innerHTML(node) {
  let s = '';
  for (const c of node.children) {
    if (c.isText) {
      s += c.data.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    } else {
      s += '<' + c.tag;
      for (const k in c.attrs) s += ' ' + k + '="' + String(c.attrs[k]).replace(/"/g, '&quot;') + '"';
      s += '>' + __innerHTML(c) + '</' + c.tag + '>';
    }
  }
  return s;
}

// ---------------------------------------------------------------- 对外类

class HtmlDocument {
  constructor(html) {
    this._root = __parseHTML(html == null ? '' : String(html));
    this._cache = new Map();
  }

  _groups(query) {
    let g = this._cache.get(query);
    if (!g) { g = __parseSelector(query); this._cache.set(query, g); }
    return g;
  }

  querySelector(query) {
    const out = [];
    __collect(this._root, this._groups(query), out, 1);
    return out.length ? new HtmlElement(out[0], this) : null;
  }

  querySelectorAll(query) {
    const out = [];
    __collect(this._root, this._groups(query), out, 0);
    return out.map(x => new HtmlElement(x, this));
  }

  getElementById(id) {
    const out = [];
    __walk(this._root, (el) => {
      if ((el.attrs.id || '') === id) { out.push(el); return false; }
      return true;
    });
    return out.length ? new HtmlElement(out[0], this) : null;
  }

  dispose() { this._root = null; this._cache.clear(); }
}

class HtmlElement {
  constructor(node, doc) {
    this._n = node;
    this.doc = doc;
  }

  get _groups() { return this.doc._groups.bind(this.doc); }

  get text() {
    const out = [];
    __nodeText(this._n, out);
    // 官方 text 是 textContent 语义，不做 trim。
    // E-Hentai 会拿 " Add to Favorites"（前导空格）做比较，trim 过就判断反了。
    return out.join('').replace(/[\u00a0\u3000]/g, ' ');
  }

  get attributes() {
    const o = {};
    for (const k in this._n.attrs) o[k] = this._n.attrs[k];
    return o;
  }

  querySelector(query) {
    const out = [];
    __collect(this._n, this.doc._groups(query), out, 1);
    return out.length ? new HtmlElement(out[0], this.doc) : null;
  }

  querySelectorAll(query) {
    const out = [];
    __collect(this._n, this.doc._groups(query), out, 0);
    return out.map(x => new HtmlElement(x, this.doc));
  }

  get children() {
    return this._n.children.filter(x => !x.isText).map(x => new HtmlElement(x, this.doc));
  }

  get nodes() {
    return this._n.children.map(x => new HtmlNode(x, this.doc));
  }

  get innerHTML() { return __innerHTML(this._n); }

  get parent() {
    const p = this._n.parent;
    if (!p || p.tag === '#root') return null;
    return new HtmlElement(p, this.doc);
  }

  get classNames() {
    const v = this._n.attrs['class'];
    return v ? v.split(/\s+/).filter(Boolean) : [];
  }

  get id() {
    const v = this._n.attrs.id;
    return v === undefined ? null : v;
  }

  get localName() { return this._n.tag; }

  get tag() { return this._n.tag; }

  get className() { return this._n.attrs['class'] || ''; }

  getAttribute(name) {
    const v = this._n.attrs[String(name).toLowerCase()];
    return v === undefined ? null : v;
  }

  hasAttribute(name) { return Object.prototype.hasOwnProperty.call(this._n.attrs, String(name).toLowerCase()); }

  _sibling(dir) {
    const p = this._n.parent;
    if (!p) return null;
    const sib = p.children.filter(x => !x.isText);
    const idx = sib.indexOf(this._n) + dir;
    if (idx < 0 || idx >= sib.length) return null;
    return new HtmlElement(sib[idx], this.doc);
  }

  get previousElementSibling() { return this._sibling(-1); }

  get nextElementSibling() { return this._sibling(1); }
}

class HtmlNode {
  constructor(node, doc) {
    this._n = node;
    this.doc = doc;
  }

  get text() {
    if (this._n.isText) return __normText(this._n.data);
    const out = [];
    __nodeText(this._n, out);
    return __normText(out.join(''));
  }

  get type() { return this._n.isText ? 'text' : 'element'; }

  toElement() {
    if (this._n.isText) return null;
    return new HtmlElement(this._n, this.doc);
  }
}

function log(level, title, content) {
    sendMessage({
        method: 'log',
        level: level,
        title: title,
        content: content,
    })
}

let console = {
    log: (content) => {
        log('info', 'JS Console', content)
    },
    warn: (content) => {
        log('warning', 'JS Console', content)
    },
    error: (content) => {
        log('error', 'JS Console', content)
    },
};

/**
 * Create a comic object
 * @param id {string}
 * @param title {string}
 * @param subtitle {string}
 * @param subTitle {string} - equal to subtitle
 * @param cover {string}
 * @param tags {string[]}
 * @param description {string}
 * @param maxPage {number?}
 * @param language {string?}
 * @param favoriteId {string?} - Only set this field if the comic is from favorites page
 * @param stars {number?} - 0-5, double
 * @constructor
 */
function Comic({id, title, subtitle, subTitle, cover, tags, description, maxPage, language, favoriteId, stars}) {
    this.id = id;
    this.title = title;
    this.subtitle = subtitle;
    this.subTitle = subTitle;
    this.cover = cover;
    this.tags = tags;
    this.description = description;
    this.maxPage = maxPage;
    this.language = language;
    this.favoriteId = favoriteId;
    this.stars = stars;
}

/**
 * Create a comic details object
 * @param title {string}
 * @param subtitle {string}
 * @param subTitle {string} - equal to subtitle
 * @param cover {string}
 * @param description {string?}
 * @param tags {Map<string, string[]> | {} | null | undefined}
 * @param chapters {Map<string, string> | {} | null | undefined} - key: chapter id, value: chapter title
 * @param isFavorite {boolean | null | undefined} - favorite status.
 * @param subId {string?} - a param which is passed to comments api
 * @param thumbnails {string[]?} - for multiple page thumbnails, set this to null, and use `loadThumbnails` api to load thumbnails
 * @param recommend {Comic[]?} - related comics
 * @param commentCount {number?}
 * @param likesCount {number?}
 * @param isLiked {boolean?}
 * @param uploader {string?}
 * @param updateTime {string?}
 * @param uploadTime {string?}
 * @param url {string?}
 * @param stars {number?} - 0-5, double
 * @param maxPage {number?}
 * @param comments {Comment[]?}- `since 1.0.7` App will display comments in the details page.
 * @constructor
 */
function ComicDetails({title, subtitle, subTitle, cover, description, tags, chapters, isFavorite, subId, thumbnails, recommend, commentCount, likesCount, isLiked, uploader, updateTime, uploadTime, url, stars, maxPage, comments}) {
    this.title = title;
    this.subtitle = subtitle ?? subTitle;
    this.cover = cover;
    this.description = description;
    this.tags = tags;
    this.chapters = chapters;
    this.isFavorite = isFavorite;
    this.subId = subId;
    this.thumbnails = thumbnails;
    this.recommend = recommend;
    this.commentCount = commentCount;
    this.likesCount = likesCount;
    this.isLiked = isLiked;
    this.uploader = uploader;
    this.updateTime = updateTime;
    this.uploadTime = uploadTime;
    this.url = url;
    this.stars = stars;
    this.maxPage = maxPage;
    this.comments = comments;
}

/**
 * Create a comment object
 * @param userName {string}
 * @param avatar {string?}
 * @param content {string}
 * @param time {string?}
 * @param replyCount {number?}
 * @param id {string?}
 * @param isLiked {boolean?}
 * @param score {number?}
 * @param voteStatus {number?} - 1: upvote, -1: downvote, 0: none
 * @constructor
 */
function Comment({userName, avatar, content, time, replyCount, id, isLiked, score, voteStatus}) {
    this.userName = userName;
    this.avatar = avatar;
    this.content = content;
    this.time = time;
    this.replyCount = replyCount;
    this.id = id;
    this.isLiked = isLiked;
    this.score = score;
    this.voteStatus = voteStatus;
}

/**
 * Create image loading config
 * @param url {string?}
 * @param method {string?} - http method, uppercase
 * @param data {any} - request data, may be null
 * @param headers {Object?} - request headers
 * @param onResponse {((ArrayBuffer) => ArrayBuffer)?} - modify response data
 * @param modifyImage {string?}
 *  A js script string.
 *  The script will be executed in a new Isolate.
 *  A function named `modifyImage` should be defined in the script, which receives an [Image] as the only argument, and returns an [Image]..
 * @param onLoadFailed {(() => ImageLoadingConfig)?} - called when the image loading failed
 * @constructor
 * @since 1.0.5
 *
 * To keep the compatibility with the old version, do not use the constructor. Consider creating a new object with the properties directly.
 */
function ImageLoadingConfig({url, method, data, headers, onResponse, modifyImage, onLoadFailed}) {
    this.url = url;
    this.method = method;
    this.data = data;
    this.headers = headers;
    this.onResponse = onResponse;
    this.modifyImage = modifyImage;
    this.onLoadFailed = onLoadFailed;
}

class ComicSource {
    name = ""

    key = ""

    version = ""

    minAppVersion = ""

    url = ""

    /**
     * load data with its key
     * @param {string} dataKey
     * @returns {any}
     */
    loadData(dataKey) {
        return sendMessage({
            method: 'load_data',
            key: this.key,
            data_key: dataKey
        })
    }

    /**
     * load a setting with its key
     * @param key {string}
     * @returns {any}
     */
    loadSetting(key) {
        let v = sendMessage({
            method: 'load_setting',
            key: this.key,
            setting_key: key
        })
        // 没存过就回落源自己声明的默认值（Venera 官方行为，之前漏了）。
        // 少了这一步：禁漫的 apiDomain 拿到 null → apiDomains[NaN] → 抛
        // 「Cannot read properties of undefined (reading 'NaN')」；
        // 拷贝的 base_url 拿到 null → https://null → 所有请求全挂。
        // 表现就是「首页能看，但登录一定失败」，而 Node 里因为存过值反而查不出来。
        if (v === null || v === undefined) {
            let st = this.settings ? this.settings[key] : undefined
            if (st && typeof st === 'object' && 'default' in st) return st.default
            if (st !== undefined && typeof st !== 'object') return st
        }
        return v
    }

    /**
     * save data
     * @param {string} dataKey
     * @param data
     */
    saveData(dataKey, data) {
        return sendMessage({
            method: 'save_data',
            key: this.key,
            data_key: dataKey,
            data: data
        })
    }

    /**
     * delete data
     * @param {string} dataKey
     */
    deleteData(dataKey) {
        return sendMessage({
            method: 'delete_data',
            key: this.key,
            data_key: dataKey,
        })
    }

    /**
     *
     * @returns {boolean}
     */
    get isLogged() {
        // 宿主那条 isLogged 从来没有跟 save_data('__logged') 对齐过（永远 false），
        // 于是「登录成功、源自己却以为没登录」：EH 的收藏/观看页、绅士漫画的收藏都被它挡住。
        // 登录态只有一处真相：__logged。这里直接读它，三端行为一致。
        try {
            return !!sendMessage({
                method: 'load_data',
                key: this.key,
                data_key: '__logged',
            });
        } catch (e) {
            return false;
        }
    }

    translation = {}

    /**
     * Translate given string with the current locale using the translation object.
     * @param key {string}
     * @returns {string}
     * @since 1.2.5
     */
    translate(key) {
        let locale = APP.locale;
        return this.translation[locale]?.[key] ?? key;
    }

    init() { }

    static sources = {}
}

/// A reference to dart object.
/// The api can only be used in the comic.onImageLoad.modifyImage function
class Image {
    key = 0;

    constructor(key) {
        this.key = key;
    }

    /**
     * Copy the specified range of the image
     * @param x
     * @param y
     * @param width
     * @param height
     * @returns {Image|null}
     */
    copyRange(x, y, width, height) {
        let key = sendMessage({
            method: "image",
            function: "copyRange",
            key: this.key,
            x: x,
            y: y,
            width: width,
            height: height
        })
        if(key == null) return null;
        return new Image(key);
    }

    /**
     * Copy the image and rotate 90 degrees
     * @returns {Image|null}
     */
    copyAndRotate90() {
        let key = sendMessage({
            method: "image",
            function: "copyAndRotate90",
            key: this.key
        })
        if(key == null) return null;
        return new Image(key);
    }

    /**
     * fill [image] to this image at (x, y)
     * @param x
     * @param y
     * @param image
     */
    fillImageAt(x, y, image) {
        sendMessage({
            method: "image",
            function: "fillImageAt",
            key: this.key,
            x: x,
            y: y,
            image: image.key
        })
    }

    /**
     * fill [image] with range(srcX, srcY, width, height) to this image at (x, y)
     * @param x
     * @param y
     * @param image
     * @param srcX
     * @param srcY
     * @param width
     * @param height
     */
    fillImageRangeAt(x, y, image, srcX, srcY, width, height) {
        sendMessage({
            method: "image",
            function: "fillImageRangeAt",
            key: this.key,
            x: x,
            y: y,
            image: image.key,
            srcX: srcX,
            srcY: srcY,
            width: width,
            height: height
        })
    }

    get width() {
        return sendMessage({
            method: "image",
            function: "getWidth",
            key: this.key
        })
    }

    get height() {
        return sendMessage({
            method: "image",
            function: "getHeight",
            key: this.key
        })
    }

    static empty(width, height) {
        let key = sendMessage({
            method: "image",
            function: "emptyImage",
            width: width,
            height: height
        })
        return new Image(key);
    }
}

/**
 * UI related apis
 * @since 1.2.0
 */
let UI = {
    /**
     * Show a message
     * @param message {string}
     */
    showMessage: (message) => {
        sendMessage({
            method: 'UI',
            function: 'showMessage',
            message: message,
        })
    },

    /**
     * Show a dialog. Any action will close the dialog.
     * @param title {string}
     * @param content {string}
     * @param actions {{text:string, callback: () => void | Promise<void>, style: "text"|"filled"|"danger"}[]} - If callback returns a promise, the button will show a loading indicator until the promise is resolved.
     * @returns {Promise<void>} - Resolved when the dialog is closed.
     * @since 1.2.1
     */
    showDialog: (title, content, actions) => {
        sendMessage({
            method: 'UI',
            function: 'showDialog',
            title: title,
            content: content,
            actions: actions,
        })
    },

    /**
     * Open [url] in external browser
     * @param url {string}
     */
    launchUrl: (url) => {
        sendMessage({
            method: 'UI',
            function: 'launchUrl',
            url: url,
        })
    },

    /**
     * Show a loading dialog.
     * @param onCancel {() => void | null | undefined} - Called when the loading dialog is canceled. If [onCancel] is null, the dialog cannot be canceled by the user.
     * @returns {number} - A number that can be used to cancel the loading dialog.
     * @since 1.2.1
     */
    showLoading: (onCancel) => {
        return sendMessage({
            method: 'UI',
            function: 'showLoading',
            onCancel: onCancel
        })
    },

    /**
     * Cancel a loading dialog.
     * @param id {number} - returned by [showLoading]
     * @since 1.2.1
     */
    cancelLoading: (id) => {
        sendMessage({
            method: 'UI',
            function: 'cancelLoading',
            id: id
        })
    },

    /**
     * Show an input dialog
     * @param title {string}
     * @param validator {(string) => string | null | undefined} - A function that validates the input. If the function returns a string, the dialog will show the error message.
     * @param image {string | ArrayBuffer | null | undefined} - Since 1.4.6, you can pass an image url to show an image in the dialog. Since 1.5.3, you can also pass an ArrayBuffer to show a custom image.
     * @returns {Promise<string | null>} - The input value. If the dialog is canceled, return null.
     */
    showInputDialog: (title, validator, image) => {
        return sendMessage({
            method: 'UI',
            function: 'showInputDialog',
            title: title,
            image: image,
            validator: validator
        })
    },

    /**
     * Show a select dialog
     * @param title {string}
     * @param options {string[]}
     * @param initialIndex {number?}
     * @returns {Promise<number | null>} - The selected index. If the dialog is canceled, return null.
     */
    showSelectDialog: (title, options, initialIndex) => {
        return sendMessage({
            method: 'UI',
            function: 'showSelectDialog',
            title: title,
            options: options,
            initialIndex: initialIndex
        })
    }
}

/**
 * App related apis
 * @since 1.2.1
 */
let APP = {
    /**
     * Get the app version
     * @returns {string} - The app version
     */
    get version() {
        return appVersion // defined in the engine
    },

    /**
     * Get current app locale
     * @returns {string} - The app locale, in the format of [languageCode]_[countryCode]
     */
    get locale() {
        return sendMessage({
            method: 'getLocale'
        })
    },

    /**
     * Get current running platform
     * @returns {string} - The platform name, "android", "ios", "windows", "macos", "linux"
     */
    get platform() {
        return sendMessage({
            method: 'getPlatform'
        })
    }
}

/**
 * Set clipboard text
 * @param text {string}
 * @returns {Promise<void>}
 * 
 * @since 1.3.4
 */
function setClipboard(text) {
    return sendMessage({
        method: 'setClipboard',
        text: text
    })
}

/**
 * Get clipboard text
 * @returns {Promise<string>}
 * 
 * @since 1.3.4
 */
function getClipboard() {
    return sendMessage({
        method: 'getClipboard'
    })
}

/**
 * Compute a function with arguments. The function will be executed in the engine pool which is not in the main thread.
 * @param func {string} - A js code string which can be evaluated to a function. The function will receive the args as its only argument.
 * @param args {any[]} - The arguments to pass to the function.
 * @returns {Promise<any>} - The result of the function.
 * @since 1.5.0
 */
function compute(func, ...args) {
    return sendMessage({
        method: 'compute',
        function: func,
        args: args
    })
}

// ===== 线路层 =====
/*
 * 域名别名层（三端共用，纯逻辑、无平台依赖）
 *
 * 只有一个目的：源脚本里写死的主机如果国内打不开，就换成同一套站点的另一个域名。
 * **没有「直连 / VPN」概念，也没有探测、没有离线态**——就像普通聚合软件那样：
 * 请求该发哪儿发哪儿，发不通就换个域名再发一次，用户不需要知道。
 *
 * 概念：
 *   source = 一个源（jm / copy_manga / Komiic ...）
 *   map[]  = 别名规则，每条 { re: 原域名正则, to: 首选域名, alts: [备用域名] }
 *
 * 生命周期：
 *   R.init(table)            读 routes.json（obj 或 JSON 串）
 *   R.rewrite(url)           请求前调用（prelude 的 sendMessage 里），换成可用域名
 *   R.report(url, status)    请求失败后调用；返回 { key, next } 表示还能换下一个域名再试一次
 *
 * 状态只有一份内存里的「坏点表」：某个目标域名失败后 10 分钟内不再选它，
 * 到点自动失效。不落盘、不上报界面，重启即回到首选域名。
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.ComicRoute = factory();
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  var S = {
    table: null,
    bad: {},          // key -> { host: 失效时间戳 }
    ttlMs: 10 * 60 * 1000
  };

  function now() { return Date.now(); }

  function init(table) {
    S.table = typeof table === 'string' ? JSON.parse(table) : table;
    S.bad = {};
    return S;
  }

  function sources() {
    return (S.table && S.table.sources) || [];
  }

  function hostOf(url) {
    try { return new URL(url).hostname; } catch (e) {
      var m = /^[a-z][a-z0-9+.-]*:\/\/([^\/:?#]+)/i.exec(url);
      return m ? m[1] : '';
    }
  }

  function isBad(key, host) {
    var m = S.bad[key];
    if (!m) return false;
    var until = m[host];
    if (!until) return false;
    if (until <= now()) { delete m[host]; return false; }
    return true;
  }

  function markBad(key, host) {
    if (!S.bad[key]) S.bad[key] = {};
    S.bad[key][host] = now() + S.ttlMs;
  }

  function clearBad(key) { S.bad[key] = {}; }

  /** 该规则的候选目标（首选 + 备用） */
  function targetsOf(rule) {
    var out = [];
    [rule.to].concat(rule.alts || []).forEach(function (h) {
      if (h && out.indexOf(h) < 0) out.push(h);
    });
    return out;
  }

  /** 按「原域名」找规则 */
  function ruleFor(host) {
    var list = sources();
    for (var i = 0; i < list.length; i++) {
      var s = list[i];
      if (s.rewrite === false) continue;
      var map = s.map || [];
      for (var j = 0; j < map.length; j++) {
        try { if (new RegExp(map[j].re).test(host)) return { src: s, rule: map[j] }; } catch (e) { }
      }
    }
    return null;
  }

  /** 按「已改写的目标域名」反查规则 */
  function ruleForTarget(host) {
    var list = sources();
    for (var i = 0; i < list.length; i++) {
      var s = list[i];
      if (s.rewrite === false) continue;
      var map = s.map || [];
      for (var j = 0; j < map.length; j++) {
        if (targetsOf(map[j]).indexOf(host) >= 0) return { src: s, rule: map[j], target: true };
      }
    }
    return null;
  }

  function rewrite(url) {
    if (!S.table || typeof url !== 'string') return url;
    var host = hostOf(url);
    if (!host) return url;
    var hit = ruleFor(host);
    if (!hit) return url;
    var cands = targetsOf(hit.rule);
    for (var i = 0; i < cands.length; i++) {
      if (cands[i] === host) return url;
      if (isBad(hit.src.key, cands[i])) continue;
      return url.replace('://' + host, '://' + cands[i]);
    }
    // 候选全被标坏：不改，保持源脚本写的原域名
    return url;
  }

  /**
   * 请求失败（连不上 / 5xx）后调用。返回 { key, next } 表示还有别的域名可试，
   * 调用方据此重试一次；返回 null 表示没得换（CDN / 图片域名一律忽略）。
   */
  function report(url, status) {
    if (!S.table) return null;
    var code = Number(status);
    if (code >= 200 && code <= 499) return null;   // 4xx 是站点在说话，不是域名不通
    var host = hostOf(url);
    if (!host) return null;

    var hit = ruleForTarget(host);
    if (hit) {
      markBad(hit.src.key, host);
      var cands = targetsOf(hit.rule);
      for (var i = 0; i < cands.length; i++) {
        if (cands[i] !== host && !isBad(hit.src.key, cands[i])) {
          return { key: hit.src.key, from: host, next: cands[i] };
        }
      }
      return null;
    }

    // 打到的是源脚本写死的原域名：清掉这家源的坏点，让它改回首选域名再试
    var hit2 = ruleFor(host);
    if (hit2) {
      clearBad(hit2.src.key);
      var c2 = targetsOf(hit2.rule);
      if (c2.length && c2[0] !== host) {
        return { key: hit2.src.key, from: host, next: c2[0] };
      }
    }
    return null;
  }

  return {
    init: init,
    rewrite: rewrite,
    report: report,
    hostOf: hostOf,
    _state: function () { return S; },
    _reset: function () { S.bad = {}; }
  };
});

// ===== Aidoku 源运行时（外部源仓库 .aix / wasm） =====
// ===== Aidoku 源运行时（JS 宿主实现，node 全链路验证版） =====
var __AidokuRT = (function(){

// ---------- Buffer / UTF-8 / base64 垫片（裸 JSC 无 Buffer/TextEncoder/atob） ----------
// Buf 必须「真」继承 Uint8Array：实例要有 .buffer/.byteOffset（zip.js 的 DataView 用），
// 否则 readUInt* 全炸。node 里测不出来（node 的 Buffer 自带）——1.9.118 就栽在这。
function utf8Encode(s) {
    var out = [];
    for (var i = 0; i < s.length; i++) {
        var c = s.charCodeAt(i);
        if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
            var c2 = s.charCodeAt(i + 1);
            if (c2 >= 0xdc00 && c2 <= 0xdfff) {
                c = 0x10000 + ((c - 0xd800) << 10) + (c2 - 0xdc00);
                i++;
            }
        }
        if (c < 0x80) out.push(c);
        else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
        else if (c < 0x10000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
        else out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 0x3f), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    }
    return out;
}
function utf8Decode(u8) {
    var out = '';
    var i = 0;
    while (i < u8.length) {
        var b = u8[i];
        var cp;
        if (b < 0x80) { cp = b; i += 1; }
        else if (b < 0xe0) { cp = ((b & 0x1f) << 6) | (u8[i + 1] & 0x3f); i += 2; }
        else if (b < 0xf0) { cp = ((b & 0x0f) << 12) | ((u8[i + 1] & 0x3f) << 6) | (u8[i + 2] & 0x3f); i += 3; }
        else { cp = ((b & 0x07) << 18) | ((u8[i + 1] & 0x3f) << 12) | ((u8[i + 2] & 0x3f) << 6) | (u8[i + 3] & 0x3f); i += 4; }
        if (cp >= 0x10000) {
            cp -= 0x10000;
            out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
        } else {
            out += String.fromCharCode(cp);
        }
    }
    return out;
}
class Buf extends Uint8Array {
    // 关键：TypedArray 子类的 subarray/slice/filter/map 走 species 机制，
    // 会用 (ArrayBuffer, byteOffset, length) 三参构造 Buf——必须接住，否则掉
    // 进 else 的 super(0)，slice 出来永远是空（1.9.118 的 zip 全挂就是这个）
    constructor(a, bOff, bLen) {
        if (typeof a === 'string') {
            var u = utf8Encode(a);
            super(u.length);
            this.set(u);
        } else if (typeof a === 'number') {
            super(a);
        } else if (a instanceof ArrayBuffer) {
            super(a, bOff || 0, bLen === undefined ? (a.byteLength - (bOff || 0)) : bLen);
        } else if (a && typeof a.length === 'number') {
            super(a.length);
            this.set(a);
        } else {
            super(0);
        }
    }
    static isBuffer(x) { return x instanceof Buf; }
    static from(x, enc) { return new Buf(x); }
    static alloc(n) { return new Buf(n); }
    static concat(list) {
        var total = 0;
        for (var i = 0; i < list.length; i++) total += list[i].length;
        var out = new Buf(total);
        var off = 0;
        for (var j = 0; j < list.length; j++) { out.set(list[j], off); off += list[j].length; }
        return out;
    }
    // subarray/slice 用原生（species=Buf，返回 Buf 视图/拷贝）——不要覆写！
    dv(off) { return new DataView(this.buffer, this.byteOffset + off); }
    readUInt16LE(o) { return this.dv(o).getUint16(0, true); }
    readUInt32LE(o) { return this.dv(o).getUint32(0, true); }
    readInt32LE(o) { return this.dv(o).getInt32(0, true); }
    writeUInt16LE(v, o) { this.dv(o).setUint16(0, v & 0xffff, true); }
    writeUInt32LE(v, o) { this.dv(o).setUint32(0, v >>> 0, true); }
    readFloatLE(o) { return this.dv(o).getFloat32(0, true); }
    writeFloatLE(v, o) { this.dv(o).setFloat32(0, v, true); }
    readDoubleLE(o) { return this.dv(o).getFloat64(0, true); }
    toString(enc) {
        if (enc === 'latin1' || enc === 'binary') {
            var s = '';
            for (var i = 0; i < this.length; i++) s += String.fromCharCode(this[i]);
            return s;
        }
        return utf8Decode(this);
    }
}
var __Buffer = Buf;

var __b64Decode = function (s) {
    var CH = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var table = {};
    for (var i = 0; i < CH.length; i++) table[CH[i]] = i;
    // 先在 '=' 处截断再清理 —— 不能先把 '=' 剥掉再算长度，否则尾部 padding 组
    // 会被当成满组，输出少 1~2 字节（zip 的 EOCD 正好在尾部，直接 EOCD not found）
    s = String(s);
    var eq = s.indexOf('=');
    if (eq >= 0) s = s.slice(0, eq);
    s = s.replace(/[^A-Za-z0-9+/]/g, '');
    var len = s.length;
    var rem = len % 4;
    var outLen = ((len - rem) / 4) * 3 + (rem === 2 ? 1 : rem === 3 ? 2 : 0);
    var out = new Uint8Array(outLen);
    var o = 0, acc = 0, bits = 0;
    for (var j = 0; j < len; j++) {
        acc = (acc << 6) | table[s[j]];
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            if (o < outLen) out[o++] = (acc >> bits) & 0xff;
            acc &= (1 << bits) - 1;
        }
    }
    // 返回 Buf：zip.js 的 readUInt16LE 等 Buffer 方法依赖它（裸 Uint8Array 没有）
    return new Buf(out);
};

var __b64Encode = function (u8) {
    var CH = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var out = '';
    for (var i = 0; i < u8.length; i += 3) {
        var b0 = u8[i], b1 = i + 1 < u8.length ? u8[i + 1] : 0, b2 = i + 2 < u8.length ? u8[i + 2] : 0;
        out += CH[b0 >> 2] + CH[((b0 & 3) << 4) | (b1 >> 4)];
        out += i + 1 < u8.length ? CH[((b1 & 15) << 2) | (b2 >> 6)] : '=';
        out += i + 2 < u8.length ? CH[b2 & 63] : '=';
    }
    return out;
};

var __mods = {};
function __define(name, fn) { var m = { exports: {} }; fn.call(m.exports, m, m.exports, function (p) { return __mods[String(p).replace('./', '')].exports; }, __Buffer); __mods[name] = m; }
__define('postcard', function (module, exports, require, Buffer) {

// Postcard 编解码（对齐 AidokuRunner 的 Swift 实现与 aidoku-rs 的 wire 格式）
// 规则：struct = 字段序连续编码（无 key）；Option = 0x00/0x01+值；
//       String/Vec = LEB128 varint 长度 + 内容；i32/i64 = zigzag varint；
//       u8 = 单字节；u16/u32/u64 = varint；f32/f64 = LE IEEE754；bool = 单字节；
//       enum = varint tag（小值即单字节）；HashMap = varint 长度 + (key+value)*n

'use strict';

function zigzagEncode(n) {
  // i64 zigzag -> u64 (BigInt)
  const b = BigInt(n);
  return (b << 1n) ^ (b >> 63n);
}

function zigzagDecode(u) {
  const b = BigInt.asIntN(64, BigInt.asUintN(64, u));
  return Number((b >> 1n) ^ -(b & 1n));
}

class Encoder {
  constructor() { this.buf = []; }

  push(b) { this.buf.push(b & 0xff); }

  bytes(a) { for (const x of a) this.push(x); }

  varint(n) { // n: Number (<=2^53) or BigInt
    let v = typeof n === 'bigint' ? n : BigInt(n);
    for (;;) {
      const byte = Number(v & 0x7fn);
      v >>= 7n;
      if (v === 0n) { this.push(byte); break; }
      this.push(byte | 0x80);
    }
  }

  i32(v) { this.varint(BigInt.asUintN(64, zigzagEncode(v))); }
  i64(v) { this.varint(BigInt.asUintN(64, zigzagEncode(v))); }
  u8(v) { this.push(v); }
  u16(v) { this.varint(v); }
  u32(v) { this.varint(v); }
  u64(v) { this.varint(v); }
  bool(v) { this.push(v ? 1 : 0); }
  string(s) {
    const utf8 = Buffer.from(s, 'utf8');
    this.varint(utf8.length);
    this.bytes(utf8);
  }
  f32(v) {
    const b = Buffer.alloc(4); b.writeFloatLE(v, 0); this.bytes(b);
  }
  f64(v) {
    const b = Buffer.alloc(8); b.writeDoubleLE(v, 0); this.bytes(b);
  }
  opt(someFn) {
    if (someFn === null || someFn === undefined) { this.push(0); }
    else { this.push(1); someFn(); }
  }
  seq(arr, itemFn) {
    this.varint(arr.length);
    for (const x of arr) itemFn(x);
  }
  map(m, kvFn) {
    const keys = [...m.keys()];
    this.varint(keys.length);
    for (const k of keys) kvFn(k, m.get(k));
  }
  data() { return Buffer.from(this.buf); }
}

class Decoder {
  constructor(buf) {
    this.buf = buf instanceof Buffer ? buf : Buffer.from(buf);
    this.pos = 0;
  }

  byte() {
    if (this.pos >= this.buf.length) throw new Error('postcard: EOF');
    return this.buf[this.pos++];
  }

  varint() {
    let result = 0n, shift = 0n;
    for (;;) {
      const b = this.byte();
      result |= BigInt(b & 0x7f) << shift;
      if ((b & 0x80) === 0) break;
      shift += 7n;
    }
    return result;
  }

  u8() { return this.byte(); }
  u32() { return Number(this.varint()); }
  u64() { return this.varint(); }
  i32() { return zigzagDecode(this.varint()); }
  i64() { return zigzagDecode(this.varint()); }
  bool() { return this.byte() !== 0; }
  string() {
    const len = Number(this.varint());
    const s = this.buf.slice(this.pos, this.pos + len).toString('utf8');
    this.pos += len;
    return s;
  }
  f32() {
    const v = this.buf.readFloatLE(this.pos); this.pos += 4; return v;
  }
  f64() {
    const v = this.buf.readDoubleLE(this.pos); this.pos += 8; return v;
  }
  opt() { return this.byte() !== 0; }
  seq() { return Number(this.varint()); }
  map() { return Number(this.varint()); }
  take(n) {
    const b = this.buf.slice(this.pos, this.pos + n);
    this.pos += n;
    return b;
  }
  eof() { return this.pos >= this.buf.length; }
}

// ---------- 解码：Aidoku 模型（按 aidoku-rs structs/mod.rs 字段序） ----------

function decodeManga(d) {
  const m = {};
  m.key = d.string();
  m.title = d.string();
  m.cover = d.opt() ? d.string() : null;
  m.artists = d.opt() ? d.seq() && Array.from({length: 0}, () => null) : null; // placeholder
  return m;
}

// 完整手写解码
function decManga(d) {
  const m = {};
  m.key = d.string();
  m.title = d.string();
  m.cover = d.opt() ? d.string() : null;
  m.artists = d.opt() ? decStrList(d) : null;
  m.authors = d.opt() ? decStrList(d) : null;
  m.description = d.opt() ? d.string() : null;
  m.url = d.opt() ? d.string() : null;
  m.tags = d.opt() ? decStrList(d) : null;
  m.status = d.u8();
  m.contentRating = d.u8();
  m.viewer = d.u8();
  m.updateStrategy = d.u8();
  m.nextUpdateTime = d.opt() ? d.i64() : null;
  m.chapters = d.opt() ? decChapterList(d) : null;
  return m;
}

function decStrList(d) {
  const n = d.seq();
  const out = [];
  for (let i = 0; i < n; i++) out.push(d.string());
  return out;
}

function decChapterList(d) {
  const n = d.seq();
  const out = [];
  for (let i = 0; i < n; i++) out.push(decChapter(d));
  return out;
}

function decChapter(d) {
  const c = {};
  c.key = d.string();
  c.title = d.opt() ? d.string() : null;
  c.chapterNumber = d.opt() ? d.f32() : null;
  c.volumeNumber = d.opt() ? d.f32() : null;
  c.dateUploaded = d.opt() ? d.i64() : null;
  c.scanlators = d.opt() ? decStrList(d) : null;
  c.url = d.opt() ? d.string() : null;
  c.language = d.opt() ? d.string() : null;
  c.thumbnail = d.opt() ? d.string() : null;
  c.locked = d.bool();
  return c;
}

function decMangaPageResult(d) {
  const n = d.seq();
  const entries = [];
  for (let i = 0; i < n; i++) entries.push(decManga(d));
  return { entries, hasNextPage: d.bool() };
}

const PAGE_URL = 0, PAGE_TEXT = 1, PAGE_IMAGE = 2, PAGE_ZIP = 3;

function decPageContent(d) {
  const tag = d.u32();
  if (tag === PAGE_URL) {
    const url = d.string();
    const context = d.opt() ? decStrMap(d) : null;
    return { type: 'url', url, context };
  } else if (tag === PAGE_TEXT) {
    return { type: 'text', text: d.string() };
  } else if (tag === PAGE_IMAGE) {
    return { type: 'image', imageRef: d.i32() };
  } else if (tag === PAGE_ZIP) {
    return { type: 'zip', url: d.string(), path: d.string() };
  }
  throw new Error('PageContent tag ' + tag);
}

function decStrMap(d) {
  const n = d.map();
  const m = {};
  for (let i = 0; i < n; i++) {
    const k = d.string();
    m[k] = d.string();
  }
  return m;
}

function decPage(d) {
  const p = {};
  p.content = decPageContent(d);
  p.thumbnail = d.opt() ? d.string() : null;
  p.hasDescription = d.bool();
  p.description = d.opt() ? d.string() : null;
  return p;
}

function decPageList(d) {
  const n = d.seq();
  const out = [];
  for (let i = 0; i < n; i++) out.push(decPage(d));
  return out;
}

// Filter 解码（Rust 手工 Serialize：opt id + opt title + opt hide + type 字符串 + 分支字段）
function decFilter(d) {
  const f = {};
  f.id = d.opt() ? d.string() : null;
  f.title = d.opt() ? d.string() : null;
  f.hideFromHeader = d.opt() ? d.bool() : null;
  const type = d.string();
  f.type = type;
  if (type === 'text') {
    f.placeholder = d.opt() ? d.string() : null;
  } else if (type === 'sort') {
    f.canAscend = d.opt() ? d.bool() : null;      // Some(can_ascend)
    f.options = decStrList(d);
    f.defaultValue = d.opt() ? decSortDefault(d) : null;
  } else if (type === 'check') {
    f.name = d.opt() ? d.string() : null;
    f.canExclude = d.opt() ? d.bool() : null;     // Some(can_exclude)
    f.defaultValue = d.opt() ? d.bool() : null;
  } else if (type === 'select') {
    f.isGenre = d.opt() ? d.bool() : null;
    f.usesTagStyle = d.opt() ? d.bool() : null;
    f.options = decStrList(d);
    f.ids = d.opt() ? decStrList(d) : null;
    f.defaultValue = d.opt() ? d.string() : null;
  } else if (type === 'multi-select') {
    f.isGenre = d.opt() ? d.bool() : null;
    f.canExclude = d.opt() ? d.bool() : null;
    f.usesTagStyle = d.opt() ? d.bool() : null;
    f.options = decStrList(d);
    f.ids = d.opt() ? decStrList(d) : null;
    f.defaultIncluded = d.opt() ? decStrList(d) : null;
    f.defaultExcluded = d.opt() ? decStrList(d) : null;
  } else if (type === 'note') {
    f.text = d.string();
  } else if (type === 'range') {
    f.min = d.opt() ? d.f32() : null;
    f.max = d.opt() ? d.f32() : null;
    f.decimal = d.opt() ? d.bool() : null;
  } else {
    throw new Error('unknown filter type ' + type);
  }
  return f;
}

function decSortDefault(d) {
  return { index: d.i32(), ascending: d.bool() };
}

function decFilterList(d) {
  const n = d.seq();
  const out = [];
  for (let i = 0; i < n; i++) out.push(decFilter(d));
  return out;
}

function decListing(d) {
  return { id: d.string(), name: d.string(), kind: d.u8() };
}

function decListingList(d) {
  const n = d.seq();
  const out = [];
  for (let i = 0; i < n; i++) out.push(decListing(d));
  return out;
}

// ---------- 编码：传给 wasm 的参数 ----------

// FilterValue（Rust enum tag 0-5 + payload；Swift 端 encode 同构）
const FV_TEXT = 0, FV_SORT = 1, FV_CHECK = 2, FV_SELECT = 3, FV_MULTISELECT = 4, FV_RANGE = 5;

function encFilterValue(e, fv) {
  if (fv.type === 'text') {
    e.u8(FV_TEXT); e.string(fv.id); e.string(fv.value);
  } else if (fv.type === 'sort') {
    e.u8(FV_SORT); e.string(fv.id); e.i32(fv.index); e.bool(fv.ascending);
  } else if (fv.type === 'check') {
    e.u8(FV_CHECK); e.string(fv.id); e.i32(fv.value);
  } else if (fv.type === 'select') {
    e.u8(FV_SELECT); e.string(fv.id); e.string(fv.value);
  } else if (fv.type === 'multiselect') {
    e.u8(FV_MULTISELECT); e.string(fv.id); e.seq(fv.included, (x) => e.string(x)); e.seq(fv.excluded, (x) => e.string(x));
  } else if (fv.type === 'range') {
    e.u8(FV_RANGE); e.string(fv.id);
    e.opt(fv.from !== undefined && fv.from !== null ? () => e.f32(fv.from) : null);
    e.opt(fv.to !== undefined && fv.to !== null ? () => e.f32(fv.to) : null);
  } else {
    throw new Error('unknown filter value type ' + fv.type);
  }
}

function encFilterValues(e, fvs) {
  e.seq(fvs || [], (fv) => encFilterValue(e, fv));
}

function encListing(e, listing) {
  e.string(listing.id);
  e.string(listing.name);
  e.u8(listing.kind || 0);
}

// Manga/Chapter 编码（get_manga_update 入参；源内反序列化）
function encChapter(e, c) {
  e.string(c.key);
  e.opt(c.title != null ? () => e.string(c.title) : null);
  e.opt(c.chapterNumber != null ? () => e.f32(c.chapterNumber) : null);
  e.opt(c.volumeNumber != null ? () => e.f32(c.volumeNumber) : null);
  e.opt(c.dateUploaded != null ? () => e.i64(c.dateUploaded) : null);
  e.opt(c.scanlators != null ? () => e.seq(c.scanlators, (x) => e.string(x)) : null);
  e.opt(c.url != null ? () => e.string(c.url) : null);
  e.opt(c.language != null ? () => e.string(c.language) : null);
  e.opt(c.thumbnail != null ? () => e.string(c.thumbnail) : null);
  e.bool(c.locked || false);
}

function encManga(e, m) {
  e.string(m.key);
  e.string(m.title);
  e.opt(m.cover != null ? () => e.string(m.cover) : null);
  e.opt(m.artists != null ? () => e.seq(m.artists, (x) => e.string(x)) : null);
  e.opt(m.authors != null ? () => e.seq(m.authors, (x) => e.string(x)) : null);
  e.opt(m.description != null ? () => e.string(m.description) : null);
  e.opt(m.url != null ? () => e.string(m.url) : null);
  e.opt(m.tags != null ? () => e.seq(m.tags, (x) => e.string(x)) : null);
  e.u8(m.status || 0);
  e.u8(m.contentRating || 0);
  e.u8(m.viewer || 0);
  e.u8(m.updateStrategy || 0);
  e.opt(m.nextUpdateTime != null ? () => e.i64(m.nextUpdateTime) : null);
  e.opt(m.chapters != null ? () => e.seq(m.chapters, (c) => encChapter(e, c)) : null);
}

// Response（process_page_image 入参；这里主要用于 get_image_request 后的场景）
function encResponse(e, r) {
  e.u32(r.code || 0);
  e.map(r.headers instanceof Map ? r.headers : new Map(Object.entries(r.headers || {})), (k, v) => { e.string(k); e.string(v); });
  // request
  e.opt(r.request && r.request.url != null ? () => e.string(r.request.url) : null);
  e.map(r.request && r.request.headers instanceof Map ? r.request.headers : new Map(Object.entries((r.request && r.request.headers) || {})), (k, v) => { e.string(k); e.string(v); });
  e.i32(r.image || 0);
}

module.exports = {
  Encoder, Decoder,
  zigzagEncode, zigzagDecode,
  decManga, decChapter, decMangaPageResult, decPage, decPageList,
  decFilter, decFilterList, decListing, decListingList, decStrList, decStrMap,
  encFilterValues, encListing, encManga, encChapter, encResponse,
};


});
__define('zip', function (module, exports, require, Buffer) {

// 最小 ZIP 读取器（.aix 源包）+ 纯 JS inflate（deflate 解压，puff 风格）
'use strict';

// ---------------- inflate ----------------

const MAXBITS = 15;
const MAXLCODES = 286, MAXDCODES = 30, MAXCODES = MAXLCODES + MAXDCODES;
const FIXLCODES = 288;

function buildHuffman(lengths, n) {
  // 返回 {count:[], symbol:[]}（puff 构建法）
  const count = new Array(MAXBITS + 1).fill(0);
  for (let i = 0; i < n; i++) count[lengths[i]]++;
  if (count[0] === n) return null; // no codes
  // over-subscribed 检查：left = 1; for len: left<<=1; left-=count[len]; left<0 → over-subscribed
  let left = 1;
  for (let len = 1; len <= MAXBITS; len++) {
    left <<= 1;
    left -= count[len];
    if (left < 0) throw new Error('over-subscribed huffman');
  }
  const symbol = new Array(n);
  const offs = new Array(MAXBITS + 2).fill(0);
  for (let len = 1; len < MAXBITS; len++) offs[len + 1] = offs[len] + count[len];
  for (let sym = 0; sym < n; sym++) {
    if (lengths[sym] !== 0) symbol[offs[lengths[sym]]++] = sym;
  }
  return { count, symbol };
}

class BitReader {
  constructor(buf) {
    this.buf = buf;
    this.pos = 0;
    this.bitcnt = 0;
    this.bitbuf = 0;
  }
  need(n) {
    while (this.bitcnt < n) {
      this.bitbuf |= (this.buf[this.pos++] || 0) << this.bitcnt;
      this.bitcnt += 8;
    }
  }
  bits(n) {
    if (n === 0) return 0;
    this.need(n);
    const val = this.bitbuf & ((1 << n) - 1);
    this.bitbuf >>>= n;
    this.bitcnt -= n;
    return val;
  }
  decode(h) {
    let code = 0, first = 0, index = 0;
    for (let len = 1; len <= MAXBITS; len++) {
      code |= this.bits(1);
      const count = h.count[len];
      if (code - count < first) return h.symbol[index + (code - first)];
      index += count;
      first += count;
      first <<= 1;
      code <<= 1;
    }
    throw new Error('invalid huffman code');
  }
}

const LENS = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258];
const LEXT = [0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0];
const DISTS = [1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577];
const DEXT = [0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13];

function decodeLength(br, sym) {
  return LENS[sym - 257] + br.bits(LEXT[sym - 257]);
}
function decodeDist(br, sym) {
  return DISTS[sym] + br.bits(DEXT[sym]);
}

const LORDER = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15];

function codes(br, out, lenc, distc) {
  for (;;) {
    const sym = br.decode(lenc);
    if (sym < 256) {
      out.push(sym);
    } else if (sym === 256) {
      return;
    } else {
      const len = decodeLength(br, sym);
      const dsym = br.decode(distc);
      const dist = decodeDist(br, dsym);
      if (dist > out.length) throw new Error('distance too far');
      const start = out.length - dist;
      for (let i = 0; i < len; i++) out.push(out[start + i]);
    }
  }
}

function stored(br, out) {
  // 对齐字节：丢弃 bitbuf 中剩余的位（puff 做法：直接清零 bitbuf/bitcnt，pos 不动）
  br.bitbuf = 0;
  br.bitcnt = 0;
  const len = br.buf[br.pos] | (br.buf[br.pos + 1] << 8);
  br.pos += 4; // LEN + NLEN
  for (let i = 0; i < len; i++) out.push(br.buf[br.pos++] || 0);
}

function fixed(br, out) {
  const lengths = new Array(FIXLCODES);
  let sym = 0;
  for (; sym < 144; sym++) lengths[sym] = 8;
  for (; sym < 256; sym++) lengths[sym] = 9;
  for (; sym < 280; sym++) lengths[sym] = 7;
  for (; sym < FIXLCODES; sym++) lengths[sym] = 8;
  const lenc = buildHuffman(lengths, FIXLCODES);
  const distc = buildHuffman(new Array(MAXDCODES).fill(5), MAXDCODES);
  codes(br, out, lenc, distc);
}

function dynamic(br, out) {
  const nlen = br.bits(5) + 257;
  const ndist = br.bits(5) + 1;
  const ncode = br.bits(4) + 4;
  const lengths = new Array(MAXCODES).fill(0);
  for (let i = 0; i < ncode; i++) lengths[LORDER[i]] = br.bits(3);
  // puff: construct(&lencode, lengths, 19) —— 传完整 19 个符号（按 LORDER 乱序写入，不能截断）
  const lenc = buildHuffman(lengths.slice(0, 19), 19);
  // decode code lengths
  for (let i = 0; i < nlen + ndist;) {
    let sym = br.decode(lenc);
    if (sym < 16) {
      lengths[i++] = sym;
    } else {
      let len = 0;
      if (sym === 16) {
        if (i === 0) throw new Error('repeat with no previous');
        len = lengths[i-1];
        sym = 3 + br.bits(2);
      } else if (sym === 17) {
        sym = 3 + br.bits(3);
      } else {
        sym = 11 + br.bits(7);
      }
      while (sym--) lengths[i++] = len;
    }
  }
  if (lengths[256] === 0) throw new Error('no end-of-block');
  const lc = buildHuffman(lengths.slice(0, nlen), nlen);
  const dc = buildHuffman(lengths.slice(nlen, nlen + ndist), ndist);
  codes(br, out, lc, dc);
}

function inflate(buf) {
  const br = new BitReader(buf);
  const out = [];
  let last;
  do {
    last = br.bits(1);
    const type = br.bits(2);
    if (type === 0) stored(br, out);
    else if (type === 1) fixed(br, out);
    else if (type === 2) dynamic(br, out);
    else throw new Error('invalid block type');
  } while (!last);
  return Buffer.from(out);
}

// ---------------- zip reader ----------------

function readZip(buf) {
  // 从尾部找 EOCD
  let eocd = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 22 - 65536); i--) {
    if (buf[i] === 0x50 && buf[i+1] === 0x4b && buf[i+2] === 0x05 && buf[i+3] === 0x06) {
      eocd = i; break;
    }
  }
  if (eocd < 0) throw new Error('zip: EOCD not found');
  const cdCount = buf.readUInt16LE(eocd + 10);
  const cdOffset = buf.readUInt32LE(eocd + 16);
  const entries = {};
  let p = cdOffset;
  for (let i = 0; i < cdCount; i++) {
    if (!(buf[p] === 0x50 && buf[p+1] === 0x4b && buf[p+2] === 0x01)) throw new Error('zip: bad central dir');
    const method = buf.readUInt16LE(p + 10);
    const compSize = buf.readUInt32LE(p + 20);
    const nameLen = buf.readUInt16LE(p + 28);
    const extraLen = buf.readUInt16LE(p + 30);
    const commentLen = buf.readUInt16LE(p + 32);
    const lho = buf.readUInt32LE(p + 42);
    const name = buf.slice(p + 46, p + 46 + nameLen).toString('utf8');
    // local header
    const lhNameLen = buf.readUInt16LE(lho + 26);
    const lhExtraLen = buf.readUInt16LE(lho + 28);
    const dataStart = lho + 30 + lhNameLen + lhExtraLen;
    const raw = buf.slice(dataStart, dataStart + compSize);
    entries[name] = method === 0 ? Buffer.from(raw) : inflate(raw);
    p += 46 + nameLen + extraLen + commentLen;
  }
  return entries;
}

module.exports = { inflate, readZip };


});
__define('html', function (module, exports, require, Buffer) {

// HTML 解析器 + CSS 选择器（jsoup/SwiftSoup 兼容子集）
// DOM 节点：{type:'element'|'text'|'comment'|'data', tagName, attrs, children, parent}
// Document 即根 element。选择器支持：tag * .c #id [attr] [attr=v] [attr^=v] [attr$=v] [attr*=v]
// 后代 空格 / 直接子代 > / 相邻 + / 兄弟 ~ / 逗号分组
// :first-child :last-child :nth-child(n) :first-of-type :last-of-type :empty
// :contains(x) :containsOwn(x) :matches(re) :not(sel) :has(sel) :eq(n) :gt(n) :lt(n)

'use strict';

function decodeEntities(s) {
  return s
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
    .replace(/&#0?39;/g, "'").replace(/&apos;/g, "'")
    .replace(/&#x?[0-9a-fA-F]+;/g, (m) => {
      const num = m.startsWith('&#x') ? parseInt(m.slice(3, -1), 16) : parseInt(m.slice(2, -1), 10);
      return Number.isNaN(num) ? m : String.fromCodePoint(num);
    })
    .replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&');
}

function encodeEntities(s) {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

const VOID_TAGS = new Set(['area','base','br','col','embed','hr','img','input','link','meta','param','source','track','wbr']);
const RAW_TEXT_TAGS = new Set(['script', 'style']);

function makeElement(tagName, parent) {
  return { type: 'element', tagName: tagName.toLowerCase(), attrs: {}, children: [], parent: parent || null };
}

function makeText(text, parent) {
  return { type: 'text', text, parent: parent || null };
}

function parseHtml(str, baseUrl) {
  const root = makeElement('#document', null);
  root.baseUrl = baseUrl || null;
  let cur = root;
  let i = 0;
  const len = str.length;
  const openStack = [root];

  const appendText = (raw) => {
    if (!raw) return;
    cur.children.push(makeText(raw, cur));
  };

  while (i < len) {
    const lt = str.indexOf('<', i);
    if (lt < 0) { appendText(decodeEntities(str.slice(i))); break; }
    if (lt > i) appendText(decodeEntities(str.slice(i, lt)));
    // comment / doctype
    if (str.startsWith('<!--', lt)) {
      const end = str.indexOf('-->', lt + 4);
      const node = { type: 'comment', text: str.slice(lt + 4, end < 0 ? len : end), parent: cur };
      cur.children.push(node);
      i = end < 0 ? len : end + 3;
      continue;
    }
    if (str.startsWith('<!', lt)) {
      const end = str.indexOf('>', lt);
      i = end < 0 ? len : end + 1;
      continue;
    }
    if (str.startsWith('</', lt)) {
      const end = str.indexOf('>', lt);
      const tag = str.slice(lt + 2, end < 0 ? len : end).trim().toLowerCase();
      // pop to matching open tag (容错：找不到就忽略)
      let idx = -1;
      for (let k = openStack.length - 1; k > 0; k--) {
        if (openStack[k].tagName === tag) { idx = k; break; }
      }
      if (idx > 0) openStack.length = idx;
      cur = openStack[openStack.length - 1];
      i = end < 0 ? len : end + 1;
      continue;
    }
    // start tag
    const tagMatch = /^<([a-zA-Z][a-zA-Z0-9:-]*)/.exec(str.slice(lt, lt + 64));
    if (!tagMatch) { appendText('&lt;'); i = lt + 1; continue; }
    const tag = tagMatch[1].toLowerCase();
    let p = lt + tagMatch[0].length;
    const el = makeElement(tag, cur);
    // attributes
    for (;;) {
      while (p < len && /\s/.test(str[p])) p++;
      if (p >= len) break;
      if (str[p] === '>' ) { p++; break; }
      if (str[p] === '/' && str[p+1] === '>') { p += 2; break; }
      const am = /^([^\s=/>]+)(?:\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]*)))?/.exec(str.slice(p));
      if (!am) { p++; continue; }
      const key = am[1].toLowerCase();
      const val = am[3] !== undefined ? am[3] : am[4] !== undefined ? am[4] : am[5] !== undefined ? am[5] : '';
      el.attrs[key] = decodeEntities(val);
      p += am[0].length;
    }
    cur.children.push(el);
    if (RAW_TEXT_TAGS.has(tag)) {
      // 原文内容直到闭合标签
      const closeRe = new RegExp('</' + tag + '\\s*>', 'i');
      const rest = str.slice(p);
      const m = closeRe.exec(rest);
      const content = m ? rest.slice(0, m.index) : rest;
      el.children.push({ type: 'data', text: content, parent: el });
      if (m) p += m.index + m[0].length; else p = len;
      i = p;
      continue;
    }
    if (!VOID_TAGS.has(tag)) {
      openStack.push(el);
      cur = el;
    }
    i = p;
  }
  return root;
}

// ---------------- DOM helpers（jsoup 语义） ----------------

function elementText(el) {
  let out = '';
  const walk = (n) => {
    if (n.type === 'text') out += n.text;
    else if (n.type === 'element') {
      if (n.tagName === 'br') out += ' ';
      n.children.forEach(walk);
    }
  };
  el.children.forEach(walk);
  return out.replace(/\s+/g, ' ').trim();
}

function ownText(el) {
  let out = '';
  for (const c of el.children) {
    if (c.type === 'text') out += c.text;
    else if (c.type === 'element' && c.tagName === 'br') out += ' ';
  }
  return out.replace(/\s+/g, ' ').trim();
}

function outerHtml(el) {
  if (el.type === 'text') return encodeEntities(el.text);
  if (el.type === 'comment') return '<!--' + el.text + '-->';
  if (el.type === 'data') return el.text;
  const attrs = Object.entries(el.attrs)
    .map(([k, v]) => v === '' ? ` ${k}` : ` ${k}="${encodeEntities(v)}"`)
    .join('');
  const inner = el.children.map(outerHtml).join('');
  return `<${el.tagName}${attrs}>${inner}</${el.tagName}>`;
}

function innerHtml(el) {
  return el.children.map(outerHtml).join('');
}

function resolveUrl(base, href) {
  if (!href) return '';
  try {
    if (/^https?:\/\//i.test(href)) return href;
    return new URL(href, base || undefined).toString();
  } catch (e) {
    return href;
  }
}

// ---------------- CSS 选择器 ----------------

function tokenizeSelector(sel) {
  // 输出：[ [ {combinator, simple} ], ... ]（逗号分组）
  const groups = [];
  let cur = [];
  let i = 0;
  const n = sel.length;
  let combinator = ' ';
  const readSimple = () => {
    let s = '';
    while (i < n) {
      const c = sel[i];
      if (c === '[') {
        const end = sel.indexOf(']', i);
        s += sel.slice(i, end + 1); i = end + 1;
      } else if (c === '(') {
        // 函数式伪类，括号内可能有引号
        let depth = 1, j = i + 1;
        while (j < n && depth > 0) {
          if (sel[j] === '(') depth++;
          else if (sel[j] === ')') depth--;
          j++;
        }
        s += sel.slice(i, j); i = j;
      } else if (/[\w\-*#.:]/.test(c)) {
        s += c; i++;
      } else break;
    }
    return s;
  };
  while (i < n) {
    const c = sel[i];
    if (c === ',') {
      if (cur.length) groups.push(cur);
      cur = []; combinator = ' '; i++;
      continue;
    }
    if (/\s/.test(c)) {
      if (cur.length) combinator = ' ';
      // 吞掉空白并检测 > + ~
      while (i < n && /\s/.test(sel[i])) i++;
      if (i < n && (sel[i] === '>' || sel[i] === '+' || sel[i] === '~')) {
        combinator = sel[i]; i++;
        while (i < n && /\s/.test(sel[i])) i++;
      }
      continue;
    }
    if (c === '>' || c === '+' || c === '~') {
      combinator = c; i++;
      while (i < n && /\s/.test(sel[i])) i++;
      continue;
    }
    const simple = readSimple();
    if (simple) {
      cur.push({ combinator: cur.length === 0 ? 'descendant-root' : combinator, simple: parseSimple(simple), raw: simple });
      combinator = ' ';
    } else {
      i++;
    }
  }
  if (cur.length) groups.push(cur);
  return groups;
}

function parseSimple(s) {
  // {tag, id, classes:[], attrs:[{name,op,value}], pseudos:[{name,arg}]}
  const out = { tag: null, id: null, classes: [], attrs: [], pseudos: [] };
  let i = 0;
  const n = s.length;
  while (i < n) {
    const c = s[i];
    if (c === '*') { i++; continue; }
    if (c === '#') {
      const m = /^#([\w-]+)/.exec(s.slice(i));
      out.id = m[1]; i += m[0].length;
    } else if (c === '.') {
      const m = /^\.([\w-]+)/.exec(s.slice(i));
      out.classes.push(m[1]); i += m[0].length;
    } else if (c === '[') {
      const end = s.indexOf(']', i);
      const body = s.slice(i + 1, end);
      const m = /^([\w-]+)(?:([*^$|~]?=)["']?(.*?)["']?)?$/.exec(body);
      if (m) out.attrs.push({ name: m[1].toLowerCase(), op: m[2] || null, value: m[3] });
      i = end + 1;
    } else if (c === ':') {
      const m = /^:([\w-]+)(?:\((.*)\))?$/.exec(s.slice(i)) || /^:([\w-]+)/.exec(s.slice(i));
      out.pseudos.push({ name: m[1].toLowerCase(), arg: m[2] });
      i += m[0].length;
    } else {
      const m = /^([\w-]+)/.exec(s.slice(i));
      if (m) { out.tag = m[1].toLowerCase(); i += m[0].length; }
      else i++;
    }
  }
  return out;
}

function matchesSimple(el, spec) {
  if (spec.tag && spec.tag !== '*' && el.tagName !== spec.tag) return false;
  if (spec.id && el.attrs.id !== spec.id) return false;
  for (const cls of spec.classes) {
    const cn = (el.attrs.class || '').split(/\s+/);
    if (!cn.includes(cls)) return false;
  }
  for (const a of spec.attrs) {
    const v = el.attrs[a.name];
    if (v === undefined) return false;
    if (a.op === '=') { if (v !== a.value) return false; }
    else if (a.op === '^=') { if (!v.startsWith(a.value)) return false; }
    else if (a.op === '$=') { if (!v.endsWith(a.value)) return false; }
    else if (a.op === '*=') { if (!v.includes(a.value)) return false; }
    else if (a.op === '~=') { if (!v.split(/\s+/).includes(a.value)) return false; }
    else if (a.op === '|=') { if (v !== a.value && !v.startsWith(a.value + '-')) return false; }
  }
  for (const ps of spec.pseudos) {
    const name = ps.name;
    const parent = el.parent;
    if (name === 'first-child') {
      if (!parent || parent.children.filter(x => x.type === 'element')[0] !== el) return false;
    } else if (name === 'last-child') {
      if (!parent) return false;
      const elems = parent.children.filter(x => x.type === 'element');
      if (elems[elems.length - 1] !== el) return false;
    } else if (name === 'nth-child') {
      if (!parent) return false;
      const elems = parent.children.filter(x => x.type === 'element');
      const idx = elems.indexOf(el);
      const arg = (ps.arg || '').trim();
      if (/^\d+$/.test(arg)) { if (idx + 1 !== parseInt(arg, 10)) return false; }
      else if (arg === 'odd') { if (idx % 2 !== 0) return false; }
      else if (arg === 'even') { if (idx % 2 !== 1) return false; }
      else {
        const m = /^([+-]?\d*)n([+-]\d+)?$/.exec(arg.replace(/\s+/g, ''));
        if (m) {
          const a = m[1] === '' || m[1] === '+' ? 1 : m[1] === '-' ? -1 : parseInt(m[1], 10);
          const b = m[2] ? parseInt(m[2], 10) : 0;
          const k = idx + 1 - b;
          if (a === 0) { if (k !== 0) return false; }
          else if (k % a !== 0 || k / a < 0) return false;
        }
      }
    } else if (name === 'first-of-type') {
      if (!parent) return false;
      const same = parent.children.filter(x => x.type === 'element' && x.tagName === el.tagName);
      if (same[0] !== el) return false;
    } else if (name === 'last-of-type') {
      if (!parent) return false;
      const same = parent.children.filter(x => x.type === 'element' && x.tagName === el.tagName);
      if (same[same.length - 1] !== el) return false;
    } else if (name === 'empty') {
      if (el.children.some(x => x.type === 'element' || (x.type === 'text' && x.text.trim()))) return false;
    } else if (name === 'contains' || name === 'containsown') {
      const t = (ps.arg || '').replace(/^["']|["']$/g, '');
      const text = name === 'contains' ? elementText(el) : ownText(el);
      if (!text.toLowerCase().includes(t.toLowerCase())) return false;
    } else if (name === 'matches') {
      const re = new RegExp(ps.arg.replace(/^["']|["']$/g, ''), 'i');
      if (!re.test(elementText(el))) return false;
    } else if (name === 'not') {
      const inner = parseSimple(ps.arg.replace(/^["']|["']$/g, ''));
      if (matchesSimple(el, inner)) return false;
    } else if (name === 'has') {
      const inner = ps.arg.replace(/^["']|["']$/g, '');
      if (selectFrom(el, inner).length === 0) return false;
    } else if (name === 'eq') {
      // 需要上下文（在 selectFrom 中处理）
    } else if (name === 'gt' || name === 'lt') {
      // 需要上下文
    } else if (name === 'root') {
      if (el.parent && el.parent.tagName !== '#document') return false;
    }
  }
  return true;
}

function matchCombinator(el, chain, idx) {
  // chain[idx] 是 {combinator, simple}；el 需匹配 simple spec，且按 combinator 向左匹配
  const spec = chain[idx].simple;
  if (!matchesSimple(el, spec)) return false;
  if (idx === 0) return true;
  const comb = chain[idx].combinator;
  const prev = chain[idx - 1];
  if (comb === ' ') { // descendant
    const prevSpec = prev.simple;
    let anc = el.parent;
    while (anc && anc.tagName !== '#document') {
      if (matchesSimple(anc, prevSpec) && matchCombinator(anc, chain, idx - 1)) return true;
      anc = anc.parent;
    }
    return false;
  }
  if (comb === '>' ) {
    const anc = el.parent;
    if (anc && anc.tagName !== '#document') return matchCombinator(anc, chain, idx - 1);
    return false;
  }
  if (comb === '+' || comb === '~') {
    if (!el.parent) return false;
    const elems = el.parent.children.filter(x => x.type === 'element');
    const pos = elems.indexOf(el);
    const prevSpec = prev.simple;
    if (comb === '+') {
      const prevEl = elems[pos - 1];
      return prevEl && matchesSimple(prevEl, prevSpec) && matchCombinator(prevEl, chain, idx - 1);
    }
    for (let k = pos - 1; k >= 0; k--) {
      if (matchesSimple(elems[k], prevSpec) && matchCombinator(elems[k], chain, idx - 1)) return true;
    }
    return false;
  }
  return false;
}

function collectDescendants(root, out) {
  for (const c of root.children) {
    if (c.type === 'element') {
      out.push(c);
      collectDescendants(c, out);
    }
  }
}

function selectFrom(scope, query) {
  const groups = tokenizeSelector(query);
  const results = [];
  const seen = new Set();
  const all = [];
  collectDescendants(scope, all);
  for (const chain of groups) {
    for (const el of all) {
      if (matchCombinator(el, chain, chain.length - 1)) {
        if (!seen.has(el)) { seen.add(el); results.push(el); }
      }
    }
  }
  // 文档序排序
  results.sort((a, b) => all.indexOf(a) - all.indexOf(b));
  // 处理 :eq/:gt/:lt（上下文伪类，按结果序号）
  const lastGroup = groups[0]; // 简化：仅支持单组中的位置伪类
  const posSpec = lastGroup[lastGroup.length - 1];
  const ps = posSpec && posSpec.simple.pseudos && posSpec.simple.pseudos.find(p => ['eq','gt','lt'].includes(p.name));
  if (ps) {
    const idx = parseInt(ps.arg, 10);
    if (ps.name === 'eq') return [results[idx]].filter(Boolean);
    if (ps.name === 'gt') return results.slice(idx + 1);
    if (ps.name === 'lt') return results.slice(0, idx);
  }
  return results;
}

// jsoup 风格包装
class Elements {
  constructor(list) { this.list = list || []; }
  get size() { return this.list.length; }
  select(q) { return new Elements(this.list.flatMap(e => selectFrom(e, q))); }
  first() { return this.list[0] || null; }
  last() { return this.list[this.list.length - 1] || null; }
  get(i) { return this.list[i] || null; }
  text() { return this.list.map(elementText).join(' ').replace(/\s+/g, ' ').trim(); }
  attr(k) { return this.list.length ? (this.list[0].attrs[k] ?? '') : ''; }
  each(fn) { this.list.forEach(fn); }
  isEmpty() { return this.list.length === 0; }
}

function wrap(node) {
  // 返回带便捷方法的对象
  return {
    node,
    get tagName() { return node.tagName; },
    attrs: node.attrs,
    children() {
      return new Elements(node.children.filter(c => c.type === 'element'));
    },
    childNodes() { return node.children.map(wrap); },
    select(q) { return new Elements(selectFrom(node, q)); },
    selectFirst(q) { return wrapOrNull(selectFrom(node, q)[0] || null); },
    text() { return elementText(node); },
    ownText() { return ownText(node); },
    attr(k) { return node.attrs[k] ?? ''; },
    hasAttr(k) { return node.attrs[k] !== undefined; },
    hasClass(c) { return (node.attrs.class || '').split(/\s+/).includes(c); },
    className() { return node.attrs.class || ''; },
    id() { return node.attrs.id || ''; },
    html() { return innerHtml(node); },
    outerHtml() { return outerHtml(node); },
    parent() { return node.parent ? wrap(node.parent) : null; },
    nextElementSibling() {
      const sib = node.parent ? node.parent.children.filter(c => c.type === 'element') : [];
      return wrapOrNull(sib[sib.indexOf(node) + 1] || null);
    },
    previousElementSibling() {
      const sib = node.parent ? node.parent.children.filter(c => c.type === 'element') : [];
      return wrapOrNull(sib[sib.indexOf(node) - 1] || null);
    },
    baseUrl: node.baseUrl,
    absUrl(k) { return resolveUrl(node.baseUrl, node.attrs[k] || ''); },
  };
}

function wrapOrNull(n) { return n ? wrap(n) : null; }

function parseDocument(html, baseUrl) {
  return wrap(parseHtml(html, baseUrl));
}

module.exports = { parseHtml, parseDocument, Elements, elementText, ownText, resolveUrl, wrap, selectFrom, innerHtml, outerHtml };


});
__define('runtime', function (module, exports, require, Buffer) {

// Aidoku 源运行时（JS 宿主实现）——对齐 AidokuRunner.swift 的协议
// 用法：const rt = await makeRuntime(wasmBytes, {net: httpSync, defaults: kvStore})
'use strict';

const PC = require('./postcard');
const { parseDocument, resolveUrl } = require('./html');

const ERRORS = {
  '-2': 'unimplemented',
  '-3': 'networkError',
  '-4': 'htmlError',
  '-5': 'jsError',
  '-6': 'canvasError',
  '-7': 'utf8Error',
  '-8': 'jsonParseError',
  '-9': 'deserializeError',
};

function makeRuntime(wasmBytes, host) {
  // host: { net(url, opts) -> {status, headers:Map, body:Buffer}, defaults: Map, print(str) }
  const store = { storage: new Map(), pointer: 1 };

  function storeItem(item) {
    const d = store.pointer++;
    store.storage.set(d, item);
    return d;
  }

  function storeEncodedBytes(bytes) { return storeItem(bytes); }

  function fetchStore(d) { return store.storage.get(d); }

  function setStore(d, item) { store.storage.set(d, item); }

  function removeStore(d) {
    store.storage.delete(d);
    if (store.storage.size === 0) store.pointer = 1;
  }

  let instance = null;
  let mem = null;

  const memory = () => instance.exports.memory;

  function memView() { return new DataView(memory().buffer); }

  function memBytes() { return new Uint8Array(memory().buffer); }

  function readString(offset, length) {
    return Buffer.from(memBytes().slice(offset, offset + length)).toString('utf8');
  }

  function readData(offset, length) {
    return Buffer.from(memBytes().slice(offset, offset + length));
  }

  function writeBytes(offset, bytes) {
    new Uint8Array(memory().buffer, offset, bytes.length).set(bytes);
  }

  function writeI32(offset, value) {
    memView().setInt32(offset, value, true);
  }

  const print = (s) => { if (host.print) host.print(s); else console.log('[aidoku]', s); };

  // ---------------- env ----------------
  const env = {
    abort() { /* 与 AidokuRunner 一致：空实现 */ },
    print(offset, length) {
      try { print(readString(offset, length)); } catch (e) {}
    },
    sleep(seconds) {
      // 同步阻塞（node 验证环境）；App 端空实现
      if (host.sleep) host.sleep(seconds * 1000);
    },
    send_partial_result(valuePointer) {
      // 增量结果（home）；验证环境忽略
      try {
        const mv = memView();
        const p = valuePointer >>> 0;
        const length = mv.getUint32(p, true);
        const data = readData(p + 8, length + 8);
        if (host.onPartialResult) host.onPartialResult(data);
      } catch (e) {}
    },
  };

  // ---------------- std ----------------
  const std = {
    destroy(descriptor) { removeStore(descriptor); },
    buffer_len(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      const bytes = item instanceof Buffer ? item : Buffer.from(String(item), 'utf8');
      return bytes.length;
    },
    read_buffer(descriptor, buffer, size) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      const bytes = item instanceof Buffer ? item : Buffer.from(String(item), 'utf8');
      if (size > bytes.length) return -2;
      writeBytes(buffer, bytes.slice(0, size));
      return 0;
    },
    current_date() { return Date.now() / 1000; },
    utc_offset() { return 0; },
    parse_date(stringPtr, stringLength, formatPtr, formatLength, localePtr, localeLength, tzPtr, tzLength) {
      // 简化：常见格式解析交给 Date.parse / 手工；验证版先支持 RFC 与时间戳
      try {
        const s = readString(stringPtr, stringLength);
        const t = Date.parse(s);
        if (!Number.isNaN(t)) return t / 1000;
        return -5;
      } catch (e) { return -5; }
    },
  };

  // ---------------- net ----------------
  function makeRequest(method) {
    return { method, url: null, headers: new Map(), body: null, timeout: null, response: null, responseData: null };
  }

  const METHODS = ['GET', 'OPTIONS', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE'];
  // AidokuRunner NetRequest.Method rawValue 顺序（GET=0..）——与 aidoku-rs 的 HttpMethod 一致
  const METHOD_ORDER = ['GET', 'OPTIONS', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE'];

  const net = {
    init(method) {
      const m = METHOD_ORDER[method] || 'GET';
      return storeItem(makeRequest(m));
    },
    set_url(descriptor, value, length) {
      const req = fetchStore(descriptor);
      if (!req || req.method === undefined) return -1;
      try { req.url = readString(value, length); return 0; } catch (e) { return -2; }
    },
    set_header(descriptor, key, keyLength, value, valueLength) {
      const req = fetchStore(descriptor);
      if (!req) return -1;
      try {
        req.headers.set(readString(key, keyLength), readString(value, valueLength));
        return 0;
      } catch (e) { return -2; }
    },
    set_body(descriptor, value, length) {
      const req = fetchStore(descriptor);
      if (!req) return -1;
      try { req.body = readData(value, length); return 0; } catch (e) { return -2; }
    },
    set_timeout(descriptor, value) {
      const req = fetchStore(descriptor);
      if (!req) return -1;
      req.timeout = value;
      return 0;
    },
    send(descriptor) {
      const req = fetchStore(descriptor);
      if (!req || req.method === undefined) return -1;
      if (!req.url) return -9;
      try {
        const r = host.net(req.url, {
          method: req.method,
          headers: req.headers,
          body: req.body,
          timeout: req.timeout,
        });
        req.response = r;
        req.responseData = r.body;
        setStore(descriptor, req);
        return r.status >= 1 ? 0 : -10;
      } catch (e) {
        print('net error: ' + e.message);
        return -10;
      }
    },
    send_all(descriptors, length) {
      const mv = memView();
      const ids = [];
      for (let i = 0; i < length; i++) ids.push(mv.getInt32(descriptors + i * 4, true));
      const errors = new Array(length).fill(0);
      ids.forEach((id, i) => {
        const req = fetchStore(id);
        if (!req || req.method === undefined) { errors[i] = -1; return; }
        if (!req.url) { errors[i] = -9; return; }
        try {
          const r = host.net(req.url, { method: req.method, headers: req.headers, body: req.body, timeout: req.timeout });
          req.response = r;
          req.responseData = r.body;
          setStore(id, req);
        } catch (e) { errors[i] = -10; }
      });
      for (let i = 0; i < length; i++) mv.setInt32(descriptors + i * 4, errors[i], true);
      return errors.every((x) => x === 0) ? 0 : -10;
    },
    data_len(descriptor) {
      const req = fetchStore(descriptor);
      if (!req || !req.responseData) return -7;
      return req.responseData.length;
    },
    read_data(descriptor, buffer, size) {
      const req = fetchStore(descriptor);
      if (!req || !req.responseData) return -7;
      if (size > req.responseData.length) return -6;
      writeBytes(buffer, req.responseData.slice(0, size));
      return 0;
    },
    get_image(descriptor) {
      const req = fetchStore(descriptor);
      if (!req || !req.responseData) return -7;
      return storeItem(req.responseData);
    },
    get_status_code(descriptor) {
      const req = fetchStore(descriptor);
      if (!req || !req.response) return -8;
      return req.response.status;
    },
    get_url(descriptor) {
      const req = fetchStore(descriptor);
      if (!req || !req.response) return -9;
      return storeItem(req.response.url || req.url || '');
    },
    get_header(descriptor, key, keyLength) {
      const req = fetchStore(descriptor);
      if (!req || !req.response) return -8;
      const v = req.response.headers.get ? req.response.headers.get(readString(key, keyLength))
        : req.response.headers.get(readString(key, keyLength));
      if (v === undefined || v === null) return -7;
      return storeItem(v);
    },
    html(descriptor) {
      const req = fetchStore(descriptor);
      if (!req || !req.responseData) return -7;
      let htmlText = req.responseData.toString('utf8');
      if (!htmlText) htmlText = req.responseData.toString('latin1');
      const doc = H.parseHtml(htmlText, req.response && req.response.url ? req.response.url : req.url);
      doc.baseUrl = req.response && req.response.url ? req.response.url : req.url;
      return storeItem(doc);
    },
    set_rate_limit() { /* 忽略 */ },
  };

  // ---------------- html ----------------
  // DOM 句柄统一存「原始 node」（或 node 数组）
  const H = require('./html');
  function nodeOf(item) { return item; }

  const htmlImports = {
    parse(htmlPtr, htmlLength, baseUrlPtr, baseUrlLength) {
      try {
        const text = readString(htmlPtr, htmlLength);
        const baseUrl = baseUrlLength > 0 ? readString(baseUrlPtr, baseUrlLength) : null;
        return storeItem(H.parseHtml(text, baseUrl));
      } catch (e) { return -3; }
    },
    parse_fragment(htmlPtr, htmlLength, baseUrlPtr, baseUrlLength) {
      try {
        const text = readString(htmlPtr, htmlLength);
        const baseUrl = baseUrlLength > 0 ? readString(baseUrlPtr, baseUrlLength) : null;
        return storeItem(H.parseHtml(text, baseUrl));
      } catch (e) { return -3; }
    },
    escape(textPtr, textLength) {
      return storeItem(readString(textPtr, textLength).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;'));
    },
    unescape(textPtr, textLength) {
      return storeItem(readString(textPtr, textLength)
        .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#0?39;/g, "'").replace(/&amp;/g, '&'));
    },
    kind(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      if (Array.isArray(item)) return 6;
      if (item.tagName === '#document') return 7;
      if (item.type === 'element') return 5;
      if (item.type === 'text') return 2;
      if (item.type === 'comment') return 4;
      if (item.type === 'data') return 3;
      return 1;
    },
    child_nodes(descriptor) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      return storeItem(item.children || []);
    },
    has_attr(descriptor, attrPtr, attrLength) {
      const item = fetchStore(descriptor);
      if (!item || item.attrs === undefined) return -1;
      return item.attrs[readString(attrPtr, attrLength)] !== undefined ? 1 : 0;
    },
    set_attr(descriptor, attrPtr, attrLength, valPtr, valLength) {
      const item = fetchStore(descriptor);
      if (!item || item.attrs === undefined) return -1;
      const k = readString(attrPtr, attrLength);
      const v = readString(valPtr, valLength);
      if (v === '') delete item.attrs[k]; else item.attrs[k] = v;
      return 0;
    },
    remove_attr(descriptor, attrPtr, attrLength) {
      const item = fetchStore(descriptor);
      if (!item || item.attrs === undefined) return -1;
      delete item.attrs[readString(attrPtr, attrLength)];
      return 0;
    },
    set_text(descriptor, textPtr, textLength) {
      const item = fetchStore(descriptor);
      if (!item || item.type !== 'element') return -1;
      item.children = [{ type: 'text', text: readString(textPtr, textLength), parent: item }];
      return 0;
    },
    set_html(descriptor, textPtr, textLength) {
      const item = fetchStore(descriptor);
      if (!item || item.type !== 'element') return -1;
      const inner = H.parseHtml(readString(textPtr, textLength), item.baseUrl);
      inner.children.forEach((c) => { c.parent = item; });
      item.children = inner.children;
      return 0;
    },
    prepend(descriptor, textPtr, textLength) {
      const item = fetchStore(descriptor);
      if (!item || item.type !== 'element') return -1;
      const inner = H.parseHtml(readString(textPtr, textLength), item.baseUrl);
      inner.children.forEach((c) => { c.parent = item; });
      item.children = inner.children.concat(item.children);
      return 0;
    },
    append(descriptor, textPtr, textLength) {
      const item = fetchStore(descriptor);
      if (!item || item.type !== 'element') return -1;
      const inner = H.parseHtml(readString(textPtr, textLength), item.baseUrl);
      inner.children.forEach((c) => { c.parent = item; });
      item.children = item.children.concat(inner.children);
      return 0;
    },
    children(descriptor) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      return storeItem(item.children ? item.children.filter((c) => c.type === 'element') : []);
    },
    base_uri(descriptor) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      return storeItem(item.baseUrl || '');
    },
    own_text(descriptor) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      return storeItem(H.ownText(item));
    },
    data(descriptor) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      if (item.type === 'data' || item.type === 'comment') return storeItem(item.text);
      const d = (item.children || []).find((c) => c.type === 'data' || c.type === 'text');
      return storeItem(d ? d.text : '');
    },
    id(descriptor) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      return storeItem(item.attrs.id || '');
    },
    tag_name(descriptor) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      return storeItem(item.tagName);
    },
    class_name(descriptor) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      return storeItem(item.attrs.class || '');
    },
    has_class(descriptor, classPtr, classLength) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      return (item.attrs.class || '').split(/\s+/).includes(readString(classPtr, classLength)) ? 1 : 0;
    },
    add_class(descriptor, classPtr, classLength) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      const cls = (item.attrs.class || '').split(/\s+/).filter(Boolean);
      cls.push(readString(classPtr, classLength));
      item.attrs.class = cls.join(' ');
      return 0;
    },
    remove_class(descriptor, classPtr, classLength) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      const c = readString(classPtr, classLength);
      item.attrs.class = (item.attrs.class || '').split(/\s+/).filter((x) => x !== c).join(' ');
      return 0;
    },
    first(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      const list = Array.isArray(item) ? item : null;
      if (!list || list.length === 0) return -5;
      return storeItem(list[0]);
    },
    last(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      const list = Array.isArray(item) ? item : null;
      if (!list || list.length === 0) return -5;
      return storeItem(list[list.length - 1]);
    },
    get(descriptor, index) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      const list = Array.isArray(item) ? item : null;
      if (!list || index < 0 || index >= list.length) return -5;
      return storeItem(list[index]);
    },
    size(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      if (Array.isArray(item)) return item.length;
      return 0;
    },
    parent(descriptor) {
      const item = fetchStore(descriptor);
      if (!item) return -1;
      if (!item.parent) return -5;
      return storeItem(item.parent);
    },
    siblings(descriptor) {
      const item = fetchStore(descriptor);
      if (!item || !item.parent) return -1;
      return storeItem(item.parent.children.filter((c) => c.type === 'element' && c !== item));
    },
    next(descriptor) {
      const item = fetchStore(descriptor);
      if (!item || !item.parent) return -1;
      const elems = item.parent.children.filter((c) => c.type === 'element');
      const next = elems[elems.indexOf(item) + 1];
      return next ? storeItem(next) : -5;
    },
    previous(descriptor) {
      const item = fetchStore(descriptor);
      if (!item || !item.parent) return -1;
      const elems = item.parent.children.filter((c) => c.type === 'element');
      const prev = elems[elems.indexOf(item) - 1];
      return prev ? storeItem(prev) : -5;
    },
    attr(descriptor, key, keyLength) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      const k = readString(key, keyLength);
      if (Array.isArray(item)) {
        if (item.length === 0) return -5;
        const v = item[0].attrs[k];
        return v !== undefined ? storeItem(v) : -5;
      }
      const v = item.attrs[k];
      return v !== undefined ? storeItem(v) : -5;
    },
    outer_html(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      if (Array.isArray(item)) return storeItem(item.map((x) => H.outerHtml(x)).join('\n'));
      return storeItem(H.outerHtml(item));
    },
    remove(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      const list = Array.isArray(item) ? item : [item];
      for (const n of list) {
        if (n.parent) {
          const idx = n.parent.children.indexOf(n);
          if (idx >= 0) n.parent.children.splice(idx, 1);
        }
      }
      return 0;
    },
    select(descriptor, query, queryLength) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      const q = readString(query, queryLength);
      if (host.debug) print('select("' + q.slice(0, 60) + '") on ' + (item.tagName || '?') + (item.attrs && item.attrs.class ? '.' + item.attrs.class : ''));
      try {
        if (Array.isArray(item)) {
          const all = [];
          for (const n of item) all.push(...H.selectFrom(n, q));
          return storeItem(all);
        }
        return storeItem(H.selectFrom(item, q));
      } catch (e) {
        print('select error: ' + e.message + '\n' + e.stack.split('\n').slice(0, 5).join('\n'));
        return -4;
      }
    },
    select_first(descriptor, query, queryLength) {
      const sel = htmlImports.select(descriptor, query, queryLength);
      if (sel < 0) return sel;
      const list = fetchStore(sel);
      removeStore(sel);
      if (!list || list.length === 0) return -5;
      return storeItem(list[0]);
    },
    text(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      if (Array.isArray(item)) {
        return storeItem(item.map((x) => H.elementText(x)).join(' ').replace(/\s+/g, ' ').trim());
      }
      if (item.type === 'text') return storeItem(item.text.trim());
      return storeItem(H.elementText(item));
    },
    untrimmed_text(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      function raw(n) {
        let out = '';
        const walk = (x) => { if (x.type === 'text') out += x.text; else if (x.type === 'element') x.children.forEach(walk); };
        n.children.forEach(walk);
        return out;
      }
      if (Array.isArray(item)) return storeItem(item.map(raw).join(' '));
      if (item.type === 'text') return storeItem(item.text);
      return storeItem(raw(item));
    },
    html(descriptor) {
      const item = fetchStore(descriptor);
      if (item === undefined) return -1;
      if (Array.isArray(item)) return storeItem(item.map((x) => H.innerHtml(x)).join('\n'));
      return storeItem(H.innerHtml(item));
    },
  };

  // ---------------- defaults ----------------
  const defaults = {
    get(keyPtr, length) {
      const key = readString(keyPtr, length);
      const v = host.defaults.get(key);
      if (v === undefined || v === null) return -2;
      const e = new PC.Encoder();
      if (typeof v === 'boolean') e.bool(v);
      else if (typeof v === 'number' && Number.isInteger(v)) e.i32(v);
      else if (typeof v === 'number') e.f32(v);
      else if (typeof v === 'string') e.string(v);
      else if (Array.isArray(v)) e.seq(v, (x) => e.string(x));
      else return -2;
      return storeItem(e.data());
    },
    set(keyPtr, length, valueKind, valuePointer) {
      try {
        const key = readString(keyPtr, length);
        const mv = memView();
        const p = valuePointer >>> 0;
        const len = mv.getUint32(p, true);
        const data = readData(p + 8, len - 8);
        let value = null;
        const d = new PC.Decoder(data);
        switch (valueKind) {
          case 0: value = data; break;          // data
          case 1: value = d.bool(); break;      // bool
          case 2: value = d.i32(); break;       // int
          case 3: value = d.f32(); break;       // float
          case 4: value = d.string(); break;    // string
          case 5: {                             // stringArray
            const n = d.seq(); value = [];
            for (let i = 0; i < n; i++) value.push(d.string());
            break;
          }
          case 6: value = null; break;          // null
          default: return -2;
        }
        host.defaults.set(key, value);
        return 0;
      } catch (e) { return -4; }
    },
  };

  // ---------------- 链接 imports ----------------
  const imports = { env, std, net, html: htmlImports, defaults, js: {}, canvas: {} };
  // 源可能还 import js/canvas —— 未实现的给抛错 stub
  const mod = new WebAssembly.Module(wasmBytes);
  for (const imp of WebAssembly.Module.imports(mod)) {
    if (!imports[imp.module]) imports[imp.module] = {};
    if (!imports[imp.module][imp.name]) {
      imports[imp.module][imp.name] = () => { throw new Error('unimplemented import ' + imp.module + '.' + imp.name); };
    }
  }

  instance = new WebAssembly.Instance(mod, imports);
  mem = instance.exports.memory;

  // start
  if (instance.exports.start) instance.exports.start();

  // ---------------- Runner API ----------------

  function handleResult(result) {
    if (result < 0) {
      const known = ERRORS[String(result)];
      throw new Error(known ? 'source error: ' + known : 'source error: missingResult(' + result + ')');
    }
    const pointer = result >>> 0;
    const mv = memView();
    const length = mv.getUint32(pointer, true);
    if (length === 0xffffffff) {
      const stringLength = mv.getUint32(pointer + 8, true) - 12;
      const message = readString(pointer + 12, stringLength);
      instance.exports.free_result(result);
      throw new Error('source message: ' + message);
    }
    const data = readData(pointer + 8, length - 8);
    instance.exports.free_result(result);
    return data;
  }

  function call(name, ...args) {
    const fn = instance.exports[name];
    if (!fn) throw new Error('unimplemented: ' + name);
    return handleResult(fn(...args));
  }

  return {
    exports: instance.exports,
    getBaseUrl() {
      if (!instance.exports.get_base_url) return null;
      return PC.Decoder ? new PC.Decoder(call('get_base_url')).string() : null;
    },
    getSearchMangaList(query, page, filters) {
      const qh = storeItem(Buffer.from(query || '', 'utf8'));
      const e = new PC.Encoder();
      PC.encFilterValues(e, filters || []);
      const fh = storeItem(e.data());
      const d = new PC.Decoder(call('get_search_manga_list', qh, page, fh));
      removeStore(qh); removeStore(fh);
      return PC.decMangaPageResult(d);
    },
    getMangaList(listing, page) {
      const e = new PC.Encoder();
      PC.encListing(e, listing);
      const lh = storeItem(e.data());
      const d = new PC.Decoder(call('get_manga_list', lh, page));
      removeStore(lh);
      return PC.decMangaPageResult(d);
    },
    getMangaUpdate(manga, needsDetails, needsChapters) {
      const e = new PC.Encoder();
      PC.encManga(e, manga);
      const mh = storeItem(e.data());
      const d = new PC.Decoder(call('get_manga_update', mh, needsDetails ? 1 : 0, needsChapters ? 1 : 0));
      removeStore(mh);
      return PC.decManga(d);
    },
    getPageList(manga, chapter) {
      const e1 = new PC.Encoder(); PC.encManga(e1, { ...manga, chapters: null });
      const mh = storeItem(e1.data());
      const e2 = new PC.Encoder(); PC.encChapter(e2, chapter);
      const ch = storeItem(e2.data());
      const d = new PC.Decoder(call('get_page_list', mh, ch));
      removeStore(mh); removeStore(ch);
      return PC.decPageList(d);
    },
    getHome() {
      if (!instance.exports.get_home) throw new Error('unimplemented: get_home');
      const d = new PC.Decoder(call('get_home'));
      return d; // Home 结构复杂，验证阶段返回原始 Decoder
    },
    getFilters() {
      if (!instance.exports.get_filters) return [];
      return PC.decFilterList(new PC.Decoder(call('get_filters')));
    },
    getListings() {
      if (!instance.exports.get_listings) return [];
      return PC.decListingList(new PC.Decoder(call('get_listings')));
    },
    getImageRequest(url, context) {
      if (!instance.exports.get_image_request) return null;
      const uh = storeItem(Buffer.from(url, 'utf8'));
      let ch = -1;
      if (context) {
        const e = new PC.Encoder();
        // PageContext = HashMap<String,String>
        const entries = Object.entries(context);
        e.varint(entries.length);
        for (const [k, v] of entries) { e.string(k); e.string(v); }
        ch = storeItem(e.data());
      }
      const d = new PC.Decoder(call('get_image_request', uh, ch));
      removeStore(uh); if (ch >= 0) removeStore(ch);
      // 返回 NetRequest postcard：url?(String)+headers(HashMap)
      const urlStr = d.opt() ? d.string() : null;
      const headers = {};
      const n = d.map();
      for (let i = 0; i < n; i++) headers[d.string()] = d.string();
      return { url: urlStr, headers };
    },
  };
}

module.exports = { makeRuntime };


});
return { makeRuntime: __mods['runtime'].exports.makeRuntime, readZip: __mods['zip'].exports.readZip, Buffer: __Buffer, b64Decode: __b64Decode, b64Encode: __b64Encode };
})();
// ===== 源 =====
var __SOURCE_CODE = {};

// ===== 门面 =====
/*
 * SourceEngine 门面：给原生侧调的稳定 API。
 * 所有方法同步返回 taskId，结果通过 __emit（原生事件队列）异步回传，
 * 避免 Android 的 evaluateJavascript 拿不到 Promise 返回值。
 *
 * 原生侧只需：
 *   1. 提供 __hostCall(msg) -> any（同步）
 *   2. 收到 event { id, ok, data | error } 后按 id 派发
 */
(function () {
  var S = this || globalThis;
  var loaded = {};
  var taskSeq = 0;
  var evtSink = null;

  function setEventSink(fn) { evtSink = fn; }

  function emit(o) {
    try {
      if (evtSink) evtSink(o);
      else if (typeof prompt === 'function') prompt('__event__', JSON.stringify(o));
    } catch (e) { }
  }

  function nextId() { return 't' + (++taskSeq) + '_' + Date.now(); }

  /** 深遍历把字符串 URL 过一遍线路改写（封面/正文图片也要跟着线路走） */
  function mapUrls(v, depth) {
    depth = depth || 0;
    if (depth > 6 || v == null) return v;
    if (typeof v === 'string') {
      if (v.indexOf('://') > 0) return R ? R.rewrite(v) : v;
      return v;
    }
    if (Array.isArray(v)) return v.map(function (x) { return mapUrls(x, depth + 1); });
    if (typeof v === 'object') {
      var o = {};
      for (var k in v) if (Object.prototype.hasOwnProperty.call(v, k)) o[k] = mapUrls(v[k], depth + 1);
      return o;
    }
    return v;
  }

  var R = null;

  /**
   * 源的登录方式。
   * - 'account'：account.login(username, password)，绝大多数源
   * - 'cookie' ：account.loginWithCookies.fields + validate(values)，E-Hentai 这种
   * - ''       ：不支持登录
   */
  function loginModeOf(acc) {
    if (!acc) return '';
    if (acc.login) return 'account';
    if (acc.loginWithCookies && acc.loginWithCookies.fields) return 'cookie';
    return '';
  }

  function loginFieldsOf(acc) {
    if (loginModeOf(acc) !== 'cookie') return [];
    return (acc.loginWithCookies.fields || []).map(function (f) { return String(f); });
  }

  // 最近一次操作的源。同步桥是单线程、任务一个接一个跑，用它记录「这条错误属于哪个源」足够。
  var LAST_KEY = '';

  function inst(key) {
    if (!loaded[key]) throw new Error('源未加载: ' + key);
    LAST_KEY = String(key || '');
    return loaded[key];
  }

  // 源脚本的 init() 必须跑一次（禁漫要在里面拉官方线路表，否则 baseUrl 是 undefined）
  var inited = {};
  // 惰性取图登记表：pages() 登记页数，pageImage() 逐页解真地址
  var LAZY = {};
  async function ensureInit(s, key) {
    if (inited[key]) return;
    inited[key] = true;
    if (typeof s.init === 'function') {
      try { await s.init(); } catch (e) { }
    }
  }

  /**
   * 浅递归找「排行块」：{ options: ["value-text", ...], load: fn }。
   * 明确跳过 explore / search 两个分支，避免把分类/搜索的 optionList 当成排行。
   */
  function __findRanking(s) {
    function probe(o, depth) {
      if (!o || typeof o !== 'object' || depth > 3) return null;
      if (typeof o.load === 'function' && Array.isArray(o.options) && o.options.length
        && o.options.every(function (x) { return typeof x === 'string' && x.indexOf('-') > 0; })) {
        return o;
      }
      for (var k in o) {
        if (!Object.prototype.hasOwnProperty.call(o, k)) continue;
        if (k === 'explore' || k === 'search') continue;
        var r = probe(o[k], depth + 1);
        if (r) return r;
      }
      return null;
    }
    return probe(s, 0);
  }

  /** 把 vendor 里的源码注册成实例 */
  function register(key, code) {
    try {
      var m = /class\s+(\w+)\s+extends\s+ComicSource/.exec(code);
      if (!m) throw new Error('找不到 ComicSource 子类');
      var factory = new Function(code + '\n;return ' + m[1] + ';');
      var Cls = factory();
      loaded[key] = new Cls();
      return true;
    } catch (e) {
      emit({ id: 'load', ok: false, error: String(e && e.message || e), key: key });
      return false;
    }
  }

  function run(fn) {
    var id = nextId();
    Promise.resolve().then(fn).then(function (data) {
      emit({ id: id, ok: true, data: mapUrls(data) });
    }, function (e) {
      var msg = String(e && e.message ? e.message : e);
      var code = errCode(msg);
      // 源脚本里「要登录」的原文五花八门（noyacg 直接 throw 'login'），
      // 界面不该去猜英文，这里统一成一句能直接显示的中文。
      if (code === 'login' && /^\s*(login|need ?login|not ?logged( ?in)?|login ?required)\s*$/i.test(msg)) {
        msg = '登录已失效，请到账号页重新登录';
      }
      // JSC 原生 JSON 解析错误（JSON Parse error: ...）是英文技术话，直接显示用户看不懂。
      // 只翻译纯英文的（源自己写的中文错误说明保留原文），统一成一句能指导操作的中文。
      if (code === 'badjson' && /^[\x00-\x7F]*$/.test(msg)) {
        msg = '站点返回了异常数据（多半被拦截或登录已失效），请稍后重试；反复出现请到账号页重新登录';
      }
      // 站点说「要登录」= 之前的登录态已经不管用了（会话过期 / Cookie 被清 / 换了设备）。
      // 不把 __logged 清掉的话，账号页会一直显示「已登录」，用户以为登着，其实请求全是游客。
      if (code === 'login' && LAST_KEY) {
        try {
          sendMessage({ method: 'delete_data', key: LAST_KEY, data_key: '__logged' });
        } catch (e2) { }
      }
      emit({
        id: id, ok: false, error: msg, code: code,
        stack: e && e.stack ? String(e.stack).slice(0, 800) : ''
      });
    });
    return id;
  }

  /**
   * 失败原因归类。界面不该再去字符串里找「登录」，源脚本报的原文五花八门：
   *   net        连不上（DNS / TLS / 超时 / status 0）——多半是线路问题，提示开关代理
   *   login      要登录 / 登录态过期
   *   forbidden  站点拒绝（403，多为 Cloudflare 风控或防盗链）
   *   badjson    返回空串/HTML，通常是接口换了或者被拦
   */
  function errCode(msg) {
    var s = String(msg || '');
    var lo = s.toLowerCase();
    if (/invalid status code: *0\b|^http 0$|status code: *0\b|请求失败: *0|etimedout|econnrefused|enotfound|unable to resolve|could not resolve|socket|ssl|timed out|网络|超时/.test(lo)) return 'net';
    if (lo === 'login' || /未登录|需要登录|请先登录|not logged|login required|先登入/.test(lo)) return 'login';
    if (/status code: *40[13]|http 40[13]|forbidden/.test(lo)) return 'forbidden';
    // JSC 的原生解析错误是「JSON Parse error: Unexpected identifier "error"」这种格式，
    // 站点返回 HTML 拦截页 / 网关错误文本 / 登录失效提示（error: xxx）都会走到这。
    if (/unexpected end of json|empty body|not valid json|读取为空|json parse error|unexpected identifier|unexpected token|is not valid json/.test(lo)) return 'badjson';
    return 'other';
  }

  var API = {
    setEventSink: setEventSink,

    /**
     * routesJson: routes.json 文本（域名别名表）。
     * 只有「源码写死的域名换成可用的别名」这一件事，没有通道、没有探测、没有离线态。
     */
    init: function (routesJson) {
      try {
        R = ComicRoute;
        R.init(routesJson);
      } catch (e) { R = null; }
      return true;
    },

    register: register,

    /** 源列表 + 每个源支持的能力 */
    sources: function () {
      return Object.keys(loaded).map(function (k) {
        var s = loaded[k];
        var logged = false;
        try { logged = !!sendMessage({ method: 'load_data', key: k, data_key: '__logged' }); } catch (e) { }
        // 源自己声明了登录态判定（哔咔看 token，不写 __logged）就以源为准
        if (!logged) {
          try { logged = !!s.isLogged; } catch (e) { }
        }
        var acc = s.account || null;
        return {
          key: k,
          name: s.name || k,
          version: s.version || '',
          canLogin: !!(acc && (acc.login || acc.loginWithCookies)),
          logged: logged,
          loginMode: loginModeOf(acc),
          loginFields: loginFieldsOf(acc),
          registerUrl: (acc && acc.registerWebsite) || '',
          canSearch: !!(s.search && (s.search.load || s.search.loadNext)),
          canExplore: !!s.explore,
          // 只有实现了 loadComics 才算「能看站点收藏」——ehentai 这类只声明了收藏块
          // 没实现列表的源不进收藏管理页，免得点进去啥都没有
          canFavorites: !!(s.favorites && typeof s.favorites.loadComics === 'function'),
          needLogin: !!(acc && (acc.login || acc.loginWithCookies) && s.settings && s.settings.loginRequired),
          // 签到能力：源自己暴露 checkin / dailyCheckIn 方法即可（宿主统一调度）
          canCheckin: !!(s.checkin || s.dailyCheckIn),
          checkinMethod: s.dailyCheckIn ? 'dailyCheckIn' : (s.checkin ? 'checkin' : '')
        };
      });
    },

    isLogged: function (key) {
      // 登录成功时 login() 会 save_data('__logged')，登出时清掉。
      // 不能问宿主的 isLogged——宿主没有写入这条状态的入口。
      try { return !!sendMessage({ method: 'load_data', key: key, data_key: '__logged' }); } catch (e) { return false; }
    },

    /**
     * 账号页要的全部信息：登录态、能否账号登录、注册地址、以及源自己声明的信息项。
     * infoItems 里的 data 可能是函数（有的源还返回 Promise），一律求值成字符串；
     * action 型（例如 E-Hentai 的 cookies 管理）只回标题，界面按「不可点」显示。
     */
    account: function (key) {
      return run(async function () {
        var s = inst(key);
        await ensureInit(s, key);
        var acc = s.account || null;
        var saved = null;
        try { saved = sendMessage({ method: 'load_data', key: key, data_key: '__logged' }); } catch (e) { }
        var items = [];
        var list = (acc && acc.infoItems) || [];
        for (var i = 0; i < list.length; i++) {
          var it = list[i] || {};
          var val = '';
          try {
            if (typeof it.data === 'function') val = it.data();
            if (val && typeof val.then === 'function') val = await val;
          } catch (e) { val = ''; }
          if (val === null || val === undefined) val = '';
          if (typeof val === 'object') { try { val = JSON.stringify(val); } catch (e) { val = ''; } }
          items.push({ title: it.title || '', value: String(val), action: it.action || '' });
        }
        return {
          key: key,
          name: s.name || key,
          version: s.version || '',
          logged: !!saved,
          savedAccount: (saved && saved.account) || '',
          canLogin: !!(acc && (acc.login || acc.loginWithCookies)),
          loginMode: loginModeOf(acc),
          loginFields: loginFieldsOf(acc),
          canWebLogin: !!(acc && acc.loginWithWebview),
          loginWebUrl: (acc && acc.loginWithWebview && acc.loginWithWebview.url) || '',
          registerUrl: (acc && acc.registerWebsite) || '',
          needLogin: !!(acc && (acc.login || acc.loginWithCookies) && s.settings && s.settings.loginRequired),
          // 账号页「我的收藏」入口的判断依据（1.9.93 起一直漏了这个字段，
          // 前端永远拿不到 canFavorites → 所有源的账号页都不显示收藏入口）
          canFavorites: !!(s.favorites && typeof s.favorites.loadComics === 'function'),
          items: items
        };
      });
    },

    /**
     * 排行榜（源网站自己的排行）：返回该源的排行选项 [{value,text}]。
     * 源文件里 ranking 块的位置五花八门（标准类字段 / 嵌在 categoryComics / 嵌在
     * explore 元素里都有），这里按「options 数组 + load 函数」的特征浅递归探测。
     * 源网站没有排行接口的源返回空数组，宿主不显示排行入口，不硬凑。
     */
    rankOptions: function (key) {
      try {
        var s = loaded[key];
        if (!s) return [];
        // 封面低清的源不放排行（网格放大必糊，按「源不支持就不硬凑」原则剔除）：
        // Komiic 的封面源站只有 180x240。
        if (key === 'Komiic') return [];
        var rank = __findRanking(s);
        if (rank) {
          return (rank.options || []).map(function (o) {
            var i = o.indexOf('-');
            return { value: o.slice(0, i), text: o.slice(i + 1) };
          });
        }
        // 分类式排行（拷贝漫画）：category「排行」的 isRanking 分支，周期 = rank 接口的 table
        var parts = s.category && Array.isArray(s.category.parts) ? s.category.parts : [];
        var hasCatRank = parts.some(function (pt) {
          return pt && Array.isArray(pt.categories) && pt.categories.indexOf('排行') >= 0;
        });
        if (s.categoryComics && typeof s.categoryComics.load === 'function' && hasCatRank) {
          return [
            { value: 'day', text: '日榜' },
            { value: 'week', text: '周榜' },
            { value: 'month', text: '月榜' },
            { value: 'total', text: '总榜' },
          ];
        }
        return [];
      } catch (e) { return []; }
    },

    /** 拉一份排行榜（option 来自 rankOptions 的 value，page 从 1 开始） */
    rank: function (key, option, page) {
      return run(async function () {
        var s = inst(key);
        await ensureInit(s, key);
        var rank = __findRanking(s);
        var r;
        if (rank) {
          r = await rank.load(option, page || 1);
        } else {
          var parts2 = s.category && Array.isArray(s.category.parts) ? s.category.parts : [];
          var hasCatRank2 = parts2.some(function (pt) {
            return pt && Array.isArray(pt.categories) && pt.categories.indexOf('排行') >= 0;
          });
          if (!(s.categoryComics && typeof s.categoryComics.load === 'function' && hasCatRank2)) {
            throw new Error('该源没有排行接口');
          }
          // 拷贝式：load(「排行」, ranking, [type, table], page)
          r = await s.categoryComics.load('排行', 'ranking', ['male', option], page || 1);
        }
        return { comics: (r && r.comics) || [], maxPage: (r && r.maxPage) || 1 };
      });
    },

    search: function (key, kw, optionsJson, page) {
      return run(async function () {
        var s = inst(key);
        if (!s.search) throw new Error('该源不支持搜索');
        await ensureInit(s, key);
        var given = optionsJson ? JSON.parse(optionsJson) : [];
        // 原生没传的组用默认值补满——源脚本普遍直接读 options[0]
        var groups = s.search.optionList || [];
        var opts = groups.map(function (g, i) {
          if (given[i] !== undefined && given[i] !== null) return given[i];
          return defaultOptionValue(g);
        });
        var r = (typeof s.search.load === 'function')
          ? await s.search.load(kw, opts, page || 1)
          : await s.search.loadNext(kw, opts, page > 1 ? String(page) : null);
        return { comics: (r && r.comics) || [], maxPage: r && r.maxPage, next: r && r.next };
      });
    },

    /**
     * 通用源方法调用：签到这类「源自己暴露的能力」从这走。
     * 源 throw 的错误原样带出（error = 源里的原文，比如「今日已签到」），
     * 成功返回 {ok:true}（或源自己的返回对象）。
     */
    invoke: function (key, method, argsJson) {
      return run(async function () {
        var s = inst(key);
        await ensureInit(s, key);
        var fn = s[method];
        if (typeof fn !== 'function') throw new Error('源不支持: ' + method);
        var args = argsJson ? JSON.parse(argsJson) : [];
        var r = await fn.apply(s, args);
        if (r === undefined || r === null) return { ok: true };
        if (typeof r === 'object') return r;
        return { ok: true, value: String(r) };
      });
    },

    searchOptions: function (key) {
      try {
        var s = inst(key);
        var list = s.search && s.search.optionList;
        if (!Array.isArray(list)) return [];
        return list.map(function (g) {
          if (!g) return null;
          return {
            title: g.title || '',
            options: (g.options || []).map(function (o) {
              return typeof o === 'string' ? { value: o, text: o } : { value: o.value, text: o.text || o.value };
            })
          };
        }).filter(Boolean);
      } catch (e) { return []; }
    },

    explore: function (key, index) {
      return run(async function () {
        var s = inst(key);
        if (!Array.isArray(s.explore) || !s.explore.length) throw new Error('该源没有探索页');
        await ensureInit(s, key);
        var e0 = s.explore[index || 0];
        // multiPageComicList 的 load(page) 是 1-based，原来不传参 → (undefined-1)*20 = NaN
        // → Komiic 的 GraphQL 收到 offset: null 直接报错，界面就是一片空。
        var arg = (e0.type === 'mixed') ? 0 : 1;
        var r = (typeof e0.load === 'function') ? await e0.load(arg) : await e0.loadNext(null);
        return normalizeExplore(r, e0.title || '');
      });
    },

    exploreTitles: function (key) {
      try {
        var s = inst(key);
        if (!Array.isArray(s.explore)) return [];
        return s.explore.map(function (e) { return e.title || ''; });
      } catch (e) { return []; }
    },

    detail: function (key, id) {
      return run(async function () {
        var s = inst(key);
        if (!s.comic || !s.comic.loadInfo) throw new Error('该源不支持详情');
        await ensureInit(s, key);
        var d = await s.comic.loadInfo(id);
        var groups = normalizeChapters(d.chapters);
        // 图库类源（E-Hentai）没有章节，正文就是 maxPage 张图。
        // 不合成一个章节，界面会永远停在「0 章」进不去。
        if (!groups.length || !groups.some(function (g) { return g.items && g.items.length; })) {
          // 「整本一话」的源（NoyACG / E-Hentai）没有章节表，loadEp 直接拿整本。
          // id 不能给空串：两端的详情页会把空 id 的章节当脏数据过滤掉，
          // 结果就是「没解析到章节」。给个占位 id，loadEp 反正不用它。
          groups = [{ title: '', items: [{ id: '-', title: '全部页面' }] }];
        }
        return {
          id: id,
          title: d.title || '',
          cover: d.cover || '',
          description: d.description || '',
          tags: d.tags || {},
          groups: groups,
          subId: d.subId || '',
          isFavorite: d.isFavorite === true,
          // 详情页「评论区」的显示依据：源实现了 loadComments 才显示
          canComment: !!(s.comic && typeof s.comic.loadComments === 'function')
        };
      });
    },

    /**
     * 源收藏列表（s.favorites.loadComics(page, folder)）。
     * 未登录 / 不支持时源自己抛中文错误，原样透出。
     */
    favorites: function (key, page) {
      return run(async function () {
        var s = inst(key);
        if (!s.favorites || typeof s.favorites.loadComics !== 'function') {
          throw new Error('该源不支持收藏');
        }
        await ensureInit(s, key);
        var r = await s.favorites.loadComics(page || 1, null);
        return { comics: (r && r.comics) || [], maxPage: (r && r.maxPage) || 1 };
      });
    },

    /** 收藏 / 取消收藏（s.favorites.addOrDelFavorite(id, null, adding)） */
    addFavorite: function (key, id, adding) {
      return run(async function () {
        var s = inst(key);
        if (!s.favorites || typeof s.favorites.addOrDelFavorite !== 'function') {
          throw new Error('该源不支持收藏');
        }
        await ensureInit(s, key);
        var ok = await s.favorites.addOrDelFavorite(id, null, adding !== false);
        if (typeof ok === 'boolean') return { ok: ok, favorited: adding !== false };
        return { ok: true };
      });
    },

    /**
     * 详情页评论列表（s.comic.loadComments）。
     * 只有实现了 loadComments 的源可用（禁漫 / 哔咔 / E-Hentai），
     * 前端按 detail.canComment 决定显不显示评论区。
     */
    comments: function (key, comicId, page) {
      return run(async function () {
        var s = inst(key);
        if (!s.comic || typeof s.comic.loadComments !== 'function') {
          throw new Error('该源不支持评论');
        }
        await ensureInit(s, key);
        var r = await s.comic.loadComments(comicId, null, Number(page) || 1, null);
        return { comments: (r && r.comments) || [], maxPage: (r && r.maxPage) || 1 };
      });
    },

    pages: function (key, comicId, epId) {
      return run(async function () {
        var s = inst(key);
        if (!s.comic || !s.comic.loadEp) throw new Error('该源不支持取图');
        await ensureInit(s, key);
        var ep = await s.comic.loadEp(comicId, epId);
        var images = (ep && ep.images) || [];
        // 只要源声明了 onImageLoad，就一律逐页解——哪怕 images 已经是真地址。
        // 因为「每张图要带什么请求头」「这张图是不是被打乱了」只有 onImageLoad 知道：
        //   Komiic / NoyACG 靠它给 Referer（不给就是 403，图根本出不来）
        //   禁漫靠它给分块乱序的参数（不给就是错位的横条，看着像文件坏了）
        // 这些源的 onImageLoad 是纯计算，不发请求，逐页解的开销可以忽略。
        var onLoad = s.comic && s.comic.onImageLoad;
        if (typeof onLoad === 'function' && images.length) {
          LAZY[String(key) + '|' + String(comicId) + '|' + String(epId)] = {
            key: key, s: s, comicId: comicId, epId: epId, images: images, nl: null
          };
          return { title: (ep && ep.title) || '', lazy: true, count: images.length, images: [] };
        }
        return { title: (ep && ep.title) || '', images: images };
      });
    },

    /**
     * 惰性取图：解第 index 页的真地址 + 请求头 + 是否需要还原打乱。
     * 原生可以乱序/并发调，nl 只做锦上添花。
     */
    pageImage: function (key, comicId, epId, index) {
      return run(async function () {
        var s = inst(key);
        if (!s.comic || !s.comic.onImageLoad) throw new Error('该源不支持逐页取图');
        var lk = String(key) + '|' + String(comicId) + '|' + String(epId);
        var st = LAZY[lk];
        if (!st) {
          await ensureInit(s, key);
          var ep = await s.comic.loadEp(comicId, epId);
          st = LAZY[lk] = { key: key, s: s, comicId: comicId, epId: epId, images: (ep && ep.images) || [], nl: null };
        }
        var i = Number(index) || 0;
        if (i < 0 || i >= st.images.length) throw new Error('页码越界: ' + i);
        var raw = st.images[i];
        var r = await st.s.comic.onImageLoad(raw, comicId, epId, st.nl);
        // onImageLoad 常常只回一个 {headers}（不改地址），这时必须沿用原地址。
        // 以前只认 r.url，没 url 就是空串，界面显示「服务端没给地址」——图全白。
        var url = typeof raw === 'string' ? String(raw) : '';
        var headers = null, descramble = null;
        if (typeof r === 'string') {
          url = r;
        } else if (r && typeof r === 'object') {
          if (r.url) url = String(r.url);
          headers = r.headers || null;
          // 打乱参数是纯数据（{num:n}），不执行源里的 JS：两端原生直接按参数还原。
          if (r.descramble && typeof r.descramble === 'object') descramble = r.descramble;
          if (r.nl) st.nl = r.nl;
        }
        return { index: i, url: url, headers: headers, descramble: descramble };
      });
    },

    /**
     * 登录。
     * - 账号密码源：login(key, 账号, 密码)
     * - Cookie 源（E-Hentai）：login(key, '["值1","值2",...]', '')，值的顺序同 account.loginFields
     */
    login: function (key, account, password) {
      return run(async function () {
        var s = inst(key);
        var acc = s.account || null;
        var mode = loginModeOf(acc);
        if (!mode) throw new Error('该源不支持登录');
        await ensureInit(s, key);

        if (mode === 'cookie') {
          var fields = loginFieldsOf(acc);
          var vals = [];
          try {
            var parsed = JSON.parse(String(account == null ? '' : account));
            if (Array.isArray(parsed)) vals = parsed.map(function (x) { return String(x == null ? '' : x).trim(); });
          } catch (e) { vals = []; }
          if (vals.length !== fields.length) {
            throw new Error('需要填 ' + fields.length + ' 项（' + fields.join(' / ') + '）');
          }
          var empty = fields.filter(function (f, i) { return !vals[i] && f !== 'igneous' && f !== 'star'; });
          if (empty.length) throw new Error('这几项不能空: ' + empty.join(' / '));
          var okc = false;
          try {
            okc = await acc.loginWithCookies.validate(vals);
          } catch (e) {
            throw new Error('Cookie 校验请求失败：' + (e && e.message ? e.message : String(e)));
          }
          if (!okc) throw new Error('Cookie 无效或已过期，重新从浏览器复制一次');
          try {
            sendMessage({
              method: 'save_data', key: key, data_key: '__logged',
              data: { at: Date.now(), account: 'cookies' }
            });
          } catch (e) { }
          return { ok: true, account: 'cookies' };
        }

        if (!acc.login) throw new Error('该源不支持登录');
        var r = await acc.login(account, password);
        if (!r) throw new Error('账号或密码不对');
        try {
          sendMessage({
            method: 'save_data', key: key, data_key: '__logged',
            data: { at: Date.now(), account: String(account || '') }
          });
        } catch (e) { }
        return { ok: true, account: String(account || '') };
      });
    },

    /**
     * 网页登录：把可见 WebView 里登录成功后拿到的 Cookie 交给引擎。
     * 有些站（绅士漫画）的账号密码接口必须过滑块，只能让用户在网页里登一次，
     * 我们把 Cookie 收下来存进本地的 Cookie 表，之后所有请求自动带上。
     *
     * @param url       登录页地址（cookie 会按这个 host 存）
     * @param cookieHeader  形如 "a=1; b=2" 的请求头
     */
    loginWithCookieString: function (key, url, cookieHeader) {
      return run(async function () {
        var s = inst(key);
        var acc = s.account || null;
        if (!url) throw new Error('缺少登录地址');
        var list = [];
        String(cookieHeader || '').split(';').forEach(function (p) {
          var i = p.indexOf('=');
          if (i <= 0) return;
          var n = p.slice(0, i).trim();
          var v = p.slice(i + 1).trim();
          if (n) list.push({ name: n, value: v, domain: '' });
        });
        if (!list.length) throw new Error('没有拿到 Cookie：请确认网页里已经登录成功');
        // Cookie 要写到「所有可能被请求的 host」下：带 www 的、不带 www 的、
        // 以及源自己声明的域名。只写登录页那一个 host 时，源用 baseUrl（可能是
        // 不带 www 的域名或另一个别名）去请求就还是游客 —— 滑块登录「成功但没登上」多半是这个。
        var hosts = [];
        try {
          var u = new URL(url);
          hosts.push(u.host);
          if (u.host.indexOf('www.') === 0) hosts.push(u.host.slice(4));
        } catch (e) { }
        try {
          var doms = (s.link && s.link.domains) || [];
          for (var di = 0; di < doms.length; di++) {
            var d = String(doms[di] || '');
            if (d && hosts.indexOf(d) < 0) hosts.push(d);
          }
        } catch (e) { }
        for (var hi = 0; hi < hosts.length; hi++) {
          try {
            sendMessage({ method: 'cookie', function: 'set', url: 'https://' + hosts[hi] + '/', cookies: list });
          } catch (e) { }
        }
        if (acc && acc.loginWithWebview && typeof acc.loginWithWebview.onLoginSuccess === 'function') {
          await acc.loginWithWebview.onLoginSuccess();
        }
        try {
          sendMessage({
            method: 'save_data', key: key, data_key: '__logged',
            data: { at: Date.now(), account: 'webview' }
          });
        } catch (e) { }
        // names 给登录页显示「已读取哪些 Cookie」——站点改版后 Cookie 名对不对，
        // 用户截一张图就能诊断，不用再来回猜。
        return { ok: true, count: list.length, names: list.map(function (c) { return c.name; }) };
      });
    },

    logout: function (key) {
      return run(async function () {
        var s = inst(key);
        if (s.account && s.account.logout) await s.account.logout();
        try { sendMessage({ method: 'delete_data', key: key, data_key: '__logged' }); } catch (e) { }
        return { ok: true };
      });
    },

    /** 设置项（给原生渲染表单） */
    settings: function (key) {
      try {
        var s = inst(key);
        var out = [];
        var st = s.settings || {};
        Object.keys(st).forEach(function (k) {
          var d = st[k];
          if (!d || typeof d !== 'object') return;
          out.push({
            key: k,
            title: d.title || k,
            type: d.type || 'input',
            default: d.default === undefined ? null : d.default,
            options: (d.options || []).map(function (o) {
              return typeof o === 'string' ? { value: o, text: o } : { value: o.value, text: o.text || o.value };
            })
          });
        });
        return out;
      } catch (e) { return []; }
    },

    getSetting: function (key, settingKey) {
      try { return sendMessage({ method: 'load_setting', setting_key: key + '.' + settingKey }); } catch (e) { return null; }
    },

    setSetting: function (key, settingKey, value) {
      try { return sendMessage({ method: 'save_setting', setting_key: key + '.' + settingKey, value: value }); } catch (e) { return null; }
    }
  };


  /**
   * 章节结构兼容层。见到的形态：
   *   Map<id,title>（禁漫）、Map<分组,Map<id,title>>、{分组:[{id,title}]}（拷贝）、
   *   {id:title}、纯数组、以及 value 为 undefined 的残废对象。
   * 一律摊成 [{ title: 分组名, items: [{ id, title }] }]。
   */
  function normalizeChapters(ch) {
    var groups = [];
    if (!ch) return groups;
    function isMap(x) { return x && typeof x.forEach === 'function' && typeof x.get === 'function'; }
    function titleOf(v, fallback) {
      if (typeof v === 'string') return v;
      if (v && typeof v === 'object' && typeof v.title === 'string') return v.title;
      return fallback || '';
    }
    function mapToItems(m) {
      var items = [];
      m.forEach(function (v, k) {
        items.push({ id: String(k), title: titleOf(v, String(k)) });
      });
      return items;
    }
    function isPlainObj(x) {
      return !!x && typeof x === 'object' && !Array.isArray(x) && !isMap(x);
    }
    /** 普通对象当 Map 用：{ id: '标题' } → items */
    function objToItems(m) {
      var items = [];
      Object.keys(m).forEach(function (k) {
        items.push({ id: String(k), title: titleOf(m[k], String(k)) });
      });
      return items;
    }
    /**
     * 这个对象是不是「id → 标题/章节对象」的 Map。
     *
     * 关键：源脚本用的是**普通对象**（不是 Map），以前只认 Map，
     * 于是 { 分组名: { 章节id: 标题 } } 被当成「一个分组、一个章节」，
     * 章节 id 变成了分组名（拷贝漫画的「默認」就是这么来的，点进去 404）。
     */
    function looksLikeMap(v) {
      if (!isPlainObj(v)) return false;
      var ks = Object.keys(v);
      if (!ks.length) return false;
      return ks.every(function (k) {
        var x = v[k];
        return typeof x === 'string'
          || (!!x && typeof x === 'object' && (typeof x.title === 'string' || x.id !== undefined));
      });
    }
    if (isMap(ch)) {
      var flat = [], hasNested = false;
      ch.forEach(function (v, k) {
        if (isMap(v)) { hasNested = true; groups.push({ title: String(k), items: mapToItems(v) }); }
        else flat.push({ id: String(k), title: titleOf(v, String(k)) });
      });
      if (flat.length) groups.unshift({ title: '', items: flat });
      return groups;
    }
    if (Array.isArray(ch)) {
      groups.push({ title: '', items: ch.filter(Boolean).map(function (c) { return { id: String(c.id), title: titleOf(c, '') }; }) });
      return groups;
    }
    if (typeof ch === 'object') {
      var keys = Object.keys(ch);
      // 全是最内层的 { 章节id: 标题 } → 一个不分组的平铺列表
      var flatStrings = keys.length > 0 && keys.every(function (k) {
        return typeof ch[k] === 'string';
      });
      if (flatStrings) {
        return [{ title: '', items: objToItems(ch) }];
      }
      keys.forEach(function (g) {
        var v = ch[g];
        if (v === undefined || v === null) return;
        if (Array.isArray(v)) {
          groups.push({ title: g, items: v.filter(Boolean).map(function (c) { return { id: String(c.id), title: titleOf(c, '') }; }) });
        } else if (isMap(v)) {
          groups.push({ title: g, items: mapToItems(v) });
        } else if (isPlainObj(v)) {
          // 先看它是不是「单个章节」({id,title})，再看是不是「id → 标题」的表。
          // 顺序反了会把 {id:'a',title:'A'} 当成 {id:…, title:…} 两个章节。
          if (v.id !== undefined || typeof v.title === 'string') {
            groups.push({ title: g, items: [{ id: String(v.id === undefined ? g : v.id), title: titleOf(v, g) }] });
          } else {
            // { 分组名: { 章节id: 标题 } } —— 普通对象当 Map
            groups.push({ title: g, items: objToItems(v) });
          }
        } else if (typeof v === 'string') {
          groups.push({ title: g, items: [{ id: g, title: v }] });
        }
      });
    }
    return groups;
  }


  /**
   * 探索页结构兼容层。Venera 的 explore 各类型返回值不一样：
   *   multiPartPage        -> [{ title, comics, viewMore }]
   *   multiPageComicList   -> { comics, maxPage }
   *   singlePageWithMultiPart -> { 分区名: Comic[] }
   *   mixed                -> { data: [Comic[] | {title, comics}] }
   * 原生侧不该为这四种各写一遍解析，统一摊成
   *   { sections: [{ title, comics: [{id,title,cover,subTitle}] }], maxPage }
   */
  function normalizeExplore(r, fallbackTitle) {
    var sections = [];
    var maxPage = 0;
    function toList(arr) {
      if (!Array.isArray(arr)) return [];
      var out = [];
      for (var i = 0; i < arr.length; i++) {
        var c = arr[i];
        if (!c || typeof c !== 'object') continue;
        var id = (c.id === undefined || c.id === null) ? '' : String(c.id);
        if (!id) continue;
        out.push({
          id: id,
          title: c.title === undefined || c.title === null ? '' : String(c.title),
          cover: c.cover === undefined || c.cover === null ? '' : String(c.cover),
          subTitle: c.subTitle === undefined || c.subTitle === null ? '' : String(c.subTitle)
        });
      }
      return out;
    }
    function push(title, comics, viewMore) {
      var list = toList(comics);
      if (list.length) sections.push({ title: title || '', comics: list, viewMore: viewMore || '' });
    }
    function walk(node, title) {
      if (!node) return;
      if (Array.isArray(node)) {
        // 数组有两种意思：Comic[]，或者 [{title, comics}]（multiPartPage）
        var asSections = false;
        for (var k = 0; k < node.length; k++) {
          var el = node[k];
          if (el && typeof el === 'object' && (Array.isArray(el.comics) || Array.isArray(el.data))) {
            asSections = true;
            break;
          }
        }
        if (asSections) { for (var m = 0; m < node.length; m++) walk(node[m], title); }
        else push(title, node);
        return;
      }
      if (typeof node !== 'object') return;
      if (node.maxPage) maxPage = Math.max(maxPage, Number(node.maxPage) || 0);
      if (Array.isArray(node.comics)) { push(node.title || title, node.comics, node.viewMore); return; }
      if (Array.isArray(node.data)) {
        for (var i = 0; i < node.data.length; i++) walk(node.data[i], title);
        return;
      }
      var keys = Object.keys(node);
      for (var j = 0; j < keys.length; j++) {
        var v = node[keys[j]];
        if (Array.isArray(v)) push(keys[j], v);
        else if (v && typeof v === 'object') walk(v, v.title || keys[j]);
      }
    }
    walk(r, fallbackTitle);
    return { sections: sections, maxPage: maxPage };
  }

  /** "0-Misc" -> "0"；{value,text} -> value 的字符串 */
  function optionValue(o) {
    if (o === undefined || o === null) return '';
    if (typeof o === 'object') return (o.value === undefined || o.value === null) ? '' : String(o.value);
    var str = String(o);
    var i = str.indexOf('-');
    return i >= 0 ? str.slice(0, i) : str;
  }

  /**
   * 按 option 的 type 生成源脚本期望的默认值：
   *   multi-select 收到的是 JSON 数组字符串（E-Hentai 直接 JSON.parse(options[0])，
   *                 所以这里不能给单个值，更不能给 "0-Misc" 这种带文本的）；
   *   dropdown     没有 default 时给空串，等价于 "<none>"；
   *   select       有 default 用 default，否则取第一项。
   */
  function defaultOptionValue(g) {
    if (!g) return '';
    var type = g.type || 'select';
    var d = g.default;
    if (type === 'multi-select') {
      if (Array.isArray(d)) return JSON.stringify(d.map(String));
      if (d === undefined || d === null) return '[]';
      return typeof d === 'string' ? d : JSON.stringify([String(d)]);
    }
    if (type === 'dropdown') {
      if (d !== undefined && d !== null) return String(d);
      return optionValue(g.options ? g.options[0] : '');
    }
    if (d !== undefined && d !== null) return String(d);
    return optionValue(g.options ? g.options[0] : '');
  }

  function c2s(o) { return o && o.title ? o.title : ''; }

  // ===== 外部源（Aidoku .aix wasm 运行时） =====
  var __aidokuRTs = {};

  function __aidokuNet(url, opts) {
    var headersObj = {};
    if (opts && opts.headers && typeof opts.headers.forEach === 'function') {
      opts.headers.forEach(function (v, k) { headersObj[k] = v; });
    } else if (opts && opts.headers) {
      for (var k2 in opts.headers) { if (Object.prototype.hasOwnProperty.call(opts.headers, k2)) headersObj[k2] = opts.headers[k2]; }
    }
    var msg = {
      method: 'http',
      http_method: (opts && opts.method) || 'GET',
      bytes: true,
      url: url,
      headers: headersObj,
      data: (opts && opts.body && opts.body.length) ? __AidokuRT.Buffer.from(opts.body).toString('latin1') : null
    };
    var r = sendMessage(msg);
    if (!r) throw new Error('net error');
    if (r.error) throw new Error(String(r.error));
    var hm = new Map();
    try { for (var hk in r.headers) { if (Object.prototype.hasOwnProperty.call(r.headers, hk)) hm.set(hk, r.headers[hk]); } } catch (e2) { }
    var body = r.body;
    if (typeof body === 'string') body = __AidokuRT.Buffer.from(body, 'latin1');
    return { status: r.status || 0, headers: hm, body: __AidokuRT.Buffer.from(body), url: url };
  }

  function installAidoku(key, wasmB64, sourceJsonText) {
    try {
      if (!__AidokuRT || !__AidokuRT.makeRuntime) throw new Error('aidoku runtime not loaded');
      var bytes = __AidokuRT.b64Decode(wasmB64);
      var meta = {};
      try { meta = (JSON.parse(sourceJsonText || '{}').info) || {}; } catch (e) { }
      var rt = __AidokuRT.makeRuntime(bytes, {
        net: __aidokuNet,
        defaults: {
          get: function (k) {
            try { return sendMessage({ method: 'load_data', key: key, data_key: 'aidoku.' + k }); } catch (e) { return undefined; }
          },
          set: function (k, v) {
            try { sendMessage({ method: 'save_data', key: key, data_key: 'aidoku.' + k, data: v }); } catch (e2) { }
          },
        },
        print: function (s) { /* 源调试输出，静默 */ },
      });
      __aidokuRTs[key] = rt;
      var name = meta.name || key;
      var site = (meta.urls && meta.urls[0]) || '';
      var cls = 'Aidoku_' + key.replace(/[^A-Za-z0-9]/g, '_');
      var kq = JSON.stringify(key);
      var code = 'class ' + cls + ' extends ComicSource {'
        + 'name=' + JSON.stringify(name) + ';'
        + 'key=' + kq + ';'
        + 'version="1.0";'
        + 'minAppVersion="0.4";'
        + 'url=' + JSON.stringify(site) + ';'
        + 'explore=[];'
        + 'search={optionList:[],load:async function(kw,opt,page){'
        + 'var rt=__aidokuRTs[' + kq + '];'
        + 'var r=rt.getSearchMangaList(String(kw),page,[]);'
        + 'return {comics:r.entries.map(function(e){return {id:e.key,title:e.title,cover:e.cover||\"\",tags:e.tags||[],authors:(e.artists||[]).concat(e.authors||[]),status:e.status||0};}),maxPage:r.hasNextPage?page+1:page};'
        + '}};'
        + 'comic={'
        + 'loadInfo:async function(id){'
        + 'var rt=__aidokuRTs[' + kq + '];'
        + 'var m=rt.getMangaUpdate({key:id,title:""},true,true);'
        + 'var chapters=new Map();'
        + '(m.chapters||[]).forEach(function(c){chapters.set(c.key,c.title||c.key);});'
        + 'var tags={};'
        + 'if(m.authors&&m.authors.length)tags["作者"]=m.authors;'
        + 'if(m.tags&&m.tags.length)tags["标签"]=m.tags;'
        + 'return {title:m.title,cover:m.cover||"",description:m.description||"",tags:tags,chapters:chapters,status:m.status||0};'
        + '},'
        + 'loadEp:async function(comicId,epId){'
        + 'var rt=__aidokuRTs[' + kq + '];'
        + 'var pages=rt.getPageList({key:comicId},{key:epId});'
        + 'var images=[];'
        + 'for(var i=0;i<pages.length;i++){'
        + 'var c=pages[i].content||{};'
        + 'if(c.type==="url"){'
        + 'var hdr={};'
        + 'if(rt.exports.get_image_request){try{var rq=rt.getImageRequest(c.url,c.context||null);if(rq&&rq.headers)hdr=rq.headers;}catch(e3){}}'
        + 'images.push({url:c.url,headers:hdr});'
        + '}'
        + '}'
        + 'return {images:images};'
        + '}'
        + '};'
        + '}';
      register(key, code);
      // 发现页板块挂在实例上（listings → explore；避免把复杂逻辑拼进源码字符串）
      try {
        var inst = loaded[key];
        if (inst && exploreArr.length) {
          inst.explore = exploreArr.map(function (l) {
            return {
              title: l.title,
              type: 'multiPageComicList',
              load: async function (page) {
                var rt2 = __aidokuRTs[key];
                var r = rt2.getMangaList(l.listing, page);
                return {
                  comics: r.entries.map(function (e) {
                    return { id: e.key, title: e.title, cover: e.cover || '', tags: e.tags || [], authors: (e.artists || []).concat(e.authors || []), status: e.status || 0 };
                  }),
                  maxPage: r.hasNextPage ? page + 1 : page
                };
              }
            };
          });
        }
      } catch (eEx) { }
      return { ok: true, name: name, site: site, languages: meta.languages || [] };
    } catch (e) {
      return { ok: false, error: String(e && e.message || e) };
    }
  }

  function removeExternalSource(key) {
    delete __aidokuRTs[key];
    try { delete loaded[key]; } catch (e) { }
    return true;
  }

  /// 解包 .aix（宿主传 zip 的 base64），返回 { ok, wasmB64, sourceJson, sourceInfo }
  function unzipAix(b64) {
    try {
      var bytes = __AidokuRT.b64Decode(b64);
      var z = __AidokuRT.readZip(bytes);
      var wasm = z['Payload/main.wasm'];
      if (!wasm) return { ok: false, error: 'main.wasm missing' };
      var meta = z['Payload/source.json'] ? __AidokuRT.Buffer.from(z['Payload/source.json']).toString() : '{}';
      var info = {};
      try { info = JSON.parse(meta).info || {}; } catch (e) { }
      return {
        ok: true,
        wasmB64: __AidokuRT.b64Encode(wasm),
        sourceJson: meta,
        name: info.name || '',
        id: info.id || '',
        languages: info.languages || [],
        urls: info.urls || []
      };
    } catch (e) {
      return { ok: false, error: String(e && e.message || e) };
    }
  }
  API.unzipAix = unzipAix;

  API.installAidoku = installAidoku;
  API.removeExternalSource = removeExternalSource;

  // 仅供本地回归测试用（运行时没人读它）
  API.__normalizeChapters = normalizeChapters;

  S.SourceEngine = API;
  // iOS 桥通过裸标识符 SourceEngine.xxx 调用——必须挂到 JS 全局（S 是内部命名空间，全局够不着）
  try { (typeof globalThis !== "undefined" ? globalThis : this).SourceEngine = API; } catch (e) { }
})();

(function(){
  var fixed = [], extra = [];
  SourceEngine.__fixed = fixed;
  SourceEngine.__extra = extra;
  function boot(){
    for (var k in __SOURCE_CODE) SourceEngine.register(k, __SOURCE_CODE[k]);
  }
  SourceEngine.boot = boot;
})();
