import 'package:bett_box/common/common.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// 節點清單上方的篩選 chips：IP 類型 + 地區。
class ProxyIpFilterBar extends ConsumerWidget {
  const ProxyIpFilterBar({super.key});

  String _typeLabel(BuildContext context, IpNetworkType type) {
    final zh = Localizations.maybeLocaleOf(context)?.languageCode
            .toLowerCase()
            .startsWith('zh') ??
        true;
    return zh ? type.labelZh : type.labelEn;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(proxyIpFilterProvider);
    final meta = ref.watch(nodeIpMetaProvider);
    final groups = ref.watch(groupsProvider);
    if (groups.isEmpty) return const SizedBox.shrink();

    final names = <String>[
      for (final group in groups)
        for (final proxy in group.all) proxy.name,
    ];
    final countryCount = <String, int>{};
    for (final name in names) {
      final code = effectiveNodeCountry(name, meta);
      if (code.isEmpty) continue;
      countryCount[code] = (countryCount[code] ?? 0) + 1;
    }
    final countries = countryCount.keys.toList()
      ..sort((a, b) => countryCount[b]!.compareTo(countryCount[a]!));

    final colorScheme = context.colorScheme;
    final side = BorderSide(
      color: filter.isEmpty
          ? colorScheme.outlineVariant
          : colorScheme.primary.withValues(alpha: 0.35),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow.withValues(alpha: 0.5),
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('全部'),
                  selected: filter.isEmpty,
                  side: side,
                  visualDensity: VisualDensity.compact,
                  labelStyle: context.textTheme.labelSmall,
                  onSelected: (_) => ref
                      .read(proxyIpFilterProvider.notifier)
                      .clear(),
                ),
                for (final type in const [
                  IpNetworkType.education,
                  IpNetworkType.residential,
                  IpNetworkType.business,
                  IpNetworkType.datacenter,
                  IpNetworkType.mobile,
                  IpNetworkType.proxy,
                ]) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(_typeLabel(context, type)),
                    selected: filter.type == type,
                    side: side,
                    visualDensity: VisualDensity.compact,
                    labelStyle: context.textTheme.labelSmall,
                    onSelected: (_) => ref
                        .read(proxyIpFilterProvider.notifier)
                        .toggleType(type),
                  ),
                ],
              ],
            ),
          ),
          if (countries.isNotEmpty) ...[
            const SizedBox(height: 4),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final code in countries.take(24)) ...[
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        avatar: Text(
                          utils.countryCodeToEmoji(code),
                          style: const TextStyle(fontSize: 13),
                        ),
                        label: Text('$code ${countryCount[code]}'),
                        selected: filter.countryCode == code,
                        side: side,
                        visualDensity: VisualDensity.compact,
                        labelStyle: context.textTheme.labelSmall,
                        onSelected: (_) => ref
                            .read(proxyIpFilterProvider.notifier)
                            .toggleCountry(code),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
