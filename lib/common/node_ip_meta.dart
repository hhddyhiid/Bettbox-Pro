/// 節點 → 出口 IP 體質的對照表（Pro 功能）。
///
/// 兩層資料：
/// 1. **實測**：對某個節點跑過「測 IP 體質」後，把類型／地區／評分記下來。
/// 2. **推測**：還沒實測的節點，用節點名稱與標籤猜類型與地區（旗幟 emoji、
///    常見國家名、`edu`／`家宽`／`机房` 等關鍵字）。
///
/// 節點清單的篩選 chips 兩層都用，實測永遠蓋過推測。
library;

import 'dart:async';
import 'dart:convert';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const String _storeKey = 'node_ip_meta_v1';

class NodeIpMeta {
  final IpNetworkType type;
  final String countryCode;
  final String country;
  final int score;
  final bool tested;
  final DateTime updatedAt;

  const NodeIpMeta({
    this.type = IpNetworkType.unknown,
    this.countryCode = '',
    this.country = '',
    this.score = 0,
    this.tested = false,
    required this.updatedAt,
  });

  factory NodeIpMeta.fromReport(IpQualityReport report) => NodeIpMeta(
    type: report.type,
    countryCode: report.countryCode,
    country: report.country,
    score: report.score,
    tested: true,
    updatedAt: DateTime.now(),
  );

  factory NodeIpMeta.fromJson(Map<String, Object?> json) => NodeIpMeta(
    type: ipNetworkTypeFromKey(json['t']),
    countryCode: json['cc']?.toString() ?? '',
    country: json['c']?.toString() ?? '',
    score: (json['s'] as num?)?.toInt() ?? 0,
    tested: json['x'] == true,
    updatedAt:
        DateTime.tryParse(json['at']?.toString() ?? '') ?? DateTime.now(),
  );

  Map<String, Object?> toJson() => {
    't': type.name,
    'cc': countryCode,
    'c': country,
    's': score,
    'x': tested,
    'at': updatedAt.toIso8601String(),
  };

  NodeIpMeta copyWith({
    IpNetworkType? type,
    String? countryCode,
    String? country,
    int? score,
    bool? tested,
  }) => NodeIpMeta(
    type: type ?? this.type,
    countryCode: countryCode ?? this.countryCode,
    country: country ?? this.country,
    score: score ?? this.score,
    tested: tested ?? this.tested,
    updatedAt: DateTime.now(),
  );
}

/// 節點名稱 → 國家碼（旗幟 emoji 優先，其次關鍵字）。
String detectCountryCodeFromName(String name) {
  final emoji = _countryCodeFromEmoji(name);
  if (emoji != null) return emoji;
  final lower = name.toLowerCase();
  var best = '';
  var bestIndex = -1;
  for (final entry in _countryKeywords.entries) {
    for (final keyword in entry.value) {
      final index = _indexOfKeyword(lower, keyword);
      if (index >= 0 && (bestIndex < 0 || index < bestIndex)) {
        bestIndex = index;
        best = entry.key;
      }
    }
  }
  return best;
}

/// 短的英文國碼（`us`、`in`、`id`…）要整字比對，避免 `russia` 被判成 US。
int _indexOfKeyword(String lower, String keyword) {
  final isShortAscii =
      keyword.length <= 3 && RegExp(r'^[a-z]+$').hasMatch(keyword);
  if (!isShortAscii) return lower.indexOf(keyword);
  final reg = RegExp(
    '(?<![a-z0-9])${RegExp.escape(keyword)}(?![a-z0-9])',
  );
  final match = reg.firstMatch(lower);
  return match?.start ?? -1;
}

String? _countryCodeFromEmoji(String text) {
  final runes = text.runes.toList();
  for (var i = 0; i < runes.length - 1; i++) {
    final first = runes[i];
    final second = runes[i + 1];
    if (first >= 0x1F1E6 && first <= 0x1F1FF) {
      if (second >= 0x1F1E6 && second <= 0x1F1FF) {
        return String.fromCharCodes([
          0x41 + (first - 0x1F1E6),
          0x41 + (second - 0x1F1E6),
        ]);
      }
    }
  }
  return null;
}

