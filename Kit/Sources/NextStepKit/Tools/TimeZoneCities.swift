import Foundation

// 0.24.0 A21：时区的城市表。178 个城市、252 个中文叫法（含多个城市共用一个时区：西雅图和旧金山都是美西）+ 英文缩写 + 「美东时间」这类区域叫法。
// 显示时用用户说的那个城市名（说「西雅图」就显示西雅图，不再显示成「旧金山」）。再往外，英文城市名按系统时区库补（Lisbon、Reykjavik…）。
// 每行：中文名（/ 分隔别名） | 英文名 | 时区 id | 英文别名（, 分隔，可空）

enum TimeZoneCities {
    struct City: Equatable, Sendable {
        let zh: String
        let en: String
        let id: String
        /// 全部叫法（小写，中英文都有）
        let aliases: [String]
    }

    private static let raw = """
    北京/中国/北京时间|Beijing|Asia/Shanghai|china,bj,cst
    上海|Shanghai|Asia/Shanghai|sh
    广州|Guangzhou|Asia/Shanghai|
    深圳|Shenzhen|Asia/Shanghai|
    成都|Chengdu|Asia/Shanghai|
    重庆|Chongqing|Asia/Shanghai|
    杭州|Hangzhou|Asia/Shanghai|
    南京|Nanjing|Asia/Shanghai|
    武汉|Wuhan|Asia/Shanghai|
    西安|Xi'an|Asia/Shanghai|xian
    天津|Tianjin|Asia/Shanghai|
    青岛|Qingdao|Asia/Shanghai|
    厦门|Xiamen|Asia/Shanghai|
    长沙|Changsha|Asia/Shanghai|
    苏州|Suzhou|Asia/Shanghai|
    哈尔滨|Harbin|Asia/Shanghai|
    沈阳|Shenyang|Asia/Shanghai|
    大连|Dalian|Asia/Shanghai|
    昆明|Kunming|Asia/Shanghai|
    郑州|Zhengzhou|Asia/Shanghai|
    济南|Jinan|Asia/Shanghai|
    福州|Fuzhou|Asia/Shanghai|
    合肥|Hefei|Asia/Shanghai|
    南昌|Nanchang|Asia/Shanghai|
    贵阳|Guiyang|Asia/Shanghai|
    南宁|Nanning|Asia/Shanghai|
    海口|Haikou|Asia/Shanghai|
    三亚|Sanya|Asia/Shanghai|
    兰州|Lanzhou|Asia/Shanghai|
    太原|Taiyuan|Asia/Shanghai|
    石家庄|Shijiazhuang|Asia/Shanghai|
    长春|Changchun|Asia/Shanghai|
    呼和浩特|Hohhot|Asia/Shanghai|
    银川|Yinchuan|Asia/Shanghai|
    西宁|Xining|Asia/Shanghai|
    拉萨|Lhasa|Asia/Shanghai|
    宁波|Ningbo|Asia/Shanghai|
    无锡|Wuxi|Asia/Shanghai|
    香港|Hong Kong|Asia/Hong_Kong|hongkong,hk,hkt
    澳门|Macau|Asia/Macau|macao
    台北/台湾|Taipei|Asia/Taipei|taiwan
    高雄|Kaohsiung|Asia/Taipei|
    东京/日本|Tokyo|Asia/Tokyo|japan,tyo,jst
    大阪|Osaka|Asia/Tokyo|
    京都|Kyoto|Asia/Tokyo|
    札幌|Sapporo|Asia/Tokyo|
    福冈|Fukuoka|Asia/Tokyo|
    名古屋|Nagoya|Asia/Tokyo|
    横滨|Yokohama|Asia/Tokyo|
    首尔/韩国|Seoul|Asia/Seoul|korea,kst
    釜山|Busan|Asia/Seoul|pusan
    平壤|Pyongyang|Asia/Pyongyang|
    新加坡|Singapore|Asia/Singapore|sg,sgt
    吉隆坡/马来西亚|Kuala Lumpur|Asia/Kuala_Lumpur|malaysia,kl
    曼谷/泰国|Bangkok|Asia/Bangkok|thailand
    胡志明市/西贡|Ho Chi Minh City|Asia/Ho_Chi_Minh|saigon,ho chi minh
    河内/越南|Hanoi|Asia/Ho_Chi_Minh|vietnam
    雅加达/印尼|Jakarta|Asia/Jakarta|indonesia,wib
    巴厘岛|Bali|Asia/Makassar|denpasar
    马尼拉/菲律宾|Manila|Asia/Manila|philippines,pht
    金边|Phnom Penh|Asia/Phnom_Penh|
    仰光|Yangon|Asia/Yangon|rangoon
    万象|Vientiane|Asia/Vientiane|
    新德里/德里/印度|New Delhi|Asia/Kolkata|delhi,new delhi,india,ist
    孟买|Mumbai|Asia/Kolkata|bombay
    班加罗尔|Bengaluru|Asia/Kolkata|bangalore
    加尔各答|Kolkata|Asia/Kolkata|calcutta
    达卡/孟加拉|Dhaka|Asia/Dhaka|bangladesh
    加德满都/尼泊尔|Kathmandu|Asia/Kathmandu|nepal
    科伦坡|Colombo|Asia/Colombo|
    卡拉奇|Karachi|Asia/Karachi|pakistan
    伊斯兰堡|Islamabad|Asia/Karachi|
    喀布尔|Kabul|Asia/Kabul|
    迪拜/阿联酋|Dubai|Asia/Dubai|uae,gst
    阿布扎比|Abu Dhabi|Asia/Dubai|
    多哈/卡塔尔|Doha|Asia/Qatar|qatar
    利雅得/沙特|Riyadh|Asia/Riyadh|saudi
    德黑兰|Tehran|Asia/Tehran|iran
    巴格达|Baghdad|Asia/Baghdad|
    伊斯坦布尔/土耳其|Istanbul|Europe/Istanbul|turkey
    特拉维夫/耶路撒冷|Tel Aviv|Asia/Jerusalem|jerusalem,israel
    贝鲁特|Beirut|Asia/Beirut|
    安曼|Amman|Asia/Amman|
    阿拉木图|Almaty|Asia/Almaty|
    塔什干|Tashkent|Asia/Tashkent|
    乌兰巴托/蒙古|Ulaanbaatar|Asia/Ulaanbaatar|mongolia
    悉尼/澳洲/澳大利亚|Sydney|Australia/Sydney|australia,aest,aedt
    墨尔本|Melbourne|Australia/Melbourne|
    堪培拉|Canberra|Australia/Sydney|
    布里斯班|Brisbane|Australia/Brisbane|
    珀斯|Perth|Australia/Perth|awst
    阿德莱德|Adelaide|Australia/Adelaide|acst,acdt
    达尔文|Darwin|Australia/Darwin|
    奥克兰/新西兰|Auckland|Pacific/Auckland|new zealand,nzst,nzdt
    惠灵顿|Wellington|Pacific/Auckland|
    斐济|Fiji|Pacific/Fiji|
    关岛|Guam|Pacific/Guam|
    檀香山/夏威夷|Honolulu|Pacific/Honolulu|hawaii,hst
    伦敦/英国|London|Europe/London|uk,ldn,bst
    爱丁堡|Edinburgh|Europe/London|
    曼彻斯特|Manchester|Europe/London|
    都柏林/爱尔兰|Dublin|Europe/Dublin|ireland
    巴黎/法国|Paris|Europe/Paris|france
    柏林/德国|Berlin|Europe/Berlin|germany,cet,cest
    法兰克福|Frankfurt|Europe/Berlin|
    慕尼黑|Munich|Europe/Berlin|
    汉堡|Hamburg|Europe/Berlin|
    阿姆斯特丹/荷兰|Amsterdam|Europe/Amsterdam|netherlands
    布鲁塞尔/比利时|Brussels|Europe/Brussels|belgium
    罗马/意大利|Rome|Europe/Rome|italy
    米兰|Milan|Europe/Rome|
    马德里/西班牙|Madrid|Europe/Madrid|spain
    巴塞罗那|Barcelona|Europe/Madrid|
    里斯本/葡萄牙|Lisbon|Europe/Lisbon|portugal
    维也纳/奥地利|Vienna|Europe/Vienna|austria
    苏黎世/瑞士|Zurich|Europe/Zurich|switzerland
    日内瓦|Geneva|Europe/Zurich|
    斯德哥尔摩/瑞典|Stockholm|Europe/Stockholm|sweden
    哥本哈根/丹麦|Copenhagen|Europe/Copenhagen|denmark
    奥斯陆/挪威|Oslo|Europe/Oslo|norway
    赫尔辛基/芬兰|Helsinki|Europe/Helsinki|finland,eet,eest
    华沙/波兰|Warsaw|Europe/Warsaw|poland
    布拉格/捷克|Prague|Europe/Prague|czech
    布达佩斯/匈牙利|Budapest|Europe/Budapest|hungary
    雅典/希腊|Athens|Europe/Athens|greece
    布加勒斯特/罗马尼亚|Bucharest|Europe/Bucharest|romania
    贝尔格莱德/塞尔维亚|Belgrade|Europe/Belgrade|serbia
    基辅/乌克兰|Kyiv|Europe/Kyiv|kiev,ukraine
    莫斯科/俄罗斯|Moscow|Europe/Moscow|russia,msk
    圣彼得堡|Saint Petersburg|Europe/Moscow|st petersburg
    雷克雅未克/冰岛|Reykjavik|Atlantic/Reykjavik|iceland
    开罗/埃及|Cairo|Africa/Cairo|egypt
    约翰内斯堡/南非|Johannesburg|Africa/Johannesburg|south africa
    开普敦|Cape Town|Africa/Johannesburg|
    拉各斯/尼日利亚|Lagos|Africa/Lagos|nigeria
    内罗毕/肯尼亚|Nairobi|Africa/Nairobi|kenya
    亚的斯亚贝巴/埃塞俄比亚|Addis Ababa|Africa/Addis_Ababa|ethiopia
    卡萨布兰卡/摩洛哥|Casablanca|Africa/Casablanca|morocco
    阿尔及尔|Algiers|Africa/Algiers|
    阿克拉/加纳|Accra|Africa/Accra|ghana
    纽约/美东/美东时间|New York|America/New_York|newyork,nyc,ny,est,edt,eastern
    华盛顿|Washington|America/New_York|washington dc,dc
    波士顿|Boston|America/New_York|
    费城|Philadelphia|America/New_York|
    迈阿密|Miami|America/New_York|
    亚特兰大|Atlanta|America/New_York|
    底特律|Detroit|America/Detroit|
    多伦多|Toronto|America/Toronto|
    蒙特利尔|Montreal|America/Toronto|
    芝加哥/美中/美中时间|Chicago|America/Chicago|cdt,central
    休斯顿|Houston|America/Chicago|
    达拉斯|Dallas|America/Chicago|
    奥斯汀|Austin|America/Chicago|
    新奥尔良|New Orleans|America/Chicago|
    丹佛/山地时间|Denver|America/Denver|mst,mdt,mountain
    盐湖城|Salt Lake City|America/Denver|
    凤凰城|Phoenix|America/Phoenix|
    旧金山/三藩市|San Francisco|America/Los_Angeles|sf
    洛杉矶|Los Angeles|America/Los_Angeles|la
    西雅图|Seattle|America/Los_Angeles|
    圣何塞|San Jose|America/Los_Angeles|
    圣地亚哥|San Diego|America/Los_Angeles|
    拉斯维加斯|Las Vegas|America/Los_Angeles|
    波特兰|Portland|America/Los_Angeles|
    美西/美西时间|Pacific Time|America/Los_Angeles|pst,pdt,pacific
    温哥华|Vancouver|America/Vancouver|
    安克雷奇/阿拉斯加|Anchorage|America/Anchorage|alaska,akst,akdt
    墨西哥城/墨西哥|Mexico City|America/Mexico_City|mexico
    哈瓦那/古巴|Havana|America/Havana|cuba
    巴拿马|Panama|America/Panama|
    波哥大/哥伦比亚|Bogota|America/Bogota|colombia
    利马/秘鲁|Lima|America/Lima|peru
    智利圣地亚哥|Santiago|America/Santiago|chile
    加拉加斯/委内瑞拉|Caracas|America/Caracas|venezuela
    布宜诺斯艾利斯/阿根廷|Buenos Aires|America/Argentina/Buenos_Aires|argentina
    圣保罗/巴西|São Paulo|America/Sao_Paulo|sao paulo,brazil,brt
    里约热内卢|Rio de Janeiro|America/Sao_Paulo|rio
    UTC/协调世界时/格林尼治/格林尼治时间|UTC|UTC|utc,gmt,greenwich
    """

