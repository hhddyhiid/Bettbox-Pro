/// 出口 IP 體質檢查（Pro 功能）。
///
/// 連線、切換節點或手動整理時，App 會用當前出口把「這個 IP 到底乾不乾淨」
/// 問一遍，並把幾個常用查詢站的資料合併成一份報告：
///
/// | 來源 | 角色 |
/// | --- | --- |
/// | ip.net.coffee（`api.ipnet.coffee` 同源 `ipnet.coffee/api/v1/ip`） | 主來源：類型、原生／廣播、黑名單、0–100 純淨度與扣分依據 |
/// | IPLark（`iplark.com/ipapi/public/ipinfo`） | 多來源地理對比（Cloudflare 會擋機房 IP，失敗就跳過） |
/// | ip-api.com | 機房／代理／行動網路旗標、ASN、經緯度 |
/// | ipwho.is | 第二份獨立地理與 ASN（用來交叉比對定位是否一致） |
/// | ipinfo.io | 第三份地理與組織，沒有 token 也能用 |
///
/// 所有查詢都走「當前出口」：App 開著 TUN 時就是系統出口；
/// 指定 [IpQualityChecker.check] 的 `proxy` 時（節點體質檢查）則走該節點。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

/// 查詢站的入口（給明細頁「線上核對」用）。
const String iplarkHome = 'https://iplark.com';
const String ipnetHome = 'https://ip.net.coffee';
const String cleanipHome = 'https://cleanip.io';
const String ipapiHome = 'https://ip-api.com';
const String ipwhoisHome = 'https://ipwho.is';
const String ipinfoHome = 'https://ipinfo.io';

const String _ipnetApi = 'https://ipnet.coffee/api/v1/ip';
const String _iplarkApi = 'https://iplark.com/ipapi/public/ipinfo';
const String _ipapiApi = 'http://ip-api.com/json';
const String _ipwhoisApi = 'https://ipwho.is';
const String _ipinfoApi = 'https://ipinfo.io';

/// 快取有效期：同一個 IP 在這段時間內不重複打查詢站。
const Duration _cacheTtl = Duration(minutes: 20);

const List<String> _educationKeywords = [
  'university',
  'universit',
  'college',
  'institute of technology',
  'polytechnic',
  'academy',
  'research network',
  'research and education',
  'education network',
  'cernet',
  'aarnet',
  'geant',
  'internet2',
  'janet',
  'renater',
  'eduroam',
  '.edu',
  'school district',
  'korea education',
  '教育',
  '大學',
  '大学',
  '學術',
  '学术',
];

const List<String> _businessKeywords = [
  'business',
  'enterprise',
  'corporation',
  'corporate',
  'company',
  'commercial',
  '商務',
  '企业',
  '企業',
];

class IpQualityChecker {
  IpQualityChecker._();

  final Map<String, IpQualityReport> _memory = {};