/// 節點名稱 → IP 類型推測。
IpNetworkType guessTypeFromName(String name) {
  final lower = name.toLowerCase();
  if (_containsAny(lower, const [
    '教育',
    '大學',
    '大学',
    '學術',
    '学术',
    '科研',
    '学校',
    '學校',
    'edu',
    'university',
    'college',
    'campus',
    'academic',
  ])) {
    return IpNetworkType.education;
  }
  if (_containsAny(lower, const [
    '家宽',
    '家寬',
    '住宅',
    '家庭',
    'residential',
    'home',
    'hfc',
    'ftth',
    'cable',
  ])) {
    return IpNetworkType.residential;
  }
  if (_containsAny(lower, const [
    '商宽',
    '商寬',
    '企業',
    '企业',
    'business',
    'enterprise',
    'corporation',
  ])) {
    return IpNetworkType.business;
  }
  if (_containsAny(lower, const [
    '移动',
    '移動',
    'mobile',
    '5g',
    '4g',
    'lte',
    'cellular',
  ])) {
    return IpNetworkType.mobile;
  }
  if (_containsAny(lower, const [
    '机房',
    '機房',
    '云',
    '雲',
    'cloud',
    'vps',
    'datacenter',
    'data center',
    'idc',
    'aws',
    'azure',
    'gcp',
    'oracle',
    '甲骨文',
    '阿里',
    '腾讯',
    '騰訊',
    'hosting',
    'hetzner',
    'vultr',
    'digitalocean',
    'linode',
  ])) {
    return IpNetworkType.datacenter;
  }
  if (_containsAny(lower, const ['代理', 'proxy', 'vpn', 'tor', '中转', '中轉'])) {
    return IpNetworkType.proxy;
  }
  return IpNetworkType.unknown;
}

bool _containsAny(String text, List<String> keywords) =>
    keywords.any(text.contains);

