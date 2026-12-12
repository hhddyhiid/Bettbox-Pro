/// 出口 IP 體質（Pro 功能）的資料模型。
///
/// 一份報告 = 一個出口 IP 在某一刻的綜合體質：
/// - 綜合評分 0–100（分數越高越乾淨）
/// - IP 類型（教育網／家寬／商寬／機房／移動／代理）
/// - 原生 vs 廣播（登記國與定位國是否一致）
/// - 地區（國／省州／城市）
/// - 各來源的原始資料（ip.net.coffee、IPLark、ip-api、ipwho.is、ipinfo）
library;

enum IpNetworkType {
  education,
  residential,
  business,
  datacenter,
  mobile,
  proxy,
  unknown,
}

const _ipNetworkTypeKeys = <String, IpNetworkType>{
  'education': IpNetworkType.education,
  'residential': IpNetworkType.residential,
  'business': IpNetworkType.business,
  'datacenter': IpNetworkType.datacenter,
  'mobile': IpNetworkType.mobile,
  'proxy': IpNetworkType.proxy,
  'unknown': IpNetworkType.unknown,
};

IpNetworkType ipNetworkTypeFromKey(Object? key) =>
    _ipNetworkTypeKeys[key?.toString()] ?? IpNetworkType.unknown;

extension IpNetworkTypeX on IpNetworkType {
  String get labelZh => switch (this) {
    IpNetworkType.education => '教育網',
    IpNetworkType.residential => '家寬',
    IpNetworkType.business => '商寬',
    IpNetworkType.datacenter => '機房',
    IpNetworkType.mobile => '移動',
    IpNetworkType.proxy => '代理／VPN',
    IpNetworkType.unknown => '未知',
  };

  String get labelEn => switch (this) {
    IpNetworkType.education => 'EDU',
    IpNetworkType.residential => 'Residential',
    IpNetworkType.business => 'Business',
    IpNetworkType.datacenter => 'Datacenter',
    IpNetworkType.mobile => 'Mobile',
    IpNetworkType.proxy => 'Proxy/VPN',
    IpNetworkType.unknown => 'Unknown',
  };

  /// 節點清單篩選 chips 用：只留使用者常用的四種＋機房。
  bool get isCommon => this != IpNetworkType.unknown;
}

enum IpRegistryNature { native, broadcast, unknown }

const _ipRegistryNatureKeys = <String, IpRegistryNature>{
  'native': IpRegistryNature.native,
  'broadcast': IpRegistryNature.broadcast,
  'unknown': IpRegistryNature.unknown,
};

IpRegistryNature ipRegistryNatureFromKey(Object? key) =>
    _ipRegistryNatureKeys[key?.toString()] ?? IpRegistryNature.unknown;

extension IpRegistryNatureX on IpRegistryNature {
  String get labelZh => switch (this) {
    IpRegistryNature.native => '原生',
    IpRegistryNature.broadcast => '廣播',
    IpRegistryNature.unknown => '未判定',
  };

  String get labelEn => switch (this) {
    IpRegistryNature.native => 'Native',
    IpRegistryNature.broadcast => 'Broadcast',
    IpRegistryNature.unknown => 'Unknown',
  };
}

/// 扣分／加分依據（對應來源回傳的 factors）。
class IpQualityFactor {
  final String code;
  final int points;
  final String label;
  final String detail;

  const IpQualityFactor({
    required this.code,
    this.points = 0,
    this.label = '',
    this.detail = '',
  });

  factory IpQualityFactor.fromJson(Map<String, Object?> json) =>
      IpQualityFactor(
        code: json['c']?.toString() ?? '',
        points: (json['p'] as num?)?.toInt() ?? 0,
        label: json['l']?.toString() ?? '',
        detail: json['d']?.toString() ?? '',
      );

  Map<String, Object?> toJson() => {
    'c': code,
    'p': points,
    'l': label,
    'd': detail,
  };
}

/// 單一來源（ip.net.coffee／IPLark／ip-api／ipwho.is／ipinfo）的查詢結果。
class IpQualitySource {
  final String id;
  final String label;

  /// 這個來源自己的入口網址（有 IP 時可直接點開線上核對）。
  final String homeUrl;
  final bool ok;
  final String error;
  final int latencyMs;

  /// 這個來源自己講的欄位（維持插入順序，給明細表用）。
  final Map<String, String> fields;

  const IpQualitySource({
    required this.id,
    required this.label,
    this.homeUrl = '',
    this.ok = false,
    this.error = '',
    this.latencyMs = 0,
    this.fields = const {},
  });

  factory IpQualitySource.fromJson(Map<String, Object?> json) {
    final fields = <String, String>{};
    final raw = json['f'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key != null && value != null) {
          fields[key.toString()] = value.toString();
        }
      }
    }
    return IpQualitySource(
      id: json['id']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      homeUrl: json['home']?.toString() ?? '',
      ok: json['ok'] == true,
      error: json['e']?.toString() ?? '',
      latencyMs: (json['ms'] as num?)?.toInt() ?? 0,
      fields: fields,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'home': homeUrl,
    'ok': ok,
    'e': error,
    'ms': latencyMs,
    'f': fields,
  };

  IpQualitySource copyWith({
    bool? ok,
    String? error,
    int? latencyMs,
    Map<String, String>? fields,
  }) => IpQualitySource(
    id: id,
    label: label,
    homeUrl: homeUrl,
    ok: ok ?? this.ok,
    error: error ?? this.error,
    latencyMs: latencyMs ?? this.latencyMs,
    fields: fields ?? this.fields,
  );
}

