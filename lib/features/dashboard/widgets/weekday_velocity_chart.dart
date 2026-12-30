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

/// Behavioral Mon–Sun bar chart showing average/total outflow or inflow per
/// weekday, highlighting peak days, weekend vs weekday ratio, and supporting
/// tap-to-drill-down per weekday.
class WeekdayVelocityChart extends ConsumerStatefulWidget {
  final String transactionType;
  final bool wrapInCard;

  const WeekdayVelocityChart({
    super.key,
    this.transactionType = 'expense',
    this.wrapInCard = false,
  });

  @override
  ConsumerState<WeekdayVelocityChart> createState() =>
      _WeekdayVelocityChartState();
}

class _WeekdayVelocityChartState extends ConsumerState<WeekdayVelocityChart> {
  bool _showAveragePerDay = true;

  @override
  Widget build(BuildContext context) {
    final velocityAsync = ref.watch(weekdayVelocityProvider);
    final currencySymbol = ref.watch(currencyProvider);
    final range = ref.watch(dateRangeProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return velocityAsync.when(
      loading: () => const SizedBox(
        height: 220,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => SizedBox(
        height: 180,
        child: Center(
          child: Text(
            'Failed to load weekday velocity',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
      data: (stats) {
        if (!stats.hasData) {
          final emptyView = Container(
            constraints: const BoxConstraints(minHeight: 190),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.calendar_view_week_rounded,
                  size: 48,
                  color: colorScheme.onSurfaceVariant.withAlpha(100),
                ),
                const SizedBox(height: 12),
                Text(
                  widget.transactionType == 'expense'
                      ? 'No spending velocity data yet'
                      : 'No income velocity data yet',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Track activity across weekdays & weekends to spot behavioral patterns',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          );
          return wrapEmpty(emptyView);
        }

        final isExpense = widget.transactionType == 'expense';
        final primaryBarColor =
            isExpense ? AppTheme.chakraBlue : AppTheme.incomeGreen;
        final peakBarColor =
            isExpense ? AppTheme.expenseRed : const Color(0xFF059669);

        final values = stats.buckets
            .map((b) => _showAveragePerDay ? b.avgAmount : b.totalAmount)
            .toList();
        final maxVal = values.reduce(math.max);
        final avgAcrossDays =
            values.fold<double>(0, (s, v) => s + v) / math.max(1, values.length);
        final safeMaxY = maxVal > 0 ? maxVal * 1.25 : 100.0;
        final interval = maxVal > 0 ? maxVal / 4 : 25.0;

        final peakWeekday = stats.peakBucket?.weekday;
        final ratio = stats.weekendToWeekdayRatio;

        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header KPI chips + Avg/Total toggle
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (stats.peakBucket != null)
                      _VelocityPill(
                        label: 'Peak',
                        value:
                            '${stats.peakBucket!.shortLabel} (${Formatters.compactCurrency(_showAveragePerDay ? stats.peakBucket!.avgAmount : stats.peakBucket!.totalAmount, symbol: currencySymbol)})',
                        color: peakBarColor,
                      ),
                    if (ratio != null)
                      _VelocityPill(
                        label: 'Wknd vs Wkday',
                        value: '${ratio.toStringAsFixed(1)}x',
                        color: isExpense
                            ? (ratio >= 1.4
                                ? AppTheme.warningAmber
                                : AppTheme.incomeGreen)
                            : AppTheme.chakraBlue,
                      ),
                  ],
                ),
                _ModeToggleChip(
                  showAvg: _showAveragePerDay,
                  onChanged: (v) => setState(() => _showAveragePerDay = v),
                ),
              ],
            ),
            const SizedBox(height: 14),

            SizedBox(
              height: 225,
              child: BarChart(
                BarChartData(
                  maxY: safeMaxY,
                  minY: 0,
                  alignment: BarChartAlignment.spaceAround,
                  extraLinesData: avgAcrossDays > 0
                      ? ExtraLinesData(
                          horizontalLines: [
                            HorizontalLine(
                              y: avgAcrossDays,
                              color: colorScheme.onSurfaceVariant.withAlpha(140),
                              strokeWidth: 1.2,
                              dashArray: [5, 4],
                              label: HorizontalLineLabel(
                                show: true,
                                alignment: Alignment.topRight,
                                padding: const EdgeInsets.only(right: 4, bottom: 2),
                                style: GoogleFonts.inter(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                labelResolver: (_) =>
                                    'Avg ${Formatters.compactCurrency(avgAcrossDays, symbol: currencySymbol)}',
                              ),
                            ),
                          ],
                        )
                      : null,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: interval,
                    getDrawingHorizontalLine: (_) => FlLine(
                      color: colorScheme.outlineVariant.withAlpha(50),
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
                        reservedSize: 50,
                        interval: interval,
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
                        reservedSize: 28,
                        getTitlesWidget: (value, _) {
                          final idx = value.toInt();
                          if (idx < 0 || idx >= stats.buckets.length) {
                            return const SizedBox.shrink();
                          }
                          final b = stats.buckets[idx];
                          final isPeak = b.weekday == peakWeekday;
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              b.shortLabel,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 11,
                                fontWeight: isPeak
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isPeak
                                    ? peakBarColor
                                    : (b.isWeekend
                                        ? colorScheme.onSurface
                                        : colorScheme.onSurfaceVariant),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    enabled: true,
                    touchTooltipData: BarTouchTooltipData(
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipColor: (_) => isDark
                          ? const Color(0xFF1E1E26)
                          : const Color(0xFF0F172A),
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        final b = stats.buckets[groupIndex];
                        return BarTooltipItem(
                          '${b.fullLabel}\n'
                          'Avg/day: ${Formatters.currency(b.avgAmount, symbol: currencySymbol)}\n'
                          'Total: ${Formatters.currency(b.totalAmount, symbol: currencySymbol)} (${b.transactionCount} tx)',
                          GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: Colors.white,
                            height: 1.35,
                          ),
                        );
                      },
                    ),
                    touchCallback: (event, response) {
                      if (event is FlTapUpEvent) {
                        final idx = response?.spot?.touchedBarGroupIndex ?? -1;
                        if (idx >= 0 && idx < stats.buckets.length) {
                          final bucket = stats.buckets[idx];
                          if (bucket.totalAmount > 0) {
                            showChartDrillDown(
                              context,
                              params: DrillDownParams(
                                weekday: bucket.weekday,
                                start: range.start,
                                end: range.end,
                                transactionType: widget.transactionType,
                              ),
                              title: '${bucket.fullLabel} Activity',
                              color: bucket.weekday == peakWeekday
                                  ? peakBarColor
                                  : primaryBarColor,
                            );
                          }
                        }
                      }
                    },
                  ),
                  barGroups: stats.buckets.asMap().entries.map((e) {
                    final idx = e.key;
                    final b = e.value;
                    final isPeak = b.weekday == peakWeekday;
                    final rodVal = _showAveragePerDay ? b.avgAmount : b.totalAmount;
                    final rodColor = isPeak
                        ? peakBarColor
                        : (b.isWeekend
                            ? primaryBarColor
                            : primaryBarColor.withValues(alpha: 0.72));
                    return BarChartGroupData(
                      x: idx,
                      barRods: [
                        BarChartRodData(
                          toY: rodVal,
                          color: rodColor,
                          width: 22,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(6),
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
                      'Tap a day bar to inspect all transactions on that day',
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

        return wrapEmpty(content);
      },
    );
  }

  Widget wrapEmpty(Widget child) {
    if (widget.wrapInCard) {
      return Card(
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      );
    }
    return child;
  }
}

class _VelocityPill extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _VelocityPill({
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
        color: color.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withValues(alpha: 0.28), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: GoogleFonts.inter(
              fontSize: 10.5,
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
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeToggleChip extends StatelessWidget {
  final bool showAvg;
  final ValueChanged<bool> onChanged;

  const _ModeToggleChip({required this.showAvg, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bg = isDark
        ? AppTheme.bgSurfaceElevatedDark
        : AppTheme.bgSurfaceElevatedLight;
    final border = isDark ? const Color(0x1AFFFFFF) : AppTheme.borderLight;

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _opt(context, 'Avg/Day', showAvg, () => onChanged(true), isDark),
          _opt(context, 'Total', !showAvg, () => onChanged(false), isDark),
        ],
      ),
    );
  }

  Widget _opt(
    BuildContext context,
    String text,
    bool active,
    VoidCallback onTap,
    bool isDark,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: active
              ? (isDark ? Colors.white.withAlpha(32) : Colors.white)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          style: GoogleFonts.inter(
            fontSize: 10.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active
                ? Theme.of(context).colorScheme.onSurface
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
