import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/providers/app_state_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../providers/analytics_providers.dart';
import '../providers/dashboard_providers.dart';
import 'chart_drilldown_sheet.dart';

/// Multi-series 6-month grouped bar chart comparing Income, Living Spend, and
/// Capital Allocations (Savings & Investments), with MoM and savings-rate KPIs.
class CashflowComparisonChart extends ConsumerWidget {
  final bool wrapInCard;

  const CashflowComparisonChart({super.key, this.wrapInCard = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cashflowAsync = ref.watch(monthlyCashflowProvider);
    final currencySymbol = ref.watch(currencyProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return cashflowAsync.when(
      loading: () => const SizedBox(
        height: 220,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => SizedBox(
        height: 180,
        child: Center(
          child: Text(
            'Failed to load cashflow data',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
      data: (summary) {
        if (!summary.hasAnyActivity) {
          final emptyView = Container(
            constraints: const BoxConstraints(minHeight: 190),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.stacked_bar_chart_rounded,
                  size: 48,
                  color: colorScheme.onSurfaceVariant.withAlpha(100),
                ),
                const SizedBox(height: 12),
                Text(
                  'No 6-month cashflow history yet',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Log income and expenses to track retention & MoM velocity',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          );
          return wrapInCard ? Card(child: emptyView) : emptyView;
        }

        final points = summary.points;
        final hasCapital = points.any((p) => p.capitalAllocations > 0);
        double maxVal = 0;
        for (final p in points) {
          maxVal = math.max(
            maxVal,
            math.max(p.income, math.max(p.consumptionExpenses, p.capitalAllocations)),
          );
        }
        final safeMaxY = maxVal > 0 ? maxVal * 1.22 : 100.0;
        final gridInterval = maxVal > 0 ? maxVal / 4 : 25.0;

        final momDelta = summary.momSpendDeltaPct;
        final momLabel = momDelta == null
            ? 'N/A'
            : '${momDelta >= 0 ? '+' : ''}${momDelta.toStringAsFixed(0)}%';
        final momColor = momDelta == null
            ? colorScheme.onSurfaceVariant
            : (momDelta <= 0 ? AppTheme.incomeGreen : AppTheme.expenseRed);

        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Analytical KPI pills
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _KpiPill(
                  label: 'Retained',
                  value: '${summary.avgSavingsRatePct.toStringAsFixed(0)}%',
                  accentColor: summary.avgSavingsRatePct >= 20
                      ? AppTheme.incomeGreen
                      : AppTheme.warningAmber,
                ),
                _KpiPill(
                  label: 'Avg Spend/Mo',
                  value: Formatters.compactCurrency(
                    summary.avgSpend,
                    symbol: currencySymbol,
                  ),
                  accentColor: AppTheme.expenseRed,
                ),
                _KpiPill(
                  label: 'MoM Spend',
                  value: momLabel,
                  accentColor: momColor,
                ),
                if (hasCapital)
                  _KpiPill(
                    label: 'Avg Invested',
                    value: Formatters.compactCurrency(
                      summary.avgCapital,
                      symbol: currencySymbol,
                    ),
                    accentColor: AppTheme.chakraBlue,
                  ),
              ],
            ),
            const SizedBox(height: 12),

            // Series Legend
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 14,
              runSpacing: 4,
              children: [
                _LegendItem(color: AppTheme.incomeGreen, label: 'Income'),
                _LegendItem(color: AppTheme.expenseRed, label: 'Living Spend'),
                if (hasCapital)
                  _LegendItem(color: AppTheme.chakraBlue, label: 'Saved/Inv.'),
              ],
            ),
            const SizedBox(height: 10),

            // Grouped 6-month BarChart
            SizedBox(
              height: 230,
              child: BarChart(
                BarChartData(
                  maxY: safeMaxY,
                  minY: 0,
                  alignment: BarChartAlignment.spaceAround,
                  groupsSpace: 14,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: gridInterval,
                    getDrawingHorizontalLine: (_) => FlLine(
                      color: colorScheme.outlineVariant.withAlpha(55),
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 52,
                        interval: gridInterval,
                        getTitlesWidget: (value, _) {
                          if (value == 0) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Text(
                              Formatters.compactCurrency(
                                value,
                                symbol: currencySymbol,
                              ),
                              textAlign: TextAlign.right,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 10,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 26,
                        getTitlesWidget: (value, _) {
                          final idx = value.toInt();
                          if (idx < 0 || idx >= points.length) {
                            return const SizedBox.shrink();
                          }
                          final isCurrent = idx == points.length - 1;
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              points[idx].shortLabel,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 10.5,
                                fontWeight:
                                    isCurrent ? FontWeight.w700 : FontWeight.w500,
                                color: isCurrent
                                    ? colorScheme.onSurface
                                    : colorScheme.onSurfaceVariant,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    enabled: true,
                    touchCallback: (event, response) {
                      if (event is FlTapUpEvent && response?.spot != null) {
                        final groupIndex =
                            response!.spot!.touchedBarGroupIndex;
                        final rodIndex = response.spot!.touchedRodDataIndex;
                        if (groupIndex < 0 || groupIndex >= points.length) {
                          return;
                        }
                        final pt = points[groupIndex];
                        final monthStart =
                            DateTime(pt.month.year, pt.month.month, 1);
                        final monthEnd = DateTime(
                          pt.month.year,
                          pt.month.month + 1,
                          0,
                          23,
                          59,
                          59,
                          999,
                        );

                        final String type;
                        final String title;
                        final Color accent;
                        final bool excludeNonConsumption;
                        final bool onlyCapital;

                        if (rodIndex == 0) {
                          type = 'income';
                          title = '${pt.fullLabel} · Income';
                          accent = AppTheme.incomeGreen;
                          excludeNonConsumption = false;
                          onlyCapital = false;
                        } else if (hasCapital && rodIndex == 2) {
                          type = 'expense';
                          title = '${pt.fullLabel} · Saved & Invested';
                          accent = AppTheme.chakraBlue;
                          excludeNonConsumption = false;
                          onlyCapital = true;
                        } else {
                          type = 'expense';
                          title = '${pt.fullLabel} · Consumption Spend';
                          accent = AppTheme.expenseRed;
                          excludeNonConsumption = true;
                          onlyCapital = false;
                        }

                        showChartDrillDown(
                          context,
                          params: DrillDownParams(
                            start: monthStart,
                            end: monthEnd,
                            transactionType: type,
                            excludeNonConsumption: excludeNonConsumption,
                            onlyCapitalAllocations: onlyCapital,
                          ),
                          title: title,
                          color: accent,
                        );
                      }
                    },
                    touchTooltipData: BarTouchTooltipData(
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipColor: (_) => isDark
                          ? const Color(0xFF1E1E26)
                          : const Color(0xFF0F172A),
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        if (groupIndex < 0 || groupIndex >= points.length) {
                          return null;
                        }
                        final pt = points[groupIndex];
                        final sb = StringBuffer()
                          ..writeln(pt.fullLabel)
                          ..writeln(
                            'Inflow: ${Formatters.currency(pt.income, symbol: currencySymbol)}',
                          )
                          ..writeln(
                            'Spend: ${Formatters.currency(pt.consumptionExpenses, symbol: currencySymbol)}',
                          );
                        if (pt.capitalAllocations > 0) {
                          sb.writeln(
                            'Saved/Inv: ${Formatters.currency(pt.capitalAllocations, symbol: currencySymbol)}',
                          );
                        }
                        sb.write(
                          'Retention: ${pt.savingsRatePct.toStringAsFixed(0)}%',
                        );
                        return BarTooltipItem(
                          sb.toString(),
                          GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: Colors.white,
                            height: 1.35,
                          ),
                        );
                      },
                    ),
                  ),
                  barGroups: points.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final pt = entry.value;
                    final rodWidth = hasCapital ? 8.0 : 11.0;
                    return BarChartGroupData(
                      x: idx,
                      barsSpace: 3,
                      barRods: [
                        BarChartRodData(
                          toY: pt.income,
                          color: AppTheme.incomeGreen,
                          width: rodWidth,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(4),
                          ),
                        ),
                        BarChartRodData(
                          toY: pt.consumptionExpenses,
                          color: AppTheme.expenseRed,
                          width: rodWidth,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(4),
                          ),
                        ),
                        if (hasCapital)
                          BarChartRodData(
                            toY: pt.capitalAllocations,
                            color: AppTheme.chakraBlue,
                            width: rodWidth,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                          ),
                      ],
                    );
                  }).toList(),
                ),
                duration: const Duration(milliseconds: 280),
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
                      'Tap any month bar to inspect inflow, burn & retention',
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

        if (wrapInCard) {
          return Card(
            child: Padding(padding: const EdgeInsets.all(16), child: content),
          );
        }
        return content;
      },
    );
  }
}

class _KpiPill extends StatelessWidget {
  final String label;
  final String value;
  final Color accentColor;

  const _KpiPill({
    required this.label,
    required this.value,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.25),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: GoogleFonts.inter(
              fontSize: 11,
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.outfit(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: accentColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendItem({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2.5),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
        ),
      ],
    );
  }
}