class IpQualityReport {
  final String ip;
  final String countryCode;
  final String country;
  final String region;
  final String city;
  final String asn;
  final String isp;
  final String org;
  final String ptr;
  final IpNetworkType type;
  final IpRegistryNature nature;

  /// 網段登記國（registry.country），用來說明原生／廣播。
  final String registryCountry;
  final String registryHolder;
  final bool? leased;
  final bool proxy;
  final bool vpn;
  final bool tor;
  final bool datacenter;
  final bool mobile;
  final int blacklistListed;
  final int blacklistChecked;
  final int score;
  final List<IpQualityFactor> factors;
  final List<IpQualitySource> sources;

  /// 主要（權威）來源 id，例如 `ipnet`。
  final String primary;
  final DateTime checkedAt;

  const IpQualityReport({
    required this.ip,
    this.countryCode = '',
    this.country = '',
    this.region = '',
    this.city = '',
    this.asn = '',
    this.isp = '',
    this.org = '',
    this.ptr = '',
    this.type = IpNetworkType.unknown,
    this.nature = IpRegistryNature.unknown,
    this.registryCountry = '',
    this.registryHolder = '',
    this.leased,
    this.proxy = false,
    this.vpn = false,
    this.tor = false,
    this.datacenter = false,
    this.mobile = false,
    this.blacklistListed = 0,
    this.blacklistChecked = 0,
    this.score = 0,
    this.factors = const [],
    this.sources = const [],
    this.primary = '',
    required this.checkedAt,
  });

  factory IpQualityReport.fromJson(Map<String, Object?> json) =>
      IpQualityReport(
        ip: json['ip']?.toString() ?? '',
        countryCode: json['cc']?.toString() ?? '',
        country: json['country']?.toString() ?? '',
        region: json['region']?.toString() ?? '',
        city: json['city']?.toString() ?? '',
        asn: json['asn']?.toString() ?? '',
        isp: json['isp']?.toString() ?? '',
        org: json['org']?.toString() ?? '',
        ptr: json['ptr']?.toString() ?? '',
        type: ipNetworkTypeFromKey(json['type']),
        nature: ipRegistryNatureFromKey(json['nature']),
        registryCountry: json['reg_cc']?.toString() ?? '',
        registryHolder: json['reg_holder']?.toString() ?? '',
        leased: json['leased'] as bool?,
        proxy: json['proxy'] == true,
        vpn: json['vpn'] == true,
        tor: json['tor'] == true,
        datacenter: json['dc'] == true,
        mobile: json['mob'] == true,
        blacklistListed: (json['listed'] as num?)?.toInt() ?? 0,
        blacklistChecked: (json['checked'] as num?)?.toInt() ?? 0,
        score: (json['score'] as num?)?.toInt() ?? 0,
        factors: [
          for (final item in (json['factors'] as List?) ?? const [])
            if (item is Map)
              IpQualityFactor.fromJson(item.cast<String, Object?>()),
        ],
        sources: [
          for (final item in (json['sources'] as List?) ?? const [])
            if (item is Map)
              IpQualitySource.fromJson(item.cast<String, Object?>()),
        ],
        primary: json['primary']?.toString() ?? '',
        checkedAt:
            DateTime.tryParse(json['at']?.toString() ?? '') ??
            DateTime.now(),
      );

  Map<String, Object?> toJson() => {
    'ip': ip,
    'cc': countryCode,
    'country': country,
    'region': region,
    'city': city,
    'asn': asn,
    'isp': isp,
    'org': org,
    'ptr': ptr,
    'type': type.name,
    'nature': nature.name,
    'reg_cc': registryCountry,
    'reg_holder': registryHolder,
    'leased': leased,
    'proxy': proxy,
    'vpn': vpn,
    'tor': tor,
    'dc': datacenter,
    'mob': mobile,
    'listed': blacklistListed,
    'checked': blacklistChecked,
    'score': score,
    'factors': [for (final factor in factors) factor.toJson()],
    'sources': [for (final source in sources) source.toJson()],
    'primary': primary,
    'at': checkedAt.toIso8601String(),
  };

  String get grade => switch (score) {
    >= 90 => 'A+',
    >= 80 => 'A',
    >= 70 => 'B',
    >= 55 => 'C',
    >= 40 => 'D',
    _ => 'F',
  };

  String get location {
    final parts = [
      if (country.isNotEmpty) country,
      if (region.isNotEmpty && region != country) region,
      if (city.isNotEmpty && city != region && city != country) city,
    ];
    return parts.join(' · ');
  }

  String get operator {
    final name = org.isNotEmpty ? org : isp;
    if (asn.isEmpty) return name;
    if (name.isEmpty) return asn;
    return '$asn $name';
  }

  /// 有扣分依據的項目（points < 0）。
  List<IpQualityFactor> get penalties =>
      factors.where((factor) => factor.points < 0).toList();

  /// 給節點快取用的短摘要。
  String get shortSummary {
    final parts = [
      type.labelZh,
      if (nature != IpRegistryNature.unknown) nature.labelZh,
      if (countryCode.isNotEmpty) countryCode,
    ];
    return parts.join(' · ');
  }
}