    static let cities: [City] = {
        raw.split(separator: "\n").compactMap { line in
            let p = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 4 else { return nil }
            let zhs = p[0].split(separator: "/").map(String.init)
            let extra = p[3].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            let aliases = zhs.map { $0.lowercased() } + [p[1].lowercased()] + extra
            return City(zh: zhs[0], en: p[1], id: p[2], aliases: Array(Set(aliases)))
        }
    }()

    /// 每个时区 id 的第一个城市（窗口里下拉的显示名；说了别的城市时用 fromName / toName 覆盖）
    static let canonical: [String: City] = {
        var out: [String: City] = [:]
        for c in cities where out[c.id] == nil { out[c.id] = c }
        return out
    }()

    /// 下拉里列出的时区（每个 id 一项，按表里出现的顺序）
    static let zoneIDs: [String] = {
        var seen = Set<String>(), out: [String] = []
        for c in cities where seen.insert(c.id).inserted { out.append(c.id) }
        return out
    }()

    /// 单独作为「时区叫法」的缩写：只在没有其它城市、或者紧跟时刻（3pm PST）时才算
    static let abbreviations: Set<String> = ["est", "edt", "pst", "pdt", "cdt", "mst", "mdt", "akst", "akdt", "hst", "jst", "kst", "hkt", "sgt", "ist", "gst", "msk", "cet", "cest", "eet", "eest", "bst", "gmt", "utc", "aest", "aedt", "acst", "acdt", "awst", "nzst", "nzdt", "brt", "pht", "wib"]
    /// 美国时区缩写按当地时间（含夏令时）算，结果下面提醒一句
    static let usAbbreviations: Set<String> = ["est", "edt", "pst", "pdt", "cdt", "mst", "mdt"]

    /// 英文城市名（系统时区库里的）：补表里没有的，如 Lisbon 之外的 Reykjavik、Winnipeg
    static let systemAliases: [(alias: String, id: String, name: String)] = {
        let covered = Set(cities.flatMap(\.aliases))
        var out: [(String, String, String)] = []
        for id in TimeZone.knownTimeZoneIdentifiers {
            let parts = id.split(separator: "/")
            guard parts.count == 2, let last = parts.last else { continue }
            let name = last.replacingOccurrences(of: "_", with: " ")
            let key = name.lowercased()
            guard key.count >= 4, !covered.contains(key) else { continue }
            out.append((key, id, name))
        }
        return out.sorted { $0.0.count > $1.0.count }
    }()

    static func city(named alias: String) -> City? {
        let a = alias.lowercased()
        return cities.first { $0.aliases.contains(a) }
    }
}
