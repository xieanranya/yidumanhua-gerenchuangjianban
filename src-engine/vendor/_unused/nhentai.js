/** @type {import('./_venera_.js')} */

// nhentai（nhentai.net）—— 基于官方 Venera 源 v2.3.0 适配本引擎：
// - 站点 2026-11 迁移到 API v2（老 /api/galleries/* 已下线，返回 "Use new API"）；
// - 列表/搜索/详情/评论全部免登录可用（2026-12 登录体系已移除，见下方 init 注释）；
// - 图片服务器（i*.nhentai.net）不校验 UA / Referer（实测无 UA、okhttp 都 200），但带上
//   WebView 同款 UA 最稳（cf_clearance 绑定 UA + IP，收藏页之外的 HTML 我们一概不碰）。
// - 全站被墙：列表/图片都必须开代理，没有国内镜像（同 E-Hentai 待遇），不做域名别名。

class NhentaiComicSource extends ComicSource {
    name = 'nhentai'
    key = 'nhentai'
    version = '1.0.0'
    minAppVersion = '4.9.3'
    url = 'https://raw.githubusercontent.com/ccbkv/pica_configs/refs/heads/master/nhentai.js'
    baseUrl = 'https://nhentai.net'
    apiUrl = 'https://nhentai.net/api/v2'

