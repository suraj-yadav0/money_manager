import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/providers/app_state_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../providers/dashboard_providers.dart';
import 'chart_drilldown_sheet.dart';

/// Vertical bar chart showing spending or income by category with average
/// benchmark line, category ranking metrics, and tap-to-drill-down.
class CategoryBarChart extends ConsumerWidget {
  final String transactionType;
  final bool wrapInCard;

  const CategoryBarChart({
    super.key,
    this.transactionType = 'expense',
    this.wrapInCard = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statsAsync = ref.watch(dashboardStatsProvider);
    final currencySymbol = ref.watch(currencyProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return statsAsync.when(
      loading: () => const SizedBox(height: 200),
      error: (error, stack) => const SizedBox(),
      data: (stats) {
        final data = transactionType == 'expense'
            ? stats.categoryBreakdown
            : stats.incomeCategoryBreakdown;

        if (data.isEmpty) {
          final emptyView = Container(
            constraints: const BoxConstraints(minHeight: 180),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.bar_chart,
                  size: 48,
                  color: colorScheme.onSurfaceVariant.withAlpha(100),
                ),
                const SizedBox(height: 12),
                Text(
                  transactionType == 'expense'
                      ? 'No expenses yet'
                      : 'No income yet',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  transactionType == 'expense'
                      ? 'Add your first expense to see the breakdown'
                      : 'Add your first income to see the breakdown',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          );
          if (wrapInCard) {
            return Card(child: emptyView);
          }
          return emptyView;
        }

        final entries = data.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final maxValue = entries.first.value;
        final totalValue = entries.fold<double>(0, (s, e) => s + e.value);
        final avgPerCategory =
            entries.isNotEmpty ? totalValue / entries.length : 0.0;
        final displayEntries = entries;
        final range = ref.read(dateRangeProvider);

        final chartContent = LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = (displayEntries.length * 64.0).clamp(
              0.0,
              5000.0,
            );
            final chartWidth = constraints.maxWidth > contentWidth
                ? constraints.maxWidth
                : contentWidth;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Analytical summary chips
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _BarKpiChip(
                      label: 'Top Category',
                      value:
                          '${entries.first.key} (${Formatters.compactCurrency(entries.first.value, symbol: currencySymbol)})',
                      color: AppTheme.categoryColors[0],
                    ),
                    _BarKpiChip(
                      label: 'Avg / Cat',
                      value: Formatters.compactCurrency(
                        avgPerCategory,
                        symbol: currencySymbol,
                      ),
                      color: colorScheme.primary,
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 270,
                        width: chartWidth,
                        child: BarChart(
                          BarChartData(
                            alignment: BarChartAlignment.spaceAround,
                            maxY: maxValue > 0 ? maxValue * 1.22 : 100.0,
                            extraLinesData: entries.length > 1 && avgPerCategory > 0
                                ? ExtraLinesData(
                                    horizontalLines: [
                                      HorizontalLine(
                                        y: avgPerCategory,
                                        color: colorScheme.onSurfaceVariant
                                            .withAlpha(140),
                                        strokeWidth: 1.2,
                                        dashArray: [5, 4],
                                        label: HorizontalLineLabel(
                                          show: true,
                                          alignment: Alignment.topRight,
                                          padding: const EdgeInsets.only(
                                            right: 4,
                                            bottom: 2,
                                          ),
                                          style: GoogleFonts.inter(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w600,
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                          labelResolver: (_) =>
                                              'Avg ${Formatters.compactCurrency(avgPerCategory, symbol: currencySymbol)}',
                                        ),
                                      ),
                                    ],
                                  )
                                : null,
                            barTouchData: BarTouchData(
                              enabled: true,
                              touchTooltipData: BarTouchTooltipData(
                                fitInsideHorizontally: true,
                                fitInsideVertically: true,
                                getTooltipColor: (_) => isDark
                                    ? const Color(0xFF1E1E26)
                                    : const Color(0xFF0F172A),
                                getTooltipItem:
                                    (group, groupIndex, rod, rodIndex) {
                                  final entry = displayEntries[groupIndex];
                                  final sharePct = totalValue > 0
                                      ? (entry.value / totalValue * 100)
                                          .toStringAsFixed(0)
                                      : '0';
                                  return BarTooltipItem(
                                    '${entry.key}\n${Formatters.currency(rod.toY, symbol: currencySymbol)} ($sharePct%)',
                                    GoogleFonts.inter(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  );
                                },
                              ),
                              touchCallback: (event, response) {
                                if (event is FlTapUpEvent) {
                                  final groupIndex =
                                      response?.spot?.touchedBarGroupIndex ??
                                          -1;
                                  if (groupIndex >= 0 &&
                                      groupIndex < displayEntries.length) {
                                    final entry = displayEntries[groupIndex];
                                    final color = AppTheme.categoryColors[
                                        groupIndex %
                                            AppTheme.categoryColors.length];
                                    showChartDrillDown(
                                      context,
                                      params: DrillDownParams(
                                        categoryName: entry.key,
                                        start: range.start,
                                        end: range.end,
                                        transactionType: transactionType,
                                      ),
                                      title: entry.key,
                                      color: color,
                                    );
                                  }
                                }
                              },
                            ),
                            titlesData: FlTitlesData(
                              show: true,
                              rightTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 56,
                                  interval: maxValue > 0 ? maxValue / 4 : 1.0,
                                  getTitlesWidget: (value, meta) {
                                    if (value == 0) return const SizedBox();
                                    return Container(
                                      alignment: Alignment.centerRight,
                                      padding: const EdgeInsets.only(right: 8),
                                      child: Text(
                                        Formatters.compactCurrency(
                                          value,
                                          symbol: currencySymbol,
                                        ),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                          fontSize: 10,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                        overflow: TextOverflow.visible,
                                        softWrap: false,
                                      ),
                                    );
                                  },
                                ),
                              ),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 48,
                                  getTitlesWidget: (value, meta) {
                                    final index = value.toInt();
                                    if (index >= 0 &&
                                        index < displayEntries.length) {
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: SizedBox(
                                          width: 52,
                                          child: Text(
                                            displayEntries[index].key,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(fontSize: 10),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                          ),
                                        ),
                                      );
                                    }
                                    return const SizedBox();
                                  },
                                ),
                              ),
                            ),
                            borderData: FlBorderData(show: false),
                            gridData: FlGridData(
                              show: true,
                              drawVerticalLine: false,
                              drawHorizontalLine: true,
                              horizontalInterval:
                                  maxValue > 0 ? maxValue / 4 : 1.0,
                              getDrawingHorizontalLine: (value) => FlLine(
                                color: colorScheme.outlineVariant.withAlpha(50),
                                strokeWidth: 1,
                              ),
                            ),
                            barGroups:
                                displayEntries.asMap().entries.map((e) {
                              final index = e.key;
                              final entry = e.value;
                              return BarChartGroupData(
                                x: index,
                                barRods: [
                                  BarChartRodData(
                                    toY: entry.value,
                                    color: AppTheme.categoryColors[
                                        index % AppTheme.categoryColors.length],
                                    width: 24,
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(6),
                                    ),
                                  ),
                                ],
                              );
                            }).toList(),
                          ),
                          duration: const Duration(milliseconds: 300),
                        ),
                      ),
                    ],
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.touch_app_outlined,
                        size: 13,
                        color: colorScheme.onSurfaceVariant.withAlpha(150),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'Tap a bar for category transactions',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant.withAlpha(150),
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );

        if (wrapInCard) {
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: chartContent,
            ),
          );
        }
        return chartContent;
      },
    );
  }
}

class _BarKpiChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _BarKpiChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.14 : 0.09),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withValues(alpha: 0.25), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: GoogleFonts.inter(
              fontSize: 10.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.outfit(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