const Map<String, List<String>> _countryKeywords = {
  'HK': ['香港', 'hong kong', 'hongkong', 'hk', '深港', 'hkg'],
  'TW': ['台湾', '台灣', '臺灣', 'taiwan', 'tpe', '台北'],
  'JP': ['日本', 'japan', 'jp', '东京', '東京', 'tokyo', '大阪', 'osaka'],
  'SG': ['新加坡', 'singapore', 'sg', '狮城', '獅城'],
  'US': [
    '美国',
    '美國',
    'united states',
    'usa',
    'us',
    '洛杉矶',
    '洛杉磯',
    'los angeles',
    '圣何塞',
    '圣荷西',
    '硅谷',
    '西雅图',
    '纽约',
    '紐約',
    '达拉斯',
    '凤凰城',
    '芝加哥',
    '迈阿密',
    '阿什本',
    'ashburn',
  ],
  'KR': ['韩国', '韓國', 'korea', 'kr', '首尔', '首爾', 'seoul'],
  'DE': ['德国', '德國', 'germany', 'de', '法兰克福', '法蘭克福', 'frankfurt'],
  'GB': ['英国', '英國', 'united kingdom', 'uk', 'gb', '伦敦', '倫敦', 'london'],
  'FR': ['法国', '法國', 'france', 'fr', '巴黎', 'paris'],
  'NL': ['荷兰', '荷蘭', 'netherlands', 'nl', '阿姆斯特丹', 'amsterdam'],
  'RU': ['俄罗斯', '俄羅斯', 'russia', 'ru', '莫斯科', 'moscow'],
  'IN': ['印度', 'india', 'in', '孟买', 'mumbai'],
  'VN': ['越南', 'vietnam', 'vn', '河内', '胡志明'],
  'TH': ['泰国', '泰國', 'thailand', 'th', '曼谷', 'bangkok'],
  'MY': ['马来西亚', '馬來西亞', 'malaysia', 'my', '吉隆坡'],
  'ID': ['印尼', '印度尼西亚', 'indonesia', 'id', '雅加达'],
  'PH': ['菲律宾', '菲律賓', 'philippines', 'ph', '马尼拉'],
  'AU': ['澳大利亚', '澳洲', 'australia', 'au', '悉尼', 'sydney'],
  'CA': ['加拿大', 'canada', 'ca', '多伦多', '蒙特利尔'],
  'BR': ['巴西', 'brazil', 'br', '圣保罗'],
  'TR': ['土耳其', 'turkey', 'tr', '伊斯坦布尔'],
  'AE': ['阿联酋', '阿聯酋', 'emirates', 'ae', '迪拜', 'dubai'],
  'PL': ['波兰', '波蘭', 'poland', 'pl', '华沙'],
  'CH': ['瑞士', 'switzerland', 'ch', '苏黎世'],
  'ES': ['西班牙', 'spain', 'es', '马德里'],
  'IT': ['意大利', 'italy', 'it', '米兰'],
  'SE': ['瑞典', 'sweden', 'se', '斯德哥尔摩'],
  'NO': ['挪威', 'norway', 'no', '奥斯陆'],
  'FI': ['芬兰', '芬蘭', 'finland', 'fi', '赫尔辛基'],
  'DK': ['丹麦', '丹麥', 'denmark', 'dk', '哥本哈根'],
  'IE': ['爱尔兰', '愛爾蘭', 'ireland', 'ie', '都柏林'],
  'AT': ['奥地利', '奧地利', 'austria', 'at', '维也纳'],
  'CZ': ['捷克', 'czech', 'cz', '布拉格'],
  'UA': ['乌克兰', '烏克蘭', 'ukraine', 'ua', '基辅'],
  'AR': ['阿根廷', 'argentina', 'ar', '布宜诺斯艾利斯'],
  'CL': ['智利', 'chile', 'cl', '圣地亚哥'],
  'MX': ['墨西哥', 'mexico', 'mx'],
  'ZA': ['南非', 'south africa', 'za', '约翰内斯堡'],
  'EG': ['埃及', 'egypt', 'eg', '开罗'],
  'NG': ['尼日利亚', 'nigeria', 'ng', '拉各斯'],
  'PK': ['巴基斯坦', 'pakistan', 'pk', '卡拉奇'],
  'BD': ['孟加拉', 'bangladesh', 'bd', '达卡'],
  'NP': ['尼泊尔', '尼泊爾', 'nepal', 'np', '加德满都'],
  'KZ': ['哈萨克', '哈薩克', 'kazakhstan', 'kz'],
  'IL': ['以色列', 'israel', 'il', '特拉维夫'],
  'SA': ['沙特', 'saudi', 'sa', '利雅得'],
  'QA': ['卡塔尔', '卡塔爾', 'qatar', 'qa', '多哈'],
  'MN': ['蒙古', 'mongolia', 'mn', '乌兰巴托'],
  'MO': ['澳门', '澳門', 'macau', 'mo'],
  'KH': ['柬埔寨', 'cambodia', 'kh', '金边'],
  'MM': ['缅甸', '緬甸', 'myanmar', 'mm', '仰光'],
  'NZ': ['新西兰', '紐西蘭', 'new zealand', 'nz', '奥克兰'],
  'GU': ['关岛', '關島', 'guam', 'gu'],
  'PR': ['波多黎各', 'puerto rico', 'pr'],
  'CO': ['哥伦比亚', '哥倫比亞', 'colombia', 'co', '波哥大'],
  'PE': ['秘鲁', '秘魯', 'peru', 'pe', '利马'],
  'RO': ['罗马尼亚', '羅馬尼亞', 'romania', 'ro', '布加勒斯特'],
  'HU': ['匈牙利', 'hungary', 'hu', '布达佩斯'],
  'GR': ['希腊', '希臘', 'greece', 'gr', '雅典'],
  'PT': ['葡萄牙', 'portugal', 'pt', '里斯本'],
  'BE': ['比利时', '比利時', 'belgium', 'be', '布鲁塞尔'],
  'LT': ['立陶宛', 'lithuania', 'lt'],
  'LV': ['拉脱维亚', '拉脫維亞', 'latvia', 'lv'],
  'EE': ['爱沙尼亚', '愛沙尼亞', 'estonia', 'ee'],
  'BG': ['保加利亚', '保加利亞', 'bulgaria', 'bg'],
  'RS': ['塞尔维亚', '塞爾維亞', 'serbia', 'rs'],
  'HR': ['克罗地亚', '克羅埃西亞', 'croatia', 'hr'],
  'SK': ['斯洛伐克', 'slovakia', 'sk'],
  'SI': ['斯洛文尼亚', 'slovenia', 'si'],
  'IS': ['冰岛', '冰島', 'iceland', 'is'],
  'LU': ['卢森堡', '盧森堡', 'luxembourg', 'lu'],
  'MT': ['马耳他', '馬爾他', 'malta', 'mt'],
  'CY': ['塞浦路斯', 'cyprus', 'cy'],
  'AM': ['亚美尼亚', '亞美尼亞', 'armenia', 'am'],
  'GE': ['格鲁吉亚', '喬治亞', 'georgia', 'ge'],
  'AZ': ['阿塞拜疆', 'azerbaijan', 'az'],
  'UZ': ['乌兹别克', '烏茲別克', 'uzbekistan', 'uz'],
  'MA': ['摩洛哥', 'morocco', 'ma'],
  'TN': ['突尼斯', 'tunisia', 'tn'],
  'KE': ['肯尼亚', '肯亞', 'kenya', 'ke'],
  'GH': ['加纳', '迦納', 'ghana', 'gh'],
  'EC': ['厄瓜多尔', 'ecuador', 'ec'],
  'PY': ['巴拉圭', 'paraguay', 'py'],
  'UY': ['乌拉圭', '烏拉圭', 'uruguay', 'uy'],
  'BO': ['玻利维亚', '玻利維亞', 'bolivia', 'bo'],
  'CR': ['哥斯达黎加', 'costa rica', 'cr'],
  'PA': ['巴拿马', '巴拿馬', 'panama', 'pa'],
  'DO': ['多米尼加', 'dominican', 'do'],
  'GT': ['危地马拉', 'guatemala', 'gt'],
  'LK': ['斯里兰卡', '斯里蘭卡', 'sri lanka', 'lk'],
  'LA': ['老挝', '寮國', 'laos', 'la'],
  'BN': ['文莱', '汶萊', 'brunei', 'bn'],
};