    // 与宿主 WebLoginActivity / WebLoginView 里写死的 WebView UA 保持一致
    //（cf_clearance 按 UA+IP 发放，登录后收藏接口虽走 API 不查 CF，但统一 UA 无坏处）
    get webviewUa() {
        return this.platform === 'ios'
            ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) ' +
              'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1'
            : 'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 ' +
              '(KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36'
    }

    get headers() {
        return {
            'Accept': 'application/json, text/plain, */*',
            'Accept-Language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
            'Referer': this.baseUrl + '/',
            'User-Agent': this.webviewUa,
        }
    }

    // ── 纯登录模式（用户要求：不登录不给用）──
    // 站点新前端把登录态放浏览器内存里、Cookie 是服务端会话（名字不固定），
    // 外部 WebView 的 Cookie 由宿主全量抓取（WebLoginView → loginWithCookieString）。
    // 所有内容入口都先 requireLogin()，未登录一律「请先登录」。
    get logged() {
        return this.loadData('__logged') != null
    }

    requireLogin() {
        if (!this.logged) throw new Error('请先登录 nhentai 账号')
    }

    settings = {
        // 引擎 sources() 的 needLogin 标记（源管理页显示「不登录看不了」）
        loginRequired: true,
    }

    // 与登录态无关的 Cookie（Cloudflare / 年龄门 / 杂项）。站点登录态是服务端
    // 会话 Cookie（HttpOnly、名字不固定——网页前端自己也不带令牌头），判定
    // 「登录成功」时排除已知杂项后看还有没有别的 Cookie。
    NOISE_COOKIES = ['cf_clearance', 'cf_chl_prog', 'cf_chl_seq_0', 'cf_chl_2', '__cf_bm', 'cf_bm',
        'ui', 'ui-v2', 'password_cryptage', 'age', 'tor_session']

    // jar 读不到时回退读「网页登录直存副本」（宿主在登录成功时把整串 Cookie
    // 存进 d_<key>__webviewCookie，UserDefaults 字符串，永不丢）
    async webviewCookies() {
        const raw = this.loadData('__webviewCookie')
        if (!raw || typeof raw !== 'string') return []
        return raw.split(';').map(pair => {
            const i = pair.indexOf('=')
            return i > 0 ? { name: pair.slice(0, i).trim(), value: pair.slice(i + 1).trim() } : null
        }).filter(c => c && c.name && c.value)
    }

    async sessionCookies() {
        let cookies = await Network.getCookies(this.baseUrl)
        if (!cookies || !cookies.length) cookies = await this.webviewCookies()
        const noise = new Set(this.NOISE_COOKIES)
        return (cookies || []).filter(c => c.name && c.value && !noise.has(c.name))
    }

    async tokens() {
        let cookies = await Network.getCookies(this.baseUrl)
        if (!cookies || !cookies.length) cookies = await this.webviewCookies()
        const get = name => (cookies || []).find(c => c.name === name)?.value || ''
        return {
            access_token: get('access_token'),
            refresh_token: get('refresh_token'),
        }
    }

    async refreshAccessToken() {
        const tokens = await this.tokens()
        if (!tokens.refresh_token) return false
        try {
            const result = await this.request('POST', '/auth/refresh',
                { refresh_token: tokens.refresh_token })
            if (!result.access_token || !result.refresh_token) return false
            Network.setCookies(this.baseUrl, [
                { name: 'access_token', value: String(result.access_token), domain: '.nhentai.net' },
                { name: 'refresh_token', value: String(result.refresh_token), domain: '.nhentai.net' },
            ])
            return true
        } catch (_) {
            return false
        }
    }

    async request(method, path, data = null, withAuth = false, retried = false) {
        const headers = { ...this.headers }
        if (data != null) headers['Content-Type'] = 'application/json'
        if (withAuth) {
            const tokens = await this.tokens()
            if (tokens.access_token) headers.Authorization = 'User ' + tokens.access_token
        }
        const res = await Network.sendRequest(method, this.apiUrl + path,
            headers, data == null ? null : JSON.stringify(data))
        if (res.status === 401 || (method !== 'GET' && res.status === 403)) {
            if (withAuth && !retried && await this.refreshAccessToken()) {
                return this.request(method, path, data, true, true)
            }
            throw new Error('nhentai 登录已失效：请到账号页重新网页登录')
        }
        if (res.status !== 200) {
            throw new Error(res.status === 429
                ? 'nhentai 请求太快被限流了，等几秒再试'
                : 'nhentai HTTP ' + res.status +
                (res.status === 403 ? '（可能被 Cloudflare 拦截，稍后再试）' : ''))
        }
        if (res.body == null || res.body === '') return {}
        try {
            return typeof res.body === 'string' ? JSON.parse(res.body) : res.body
        } catch (_) {
            throw new Error('nhentai 返回了非 JSON 数据')
        }
    }

    imageUrl(path, subdomain) {
        if (!path) return ''
        if (/^https?:\/\//.test(path)) return path
        return 'https://' + subdomain + '.nhentai.net' + (path.startsWith('/') ? '' : '/') + path
    }

    comicId(value) {
        const text = String(value)
        const match = /^(?:nhentai|nh)?(\d+)$/.exec(text) ||
            /^https?:\/\/nhentai\.net\/g\/(\d+)(?:\/|$)/.exec(text)
        if (!match) throw new Error('Invalid nhentai ID')
        return match[1]
    }

    // 列表接口只有 tag_ids 数字（词表几千条，不打包进源），语言用三个固定 id 判断
    galleryToComic(item) {
        const tagIds = (item.tag_ids || []).map(String)
        const language = tagIds.includes('12227') ? 'English' :
            tagIds.includes('6346') ? '日本語' :
                tagIds.includes('29963') ? '中文' : ''
        return new Comic({
            id: String(item.id),
            title: item.english_title || item.japanese_title || String(item.id),
            subTitle: (item.num_pages ? item.num_pages + 'P' : ''),
            cover: this.imageUrl(item.thumbnail, 't'),
            description: language,
            language,
            tags: [],
            maxPage: item.num_pages,
        })
    }

    // 宿主会把选项值按第一个 "-" 截开传 value（排行榜），搜索则传完整选项串；
    // 两种都兼容：正则里 ptoday/pweek/pmonth 是给数字短键用的别名
    sortValue(value) {
        const s = String(value == null ? '' : value)
        if (/ptoday|popular-today|日榜|今天/.test(s)) return 'popular-today'
        if (/pweek|popular-week|周榜|本周|一周/.test(s)) return 'popular-week'
        if (/pmonth|popular-month|月榜|本月/.test(s)) return 'popular-month'
        if (/popular|总榜|人气|最高/.test(s)) return 'popular'
        return 'date'
    }

    async searchApi(query, page, sort) {
        return this.request('GET', '/search?query=' +
            encodeURIComponent(query || '*') + '&page=' + page + '&sort=' + this.sortValue(sort))
    }

    parseList(response) {
        if (!response || !Array.isArray(response.result) ||
            !Number.isInteger(response.num_pages) || response.num_pages < 0) {
            throw new Error('nhentai 列表返回结构异常')
        }
        return {
            comics: response.result.map(item => this.galleryToComic(item)),
            maxPage: Math.max(1, response.num_pages),
        }
    }

    // 探索页只出首页内容（引擎的 explore 没有翻页入口）：今日热门 + 最新上传
    explore = [{
        title: 'nhentai',
        type: 'multiPartPage',
        load: async () => {
            this.requireLogin()
            const popular = await this.searchApi('', 1, 'popular-today')
                .then(data => ({ data }), error => ({ error }))
            const latest = await this.searchApi('', 1, 'date')
                .then(data => ({ data }), error => ({ error }))
            if (popular.error && latest.error) throw popular.error
            const sections = []
            if (!popular.error) {
                sections.push({ title: '今日热门', comics: this.parseList(popular.data).comics })
            }
            if (!latest.error) {
                sections.push({ title: '最新上传', comics: this.parseList(latest.data).comics })
            }
            return sections
        },
    }]

    category = {
        title: 'nhentai',
        key: 'nhentai',
        enableRankingPage: true,
        parts: [
            { name: '语言', type: 'fixed', categories: ['全部', '中文', '日本語', 'English'],
                itemType: 'category', categoryParams: ['', 'language:chinese', 'language:japanese', 'language:english'] },
            { name: '分类', type: 'fixed',
                categories: ['同人志', '漫画', '画集CG', '游戏CG', '欧美', '图片集', '非H'],
                itemType: 'category',
                categoryParams: ['category:doujinshi', 'category:manga', 'category:artistcg',
                    'category:gamecg', 'category:western', 'category:imageset', 'category:non-h'] },
            { name: '热门标签', type: 'fixed',
                categories: ['全彩', '无修正', '中出', '连裤袜', '女高中生', '女仆', '女教师', '人妻', '姐妹', '兽耳', '泳装', '体操服'],
                itemType: 'category',
                categoryParams: ['tag:"full color"', 'tag:"uncensored"', 'tag:"nakadashi"',
                    'tag:"stockings"', 'tag:"schoolgirl uniform"', 'tag:"maid"', 'tag:"teacher"',
                    'tag:"married"', 'tag:"sister"', 'tag:"kemonomimi"', 'tag:"swimsuit"', 'tag:"gymnastics uniform"'] },
        ],
    }

    categoryComics = {
        optionList: [
            { title: '排序', options: ['date-最新', 'popular-总人气', 'pweek-周榜', 'ptoday-日榜', 'pmonth-月榜'] },
        ],
        load: async (category, param, options, page) => {
            // param 就是分类部件给的原始查询串（'' / 'language:chinese' / 'tag:"full color"'）
            return this.parseList(await this.searchApi(String(param || ''), page, options?.[0]))
        },
        ranking: {
            options: ['ptoday-日榜', 'pweek-周榜', 'pmonth-月榜', 'popular-总人气'],
            load: async (option, page) =>
                this.parseList(await this.searchApi('', page, this.sortValue(option))),
        },
    }

    search = {
        optionList: [
            { title: '排序', options: ['date-最新', 'popular-总人气', 'pweek-周榜', 'ptoday-日榜', 'pmonth-月榜'] },
            { type: 'select', title: '语言', options: ['all-全部', 'chinese-中文', 'japanese-日语', 'english-英语'], default: 'all' },
        ],
        load: async (keyword, options, page) => {
            this.requireLogin()
            // 站点搜索语法：artist:x / group:x / parody:x / character:x / tag:x / language:x，
            // 还支持 pages:>20、favorites:>500 之类；用户手输的照原样透传
            let query = String(keyword || '').trim()
            const language = String(options?.[1] || 'all')
            if (language !== 'all' && !/(^|\s)language:/i.test(query)) {
                query = (query + ' language:' + language).trim()
            }
            return this.parseList(await this.searchApi(query, page, options?.[0]))
        },
    }

    relativeTime(seconds) {
        const elapsed = Date.now() - seconds * 1000
        if (elapsed < 0) return ''
        const days = Math.floor(elapsed / 86400000)
        if (days > 360) return Math.floor(days / 360) + ' 年前'
        if (days > 30) return Math.floor(days / 30) + ' 个月前'
        if (Math.floor(elapsed / 3600000) > 24) return days + ' 天前'
        if (Math.floor(elapsed / 60000) > 60) return Math.floor(elapsed / 3600000) + ' 小时前'
        if (Math.floor(elapsed / 1000) > 60) return Math.floor(elapsed / 60000) + ' 分钟前'
        return '刚刚'
    }

    comic = {
        loadInfo: async (target) => {
            this.requireLogin()
            const id = this.comicId(target)
            const gallery = await this.request('GET', '/galleries/' + id)
            const title = gallery.title || {}
            const tags = {}
            const groupNames = {
                tag: '标签', artist: '画师', group: '社团', parody: '原作',
                character: '角色', language: '语言', category: '分类',
            }
            for (const tag of gallery.tags || []) {
                if (tag.type === 'language' && ['translated', 'rewrite'].includes(tag.name)) continue
                const group = groupNames[tag.type] || tag.type
                if (!tags[group]) tags[group] = []
                tags[group].push(tag.name)
            }
            if (gallery.upload_date > 0) tags['时间'] = [this.relativeTime(gallery.upload_date)]
            // 相关推荐：拿前三个 tag 搜人气最高的 —— 可选步骤，失败不挡详情
            let recommend = []
            try {
                const query = (gallery.tags || []).filter(t => t.type === 'tag')
                    .slice(0, 3).map(t => 'tag:"' + t.name + '"').join(' ')
                if (query) {
                    const result = await this.searchApi(query, 1, 'popular')
                    recommend = (result.result || []).filter(item => String(item.id) !== id)
                        .slice(0, 6).map(item => this.galleryToComic(item))
                }
            } catch (_) { }
            let isFavorite = false
            if (this.logged) {
                try {
                    const result = await this.request('GET', '/galleries/' + id + '/favorite', null, true)
                    isFavorite = result.favorited === true
                } catch (_) { }
            }
            const subtitle = title.japanese && title.japanese !== title.english ? title.japanese : ''
            const details = new ComicDetails({
                title: title.english || title.japanese || title.pretty || id,
                subtitle,
                subTitle: subtitle,
                cover: this.imageUrl(gallery.cover?.path, 't'),
                tags,
                thumbnails: (gallery.pages || []).map(p => this.imageUrl(p.thumbnail, 't')),
                recommend,
                isFavorite,
                maxPage: gallery.num_pages,
                url: this.baseUrl + '/g/' + id + '/',
            })
            return details
        },
        // 详情已把整本页地址全给了（v2 的 pages[].path），直接出全量地址，无需惰性解析
        loadEp: async (target, epId) => {
            this.requireLogin()
            const gallery = await this.request('GET', '/galleries/' + this.comicId(target))
            return { images: (gallery.pages || []).map(p => this.imageUrl(p.path, 'i')) }
        },
        onImageLoad: () => ({ headers: { 'User-Agent': this.webviewUa } }),
        onThumbnailLoad: () => ({ headers: { 'User-Agent': this.webviewUa } }),
        loadComments: async (target, subId, page, replyTo) => {
            this.requireLogin()
            if (page > 1) return { comments: [], maxPage: 1 }
            const result = await this.request('GET', '/galleries/' + this.comicId(target) + '/comments')
            const items = Array.isArray(result) ? result :
                (result.comments ?? result.result ?? result.items ?? [])
            return {
                comments: (Array.isArray(items) ? items : []).filter(c => c && typeof c === 'object').map(c => {
                    const poster = c.poster || {}
                    const avatar = poster.avatar_url || ''
                    return new Comment({
                        id: c.id == null ? undefined : String(c.id),
                        userName: poster.username || '',
                        avatar: avatar && !avatar.startsWith('http') ?
                            'https://i1.nhentai.net/' + avatar : avatar,
                        content: c.body || '',
                        time: c.post_date ? this.relativeTime(c.post_date) : '',
                    })
                }),
                maxPage: 1,
            }
        },
        onClickTag: (namespace, tag) => {
            // 详情页标签分组的中文组名 → 站点搜索命名空间；分类没有对应搜索语法，不给跳转
            const type = {
                '原作': 'parody', '角色': 'character', '标签': 'tag',
                '画师': 'artist', '社团': 'group', '语言': 'language',
            }[namespace]
            if (!type) return null
            return { page: 'category', attributes: { category: tag, param: type + ':"' + tag + '"' } }
        },
        searchSimilar: (title, subTitle) => {
            let t = subTitle || title
            t = t.replace(/\[.*?\]/g, '').replace(/\(.*?\)/g, '')
            if (t.trim() === '') return null
            return '"' + t.trim() + '"'
        },
        idMatch: '^(\\d+|nh\\d+|nhentai\\d+)$',
        link: {
            domains: ['nhentai.net'],
            linkToId: url => /^https?:\/\/nhentai\.net\/g\/(\d+)(?:\/|$)/.exec(url)?.[1] || null,
        },
    }

    account = {
        // 站点登录表单带 Cloudflare Turnstile + PoW，纯 API 密码登录被 "CAPTCHA solution
        // is required" 拦死 —— 只能网页登录。2026-12 站点改版后登录态是服务端会话
        // Cookie（名字不固定、网页前端自己也不带令牌头），宿主全量抓 Cookie 进 jar，
        // 判定「登录成功」= jar 里有非杂项 Cookie。
        loginWithWebview: {
            url: 'https://nhentai.net/login/?next=/',
            checkStatus: () => false,
            onLoginSuccess: async () => {
                const tokens = await this.tokens()
                if (tokens.access_token) return
                const session = await this.sessionCookies()
                if (!session.length) {
                    // 附上 jar 里实际的 Cookie 名——用户截图即可诊断站点到底发了什么
                    const all = await Network.getCookies(this.baseUrl)
                    const names = (all || []).map(c => c.name).join(', ') || '（空）'
                    throw new Error('没有拿到登录令牌。站点 Cookie 里只有：' + names +
                        '。如果这里面看不到任何账号相关的名字，说明站点根本没把登录态写进 Cookie —— 请把这一幕截图发给开发者。')
                }
            },
        },
        logout: () => {
            // 会话 Cookie 名不固定，把 nhentai 域下全部非杂项 Cookie 清掉才算退干净
            Network.getCookies(this.baseUrl).then(async cookies => {
                const noise = new Set(this.NOISE_COOKIES)
                const names = (cookies || []).filter(c => !noise.has(c.name)).map(c => c.name)
                if (names.length) Network.deleteCookies(this.baseUrl, names)
            })
            this.deleteData('__webviewCookie')
        },
    }

    favorites = {
        multiFolder: false,
        loadComics: async (page, folder) => {
            this.requireLogin()
            return this.parseList(await this.request('GET', '/favorites?page=' + page, null, true))
        },
        addOrDelFavorite: async (target, folderId, isAdding) => {
            this.requireLogin()
            const result = await this.request(isAdding ? 'POST' : 'DELETE',
                '/galleries/' + this.comicId(target) + '/favorite', null, true)
            if (typeof result.favorited === 'boolean' && result.favorited !== isAdding) {
                throw new Error('收藏状态更新失败')
            }
            return true
        },
    }
}

