import 'dart:async';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// 打開「出口 IP 體質」明細：綜合評分、類型、原生／廣播、地區、扣分依據、
/// 各來源原始資料，以及常用查詢站的線上核對入口。
Future<void> showIpQualityDialog(
  BuildContext context,
  IpQualityReport report, {
  String? nodeName,
}) async {
  unawaited(
    globalState.showAdaptiveSheet(
      child: _IpQualityDialog(report: report, nodeName: nodeName),
    ),
  );
}

String _t(BuildContext context, String zh, String en) {
  final locale = Localizations.maybeLocaleOf(context);
  final code = locale?.languageCode.toLowerCase() ?? 'zh';
  return code.startsWith('zh') ? zh : en;
}

Color ipQualityColor(BuildContext context, int score) {
  final colorScheme = context.colorScheme;
  if (score >= 90) return const Color(0xFF2E9E5B);
  if (score >= 75) return const Color(0xFF7CB342);
  if (score >= 60) return const Color(0xFFF9A825);
  if (score >= 40) return const Color(0xFFEF6C00);
  return colorScheme.error;
}

class IpQualityBadge extends StatelessWidget {
  final IpQualityReport report;
  final bool compact;

  const IpQualityBadge({super.key, required this.report, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final color = ipQualityColor(context, report.score);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 1 : 2,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${report.score}',
            style: context.textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
          const SizedBox(width: 3),
          Text(
            report.grade,
            style: context.textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _IpQualityDialog extends StatelessWidget {
  final IpQualityReport report;
  final String? nodeName;

  const _IpQualityDialog({required this.report, this.nodeName});

  void _open(String url) {
    if (url.isEmpty) return;
    unawaited(
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    );
  }

  Widget _card(
    BuildContext context, {
    required Widget child,
    EdgeInsets? padding,
  }) => Container(
    width: double.infinity,
    padding: padding ?? const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: panelTileDecoration(context),
    child: child,
  );

  Widget _scoreCard(BuildContext context) {
    final color = ipQualityColor(context, report.score);
    final muted = context.textTheme.labelSmall?.copyWith(
      color: context.colorScheme.onSurfaceVariant,
    );
    final location = report.location;
    return _card(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 62,
                height: 62,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 62,
                      height: 62,
                      child: CircularProgressIndicator(
                        value: report.score.clamp(0, 100) / 100,
                        strokeWidth: 6,
                        backgroundColor: color.withValues(alpha: 0.16),
                        valueColor: AlwaysStoppedAnimation<Color>(color),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${report.score}',
                          style: context.textTheme.titleMedium?.copyWith(
                            color: color,
                            fontWeight: FontWeight.w800,
                            height: 1.05,
                          ),
                        ),
                        Text(
                          report.grade,
                          style: context.textTheme.labelSmall?.copyWith(
                            color: color,
                            fontWeight: FontWeight.w700,
                            height: 1.05,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t(context, '綜合評分', 'IP Score'),
                      style: muted,
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (report.nature != IpRegistryNature.unknown)
                          _chip(
                            context,
                            report.nature == IpRegistryNature.native
                                ? _t(context, '原生', 'Native')
                                : _t(context, '廣播', 'Broadcast'),
                            color: report.nature == IpRegistryNature.native
                                ? color
                                : context.colorScheme.tertiary,
                          ),
                        _chip(
                          context,
                          _typeLabel(context, report.type),
                          color: context.colorScheme.primary,
                        ),
                        if (report.blacklistListed > 0)
                          _chip(
                            context,
                            _t(context, '黑名單', 'DNSBL'),
                            color: context.colorScheme.error,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (report.countryCode.length == 2)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Text(
                              utils.countryCodeToEmoji(report.countryCode),
                              style: const TextStyle(fontSize: 14),
                            ),
                          ),
                        Flexible(
                          child: Text(
                            location.isEmpty ? report.ip : location,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Divider(height: 1, color: context.colorScheme.outlineVariant),
          const SizedBox(height: 8),
          _row(context, _t(context, '出口 IP', 'Exit IP'), report.ip),
          if (report.operator.isNotEmpty)
            _row(context, _t(context, '線路／ASN', 'ASN / ISP'), report.operator),
          if (report.isp.isNotEmpty && report.isp != report.org)
            _row(context, 'ISP', report.isp),
          if (report.ptr.isNotEmpty) _row(context, 'PTR', report.ptr),
          if (report.registryCountry.isNotEmpty)
            _row(
              context,
              _t(context, '登記國', 'Registry country'),
              [
                report.registryCountry,
                if (report.registryHolder.isNotEmpty) report.registryHolder,
                if (report.leased == true) _t(context, '疑似租用網段', 'leased'),
              ].join(' · '),
            ),
          if (report.blacklistChecked > 0)
            _row(
              context,
              _t(context, '黑名單命中', 'DNSBL hits'),
              '${report.blacklistListed} / ${report.blacklistChecked}',
            ),
          if (nodeName != null && nodeName!.isNotEmpty)
            _row(context, _t(context, '節點', 'Node'), nodeName!),
          _row(
            context,
            _t(context, '檢查時間', 'Checked at'),
            _formatTime(report.checkedAt),
          ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, String text, {Color? color}) {
    final effective = color ?? context.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: effective.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: context.textTheme.labelSmall?.copyWith(
          color: effective,
          fontWeight: FontWeight.w600,
          height: 1.2,
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: context.textTheme.labelSmall?.copyWith(
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: context.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }

  String _typeLabel(BuildContext context, IpNetworkType type) => switch (type) {
    IpNetworkType.education => _t(context, '教育網', 'EDU'),
    IpNetworkType.residential => _t(context, '家寬', 'Residential'),
    IpNetworkType.business => _t(context, '商寬', 'Business'),
    IpNetworkType.datacenter => _t(context, '機房', 'Datacenter'),
    IpNetworkType.mobile => _t(context, '移動', 'Mobile'),
    IpNetworkType.proxy => _t(context, '代理／VPN', 'Proxy/VPN'),
    IpNetworkType.unknown => _t(context, '未知', 'Unknown'),
  };

  Widget _factorCard(BuildContext context) {
    final factors = report.factors;
    if (factors.isEmpty) return const SizedBox.shrink();
    final muted = context.textTheme.labelSmall?.copyWith(
      color: context.colorScheme.onSurfaceVariant,
    );
    return _card(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _t(context, '評分依據', 'Score factors'),
            style: context.textTheme.labelMedium?.copyWith(
              color: context.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          for (final factor in factors)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 34,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(vertical: 1),
                    decoration: BoxDecoration(
                      color: (factor.points < 0
                              ? context.colorScheme.error
                              : context.colorScheme.primary)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      factor.points > 0
                          ? '+${factor.points}'
                          : '${factor.points}',
                      style: context.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: factor.points < 0
                            ? context.colorScheme.error
                            : context.colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          factor.label.isEmpty ? factor.code : factor.label,
                          style: context.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (factor.detail.isNotEmpty)
                          Text(
                            factor.detail,
                            style: muted,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _sourcesCard(BuildContext context) {
    final muted = context.textTheme.labelSmall?.copyWith(
      color: context.colorScheme.onSurfaceVariant,
    );
    return _card(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _t(context, '各來源明細', 'Sources'),
            style: context.textTheme.labelMedium?.copyWith(
              color: context.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          for (final source in report.sources) ...[
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 2),
              child: Row(
                children: [
                  AppIcon(
                    source.ok
                        ? Icons.check_circle_rounded
                        : Icons.remove_circle_outline,
                    size: 14,
                    color: source.ok
                        ? context.colorScheme.primary
                        : context.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      source.label,
                      style: context.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    source.ok
                        ? '${source.latencyMs} ms'
                        : (source.error.isEmpty ? '—' : source.error),
                    style: muted,
                  ),
                ],
              ),
            ),
            if (source.ok)
              Padding(
                padding: const EdgeInsets.only(left: 20, bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final entry in source.fields.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 96,
                              child: Text(entry.key, style: muted),
                            ),
                            Expanded(
                              child: SelectableText(
                                entry.value,
                                style: context.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(left: 20, bottom: 4),
                child: Text(
                  _t(context, '這次沒拿到，可點下方連結線上核對', 
                      'No data this time — check it online below'),
                  style: muted,
                ),
              ),
            Divider(height: 8, color: context.colorScheme.outlineVariant),
          ],
          Text(
            _t(context, '線上核對', 'Cross-check online'),
            style: context.textTheme.labelMedium?.copyWith(
              color: context.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _linkChip(context, 'IPLark', 'https://iplark.com/${report.ip}'),
              _linkChip(context, 'CleanIP', cleanipHome),
              _linkChip(context, 'ip.net.coffee', ipnetHome),
              _linkChip(context, 'ip-api', 'https://ip-api.com/#${report.ip}'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _linkChip(BuildContext context, String label, String url) {
    return ActionChip(
      label: Text(label),
      labelStyle: context.textTheme.labelSmall,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      onPressed: () => _open(url),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sources = report.sources;
    return CommonDialog(
      title: _t(context, '出口 IP 體質', 'Exit IP quality'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      actions: isInBottomSheet(context)
          ? null
          : [
              TextButton(
                onPressed: () {
                  Navigator.of(context, rootNavigator: true).pop();
                },
                child: Text(appLocalizations.confirm),
              ),
            ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _scoreCard(context),
            const SizedBox(height: 8),
            _factorCard(context),
            if (report.factors.isNotEmpty) const SizedBox(height: 8),
            if (sources.isNotEmpty) _sourcesCard(context),
          ],
        ),
      ),
    );
  }
}