/// 節點體質快取（記憶體 + 核心 store）。
class NodeIpMetaStore {
  final Map<String, NodeIpMeta> _meta = {};
  bool _loaded = false;

  /// 內容有變時 +1，讓 UI 與篩選跟著重建。
  final changes = ValueNotifier<int>(0);

  Map<String, NodeIpMeta> get all => Map.unmodifiable(_meta);

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await clashCore.storeGet(StoreSpace.ip, _storeKey);
      if (raw.isEmpty) return;
      final decoded = json.decode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is Map) {
          _meta[entry.key.toString()] = NodeIpMeta.fromJson(
            value.cast<String, Object?>(),
          );
        }
      }
      changes.value++;
    } catch (_) {}
  }

  NodeIpMeta? operator [](String name) => _meta[name];

  Future<void> put(String name, NodeIpMeta meta) async {
    _meta[name] = meta;
    changes.value++;
    await _save();
  }

  Future<void> remove(String name) async {
    if (_meta.remove(name) == null) return;
    changes.value++;
    await _save();
  }

  Future<void> _save() async {
    try {
      await clashCore.storeSet(StoreSpace.ip, _storeKey, {
        for (final entry in _meta.entries) entry.key: entry.value.toJson(),
      });
    } catch (_) {}
  }
}

final nodeIpMetaStore = NodeIpMetaStore();