  Dio _dio(Duration timeout, {String? proxy}) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: timeout,
        receiveTimeout: timeout,
        sendTimeout: timeout,
        headers: {
          'accept': 'application/json',
          'user-agent':
              'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
        },
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.autoUncompress = false;
        client.connectionTimeout = timeout;
        if (proxy != null && proxy.isNotEmpty) {
          client.findProxy = (_) => proxy;
        }
        return client;
      },
    );
    return dio;
  }

  String _cacheKey(String ip) => 'ipq_v1_$ip';

  Future<IpQualityReport?> readCache(String ip) async {
    if (ip.isEmpty) return null;
    final memory = _memory[ip];
    if (memory != null &&
        DateTime.now().difference(memory.checkedAt) < _cacheTtl) {
      return memory;
    }
    try {
      final raw = await clashCore.storeGet(StoreSpace.ip, _cacheKey(ip));
      if (raw.isEmpty) return null;
      final decoded = json.decode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final report = IpQualityReport.fromJson(decoded);
      if (DateTime.now().difference(report.checkedAt) >= _cacheTtl) {
        return null;
      }
      _memory[ip] = report;
      return report;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(IpQualityReport report) async {
    if (report.ip.isEmpty) return;
    _memory[report.ip] = report;
    try {
      await clashCore.storeSet(
        StoreSpace.ip,
        _cacheKey(report.ip),
        report.toJson(),
      );
    } catch (_) {}
  }

  /// 檢查出口 IP 體質。
  ///
  /// [ip] 指定要查的 IP；省略時代表「當前出口」，由主來源自己回報。
  /// [proxy] 指定要走哪個代理（`PROXY hex:x@127.0.0.1:port`）。
  Future<Result<IpQualityReport?>> check({
    String? ip,
    String? proxy,
    bool force = false,
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final target = ip?.trim() ?? '';
    if (target.isNotEmpty && !force) {
      final cached = await readCache(target);
      if (cached != null) return Result.success(cached);
    }

    final dio = _dio(timeout, proxy: proxy);
    final sources = <String, IpQualitySource>{};
    final raws = <String, Map<String, dynamic>>{};

    Future<void> run(
      String id,
      String label,
      String home,
      String url,
      IpQualitySource Function(Map<String, dynamic> json) parse,
    ) async {
      final started = DateTime.now();
      try {
        final res = await dio.get<dynamic>(
          url,
          cancelToken: cancelToken,
          options: Options(responseType: ResponseType.json),
        );
        final elapsed = DateTime.now().difference(started).inMilliseconds;
        final data = res.data;
        final json = switch (data) {
          Map<String, dynamic>() => data,
          String() when data.trim().startsWith('{') =>
            (jsonDecode(data) as Map).cast<String, dynamic>(),
          _ => null,
        };
        if (json == null) {
          sources[id] = IpQualitySource(
            id: id,
            label: label,
            homeUrl: home,
            error: 'empty response',
            latencyMs: elapsed,
          );
          return;
        }
        raws[id] = json;
        sources[id] = parse(json).copyWith(
          ok: true,
          latencyMs: elapsed,
          error: '',
        );
      } on DioException catch (e) {
        sources[id] = IpQualitySource(
          id: id,
          label: label,
          homeUrl: home,
          error: e.type == DioExceptionType.connectionTimeout
              ? 'timeout'
              : (e.message ?? e.type.name),
          latencyMs: DateTime.now().difference(started).inMilliseconds,
        );
      } catch (e) {
        sources[id] = IpQualitySource(
          id: id,
          label: label,
          homeUrl: home,
          error: e.toString(),
          latencyMs: DateTime.now().difference(started).inMilliseconds,
        );
      }
    }

    final ipnetUrl = target.isEmpty ? _ipnetApi : '$_ipnetApi/$target';
    final ipapiUrl = target.isEmpty
        ? '$_ipapiApi/?fields=66846719&lang=zh-CN'
        : '$_ipapiApi/$target?fields=66846719&lang=zh-CN';
    final ipwhoisUrl = target.isEmpty ? _ipwhoisApi : '$_ipwhoisApi/$target';
    final ipinfoUrl = target.isEmpty ? '$_ipinfoApi/json' : '$_ipinfoApi/$target/json';

    await Future.wait([
      run('ipnet', 'ip.net.coffee', ipnetHome, ipnetUrl, _parseIpnet),
      // IPLark 的公開介面只查「呼叫方自己的 IP」，指定他 IP 時就不跑。
      if (target.isEmpty)
        run('iplark', 'IPLark', iplarkHome, _iplarkApi, _parseIplark),
      run('ipapi', 'ip-api', ipapiHome, ipapiUrl, _parseIpapi),
      run('ipwhois', 'ipwho.is', ipwhoisHome, ipwhoisUrl, _parseIpwhois),
      run('ipinfo', 'ipinfo.io', ipinfoHome, ipinfoUrl, _parseIpinfo),
    ]);

    try {
      dio.close(force: true);
    } catch (_) {}

    final report = _merge(
      target: target,
      sources: sources.values.toList(),
      raws: raws,
    );
    if (report == null) {
      final firstError = sources.values
          .firstWhere(
            (source) => source.error.isNotEmpty,
            orElse: () => const IpQualitySource(
              id: '',
              label: '',
              error: 'query failed',
            ),
          )
          .error;
      return Result.error(firstError.isEmpty ? 'query failed' : firstError);
    }
    await _writeCache(report);
    return Result.success(report);
  }

  // ---------------------------------------------------------------- parsers

  IpQualitySource _parseIpnet(Map<String, dynamic> json) {
    final location = _map(json['location']);
    final network = _map(json['network']);
    final flags = _map(json['flags']);
    final registry = _map(json['registry']);
    final operator = _map(registry['operator']);
    final blacklist = _map(json['blacklist']);
    return IpQualitySource(
      id: 'ipnet',
      label: 'ip.net.coffee',
      homeUrl: ipnetHome,
      fields: _compact({
        'IP': _str(json['ip']),
        '地區': _locationText(location),
        '網路類型': _str(json['type']),
        'ASN': _str(network['asn']),
        'ISP': _str(network['isp']),
        '組織': _str(network['org']),
        'PTR': _str(network['ptr']),
        '登記國': _str(registry['country']),
        '原生（登記地＝定位）': _nativeText(registry['native']),
        '疑似租用網段': _boolText(registry['leased']),
        '登記方': _str(registry['holder']),
        '實際廣播 ASN': _str(operator['asn']),
        '代理': _flagText(flags['proxy']),
        'VPN': _flagText(flags['vpn']),
        'Tor': _flagText(flags['tor']),
        '機房': _flagText(flags['datacenter']),
        '行動網路': _flagText(flags['mobile']),
        '黑名單': _blacklistText(blacklist),
        '純淨度': _str(json['score']),
        '資料源數': _str(json['sources']),
      }),
    );
  }

  IpQualitySource _parseIplark(Map<String, dynamic> json) {
    final connection = _map(json['connection']);
    final security = _map(json['security']);
    final timezone = _map(json['time_zone']);
    return IpQualitySource(
      id: 'iplark',
      label: 'IPLark',
      homeUrl: iplarkHome,
      fields: _compact({
        'IP': _first(json, ['ip', 'query']),
        '國家': _first(json, ['country_name', 'country']),
        '省州': _first(json, ['region_name', 'region']),
        '城市': _first(json, ['city']),
        'ASN': _first(connection, ['asn', 'as']),
        'ISP': _first(connection, ['isp', 'org']),
        '時區': _first(timezone, ['time_zone', 'id', 'timezone']),
        '原生': _first(json, ['native', 'is_native']),
        '代理': _first(security, ['is_proxy', 'proxy']),
        'Tor': _first(security, ['is_tor', 'tor']),
        '機房': _first(security, ['hosting_facility', 'hosting']),
      }),
    );
  }

  IpQualitySource _parseIpapi(Map<String, dynamic> json) => IpQualitySource(
    id: 'ipapi',
    label: 'ip-api',
    homeUrl: ipapiHome,
    fields: _compact({
      'IP': _str(json['query']),
      '國家': _str(json['country']),
      '省州': _str(json['regionName']),
      '城市': _str(json['city']),
      'ISP': _str(json['isp']),
      '組織': _str(json['org']),
      'ASN': _str(json['as']),
      'AS 名稱': _str(json['asname']),
      '機房': _flagText(json['hosting']),
      '代理': _flagText(json['proxy']),
      '行動網路': _flagText(json['mobile']),
      '反解': _str(json['reverse']),
    }),
  );

  IpQualitySource _parseIpwhois(Map<String, dynamic> json) {
    final connection = _map(json['connection']);
    return IpQualitySource(
      id: 'ipwhois',
      label: 'ipwho.is',
      homeUrl: ipwhoisHome,
      fields: _compact({
        'IP': _str(json['ip']),
        '國家': _str(json['country']),
        '省州': _str(json['region']),
        '城市': _str(json['city']),
        'ASN': _str(connection['asn']),
        'ISP': _str(connection['isp']),
        '組織': _str(connection['org']),
        '網域': _str(connection['domain']),
      }),
    );
  }

  IpQualitySource _parseIpinfo(Map<String, dynamic> json) => IpQualitySource(
    id: 'ipinfo',
    label: 'ipinfo.io',
    homeUrl: ipinfoHome,
    fields: _compact({
      'IP': _str(json['ip']),
      '國家': _str(json['country']),
      '省州': _str(json['region']),
      '城市': _str(json['city']),
      '組織': _str(json['org']),
      '反解': _str(json['hostname']),
      '座標': _str(json['loc']),
      '時區': _str(json['timezone']),
    }),
  );

  // ----------------------------------------------------------------- merge

  IpQualityReport? _merge({
    required String target,
    required List<IpQualitySource> sources,
    required Map<String, Map<String, dynamic>> raws,
  }) {
    final ipnet = raws['ipnet'];
    final ipapi = raws['ipapi'];
    final ipwhois = raws['ipwhois'];
    final ipinfo = raws['ipinfo'];
    final iplark = raws['iplark'];

    final ipnetLocation = _map(ipnet?['location']);
    final ipnetNetwork = _map(ipnet?['network']);
    final ipnetFlags = _map(ipnet?['flags']);
    final ipnetRegistry = _map(ipnet?['registry']);
    final ipnetOperator = _map(ipnetRegistry['operator']);
    final ipnetBlacklist = _map(ipnet?['blacklist']);

    final ip = _firstOr(
      [
        _str(ipnet?['ip']),
        _str(ipapi?['query']),
        _str(ipwhois?['ip']),
        _str(ipinfo?['ip']),
        target,
      ],
      '',
    );
    if (ip.isEmpty) return null;

    final countryCode = _firstOr(
      [
        _str(ipnetLocation['country_code']),
        _str(ipapi?['countryCode']),
        _str(ipwhois?['country_code']),
        _str(ipinfo?['country']),
      ],
      '',
    ).toUpperCase();

    final country = _firstOr([
      _str(ipnetLocation['country']),
      _str(ipapi?['country']),
      _str(ipwhois?['country']),
    ], '');

    final region = _firstOr([
      _str(ipnetLocation['region']),
      _str(ipapi?['regionName']),
      _str(ipwhois?['region']),
      _str(ipinfo?['region']),
    ], '');

    final city = _firstOr([
      _str(ipnetLocation['city']),
      _str(ipapi?['city']),
      _str(ipwhois?['city']),
      _str(ipinfo?['city']),
    ], '');

    final asn = _firstOr([
      _str(ipnetNetwork['asn']),
      _normalizeAsn(_str(ipapi?['as'])),
      _asnWithPrefix(ipwhois?['connection']),
      _normalizeAsn(_str(ipinfo?['org'])),
    ], '');

    final isp = _firstOr([
      _str(ipnetNetwork['isp']),
      _str(ipapi?['isp']),
      _str(_map(ipwhois?['connection'])['isp']),
    ], '');

    final org = _firstOr([
      _str(ipnetNetwork['org']),
      _str(ipapi?['org']),
      _str(_map(ipwhois?['connection'])['org']),
      _str(ipinfo?['org']),
      _str(_map(iplark?['connection'])['org']),
    ], '');

    final ptr = _firstOr([
      _str(ipnetNetwork['ptr']),
      _str(ipapi?['reverse']),
      _str(ipinfo?['hostname']),
    ], '');

    final proxy =
        _truthy(ipnetFlags['proxy']) ||
        _truthy(ipapi?['proxy']) ||
        _truthy(_map(iplark?['security'])['is_proxy']);
    final vpn = _truthy(ipnetFlags['vpn']);
    final tor =
        _truthy(ipnetFlags['tor']) ||
        _truthy(_map(iplark?['security'])['is_tor']);
    final datacenter =
        _truthy(ipnetFlags['datacenter']) ||
        _truthy(ipapi?['hosting']) ||
        _truthy(_map(iplark?['security'])['hosting_facility']);
    final mobile =
        _truthy(ipnetFlags['mobile']) || _truthy(ipapi?['mobile']);

    final listed = (ipnetBlacklist['listed'] as num?)?.toInt() ?? 0;
    final checked = (ipnetBlacklist['checked'] as num?)?.toInt() ?? 0;

    final registryCountry = _str(ipnetRegistry['country']).toUpperCase();
    final leased = ipnetRegistry['leased'] is bool
        ? ipnetRegistry['leased'] as bool
        : null;

    final keywords = '$org $isp $ptr ${_str(ipnetNetwork['as_name'])} '
        '${_str(ipapi?['asname'])} '
        '${_str(_map(ipwhois?['connection'])['org'])}'
        .toLowerCase();
    final isEducation = _educationKeywords.any(keywords.contains);
    final isBusiness = _businessKeywords.any(keywords.contains);

    final rawType = _str(ipnet?['type']).toLowerCase();
    final IpNetworkType type;
    if (isEducation) {
      type = IpNetworkType.education;
    } else if (rawType == 'mobile' || mobile) {
      type = IpNetworkType.mobile;
    } else if (rawType == 'vpn' ||
        rawType == 'proxy' ||
        rawType == 'tor' ||
        tor ||
        vpn ||
        (proxy && !datacenter)) {
      type = IpNetworkType.proxy;
    } else if (rawType == 'datacenter' || datacenter) {
      type = IpNetworkType.datacenter;
    } else if (rawType == 'residential') {
      type = isBusiness ? IpNetworkType.business : IpNetworkType.residential;
    } else if (rawType.isNotEmpty) {
      type = IpNetworkType.unknown;
    } else if (isBusiness) {
      type = IpNetworkType.business;
    } else if (ip.isNotEmpty && !datacenter && !mobile) {
      type = IpNetworkType.residential;
    } else {
      type = IpNetworkType.unknown;
    }

    final nativeFlag = ipnetRegistry['native'];
    final IpRegistryNature nature;
    if (nativeFlag is bool) {
      nature = nativeFlag
          ? IpRegistryNature.native
          : IpRegistryNature.broadcast;
    } else if (registryCountry.isNotEmpty && countryCode.isNotEmpty) {
      nature = registryCountry == countryCode
          ? IpRegistryNature.native
          : IpRegistryNature.broadcast;
    } else {
      nature = IpRegistryNature.unknown;
    }

    final factors = <IpQualityFactor>[
      for (final item in (ipnet?['factors'] as List?) ?? const [])
        if (item is Map)
          IpQualityFactor(
            code: _str(item['code']),
            points: (item['points'] as num?)?.toInt() ?? 0,
            label: _str(item['label']),
            detail: _str(item['detail']),
          ),
    ];

    int score = (ipnet?['score'] as num?)?.toInt() ?? -1;
    if (score < 0) {
      score = _localScore(
        datacenter: datacenter,
        proxy: proxy,
        vpn: vpn,
        tor: tor,
        mobile: mobile,
        listed: listed,
        ptr: ptr,
        factors: factors,
      );
    }
    if (ipnet == null && factors.isEmpty) {
      factors.addAll(
        _localFactors(
          datacenter: datacenter,
          proxy: proxy,
          vpn: vpn,
          tor: tor,
          mobile: mobile,
          listed: listed,
          ptr: ptr,
        ),
      );
    }

    return IpQualityReport(
      ip: ip,
      countryCode: countryCode,
      country: country,
      region: region,
      city: city,
      asn: asn,
      isp: isp,
      org: org,
      ptr: ptr,
      type: type,
      nature: nature,
      registryCountry: registryCountry,
      registryHolder: _str(ipnetRegistry['holder']),
      leased: leased,
      proxy: proxy,
      vpn: vpn,
      tor: tor,
      datacenter: datacenter,
      mobile: mobile,
      blacklistListed: listed,
      blacklistChecked: checked,
      score: score.clamp(0, 100),
      factors: factors,
      sources: sources,
      primary: ipnet != null ? 'ipnet' : (sources.firstWhere(
        (source) => source.ok,
        orElse: () => const IpQualitySource(id: '', label: ''),
      ).id),
      checkedAt: DateTime.now(),
    );
  }

  int _localScore({
    required bool datacenter,
    required bool proxy,
    required bool vpn,
    required bool tor,
    required bool mobile,
    required int listed,
    required String ptr,
    required List<IpQualityFactor> factors,
  }) {
    var score = 100;
    for (final factor in factors) {
      score += factor.points;
    }
    if (factors.isEmpty) {
      score = 100;
      if (tor) score -= 50;
      if (vpn) score -= 30;
      if (proxy) score -= 25;
      if (datacenter) score -= 30;
      if (mobile) score -= 5;
      if (listed > 0) score -= math.min(30, listed * 15);
      if (ptr.isEmpty) score -= 3;
    }
    return score.clamp(1, 100);
  }

  List<IpQualityFactor> _localFactors({
    required bool datacenter,
    required bool proxy,
    required bool vpn,
    required bool tor,
    required bool mobile,
    required int listed,
    required String ptr,
  }) => [
    if (tor)
      const IpQualityFactor(
        code: 'tor',
        points: -50,
        label: 'Tor 出口節點',
        detail: '情報庫標記為 Tor 出口，多數平台直接封鎖',
      ),
    if (vpn)
      const IpQualityFactor(
        code: 'vpn',
        points: -30,
        label: 'VPN 服務商網段',
        detail: '網段屬於已知 VPN 服務商',
      ),
    if (proxy)
      const IpQualityFactor(
        code: 'proxy',
        points: -25,
        label: '被標記為代理',
        detail: '情報庫把這個 IP 標成代理或 VPN 出口',
      ),
    if (datacenter)
      const IpQualityFactor(
        code: 'hosting',
        points: -30,
        label: '機房／雲端網段',
        detail: '網段屬於資料中心，敏感平台常加一步驗證',
      ),
    if (mobile)
      const IpQualityFactor(
        code: 'mobile',
        points: -5,
        label: '行動網路',
        detail: '行動網路出口，共用情況常見',
      ),
    if (listed > 0)
      IpQualityFactor(
        code: 'blacklist',
        points: -math.min(30, listed * 15),
        label: '命中黑名單',
        detail: '公開 DNSBL 名單命中 $listed 項',
      ),
    if (ptr.isEmpty)
      const IpQualityFactor(
        code: 'ptr_none',
        points: -3,
        label: '沒有反解',
        detail: '缺少 PTR 記錄，部分服務會視為可疑',
      ),
    if (!tor && !vpn && !proxy && !datacenter && !mobile && listed == 0)
      const IpQualityFactor(
        code: 'clean',
        points: 0,
        label: '沒有明顯風險訊號',
        detail: '沒有代理、機房或黑名單標記',
      ),
  ];

  String _asnWithPrefix(Object? connection) {
    final map = _map(connection);
    final asn = map['asn'];
    if (asn == null) return '';
    final text = asn.toString();
    return text.isEmpty ? '' : 'AS$text';
  }
}

final ipQualityChecker = IpQualityChecker._();

// ------------------------------------------------------------------ helpers

Map<String, dynamic> _map(Object? value) =>
    value is Map ? value.cast<String, dynamic>() : const <String, dynamic>{};

String _str(Object? value) => value?.toString().trim() ?? '';

bool _truthy(Object? value) =>
    value == true || value?.toString().toLowerCase() == 'true';

String _flagText(Object? value) {
  if (value == null) return '';
  if (value is bool) return value ? '是' : '否';
  return value.toString();
}

String _boolText(Object? value) {
  if (value is! bool) return '';
  return value ? '是' : '否';
}

String _nativeText(Object? value) {
  if (value is! bool) return '';
  return value ? '原生' : '廣播';
}

String _blacklistText(Map<String, dynamic> json) {
  final listed = (json['listed'] as num?)?.toInt();
  final checked = (json['checked'] as num?)?.toInt();
  if (listed == null || checked == null) return '';
  return '$listed / $checked';
}

String _locationText(Map<String, dynamic> json) {
  final parts = [
    _str(json['country']),
    _str(json['region']),
    _str(json['city']),
  ].where((item) => item.isNotEmpty).toList();
  return parts.join(' · ');
}

String _first(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value != null && value.toString().trim().isNotEmpty) {
      return value.toString().trim();
    }
  }
  return '';
}

String _firstOr(List<String> values, String fallback) {
  for (final value in values) {
    if (value.isNotEmpty) return value;
  }
  return fallback;
}

String _normalizeAsn(String value) {
  if (value.isEmpty) return '';
  final match = RegExp(r'(AS\d+)', caseSensitive: false).firstMatch(value);
  if (match != null) return match.group(1)!.toUpperCase();
  return value.startsWith('AS') ? value : '';
}

Map<String, String> _compact(Map<String, String> map) => {
  for (final entry in map.entries)
    if (entry.value.isNotEmpty) entry.key: entry.value,
};