/// 給 UI 與篩選用的節點體質對照表；實測優先，沒有實測就用名稱推測。
class NodeIpMetaNotifier extends Notifier<Map<String, NodeIpMeta>> {
  @override
  Map<String, NodeIpMeta> build() {
    void listener() {
      state = Map<String, NodeIpMeta>.from(nodeIpMetaStore.all);
    }

    nodeIpMetaStore.changes.addListener(listener);
    ref.onDispose(() => nodeIpMetaStore.changes.removeListener(listener));
    unawaited(nodeIpMetaStore.ensureLoaded());
    return Map<String, NodeIpMeta>.from(nodeIpMetaStore.all);
  }

  Future<void> applyReport(String nodeName, IpQualityReport report) async {
    await nodeIpMetaStore.put(nodeName, NodeIpMeta.fromReport(report));
  }

  Future<void> clear(String nodeName) async {
    await nodeIpMetaStore.remove(nodeName);
  }
}

final nodeIpMetaProvider =
    NotifierProvider<NodeIpMetaNotifier, Map<String, NodeIpMeta>>(
      NodeIpMetaNotifier.new,
    );

/// 節點清單的 IP 類型／地區篩選條件。
@immutable
class ProxyIpFilter {
  final IpNetworkType? type;
  final String? countryCode;

  const ProxyIpFilter({this.type, this.countryCode});

  bool get isEmpty => type == null && countryCode == null;

  ProxyIpFilter copyWith({
    IpNetworkType? type,
    String? countryCode,
    bool clearType = false,
    bool clearCountry = false,
  }) => ProxyIpFilter(
    type: clearType ? null : (type ?? this.type),
    countryCode: clearCountry ? null : (countryCode ?? this.countryCode),
  );

  @override
  bool operator ==(Object other) =>
      other is ProxyIpFilter &&
      other.type == type &&
      other.countryCode == countryCode;

  @override
  int get hashCode => Object.hash(type, countryCode);
}

class ProxyIpFilterNotifier extends Notifier<ProxyIpFilter> {
  @override
  ProxyIpFilter build() => const ProxyIpFilter();

  void toggleType(IpNetworkType type) {
    state = state.type == type
        ? state.copyWith(clearType: true)
        : state.copyWith(type: type);
  }

  void toggleCountry(String code) {
    state = state.countryCode == code
        ? state.copyWith(clearCountry: true)
        : state.copyWith(countryCode: code);
  }

  void clear() => state = const ProxyIpFilter();
}

final proxyIpFilterProvider =
    NotifierProvider<ProxyIpFilterNotifier, ProxyIpFilter>(
      ProxyIpFilterNotifier.new,
    );

/// 節點實際生效的類型：實測 → 名稱推測 → 未知。
IpNetworkType effectiveNodeType(String name, Map<String, NodeIpMeta> meta) {
  final m = meta[name];
  if (m != null && m.tested && m.type != IpNetworkType.unknown) return m.type;
  final guessed = guessTypeFromName(name);
  if (guessed != IpNetworkType.unknown) return guessed;
  return m?.type ?? IpNetworkType.unknown;
}

/// 節點實際生效的地區碼：實測 → 名稱推測 → 空。
String effectiveNodeCountry(String name, Map<String, NodeIpMeta> meta) {
  final m = meta[name];
  if (m != null && m.tested && m.countryCode.isNotEmpty) return m.countryCode;
  final guessed = detectCountryCodeFromName(name);
  if (guessed.isNotEmpty) return guessed;
  return m?.countryCode ?? '';
}

bool nodeMatchesFilter(
  String name,
  ProxyIpFilter filter,
  Map<String, NodeIpMeta> meta,
) {
  if (filter.isEmpty) return true;
  if (filter.type != null && effectiveNodeType(name, meta) != filter.type) {
    return false;
  }
  if (filter.countryCode != null &&
      effectiveNodeCountry(name, meta) != filter.countryCode) {
    return false;
  }
  return true;
}
