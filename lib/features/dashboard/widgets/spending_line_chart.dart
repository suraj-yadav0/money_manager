import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:drift/drift.dart' hide Column;

import '../../../core/providers/app_state_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../transactions/services/transaction_classifier.dart';
import '../providers/dashboard_providers.dart';
import 'chart_drilldown_sheet.dart';

/// Line chart showing daily or cumulative spending/income trends over the selected period.
class SpendingLineChart extends ConsumerStatefulWidget {
  final String transactionType;
  final bool wrapInCard;

  const SpendingLineChart({
    super.key,
    this.transactionType = 'expense',
    this.wrapInCard = false,
  });

  @override
  ConsumerState<SpendingLineChart> createState() => _SpendingLineChartState();
}

class _SpendingLineChartState extends ConsumerState<SpendingLineChart> {
  ({DateTime start, DateTime end})? _range;
  Future<List<_DailySpend>>? _dailySpendingFuture;
  bool _cumulativeMode = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currencySymbol = ref.watch(currencyProvider);
    final isDark = theme.brightness == Brightness.dark;

    // Listen to date range changes and recompute the future when it changes.
    ref.listen<({DateTime start, DateTime end})>(dateRangeProvider, (
      previous,
      next,
    ) {
      if (previous == next) {
        return;
      }
      setState(() {
        _range = next;
        _dailySpendingFuture = _getDailySpending(ref, next.start, next.end);
      });
    });

    // Initialize on first build
    final currentRange = ref.read(dateRangeProvider);
    if (_range == null || _dailySpendingFuture == null) {
      _range = currentRange;
      _dailySpendingFuture = _getDailySpending(
        ref,
        currentRange.start,
        currentRange.end,
      );
    }

    return FutureBuilder<List<_DailySpend>>(
      future: _dailySpendingFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SizedBox(
            height: 200,
            child: Center(child: CircularProgressIndicator()),
          );
        }

        if (snapshot.hasError) {
          final errorView = Container(
            constraints: const BoxConstraints(minHeight: 180),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 48,
                  color: colorScheme.error.withAlpha(180),
                ),
                const SizedBox(height: 12),
                Text(
                  widget.transactionType == 'expense'
                      ? 'Failed to load spending data'
                      : 'Failed to load income data',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
          return widget.wrapInCard ? Card(child: errorView) : errorView;
        }

        final data = snapshot.data ?? [];
        final hasAnyPositive = data.any((d) => d.amount > 0);
        if (data.isEmpty || !hasAnyPositive) {
          final emptyView = Container(
            constraints: const BoxConstraints(minHeight: 180),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.show_chart,
                  size: 48,
                  color: colorScheme.onSurfaceVariant.withAlpha(100),
                ),
                const SizedBox(height: 12),
                Text(
                  widget.transactionType == 'expense'
                      ? 'No spending data'
                      : 'No income data',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
          return widget.wrapInCard ? Card(child: emptyView) : emptyView;
        }

        final isExpense = widget.transactionType == 'expense';
        final lineColor = isExpense ? AppTheme.expenseRed : AppTheme.incomeGreen;

        // Compute analytics metrics
        final totalSum = data.fold<double>(0, (s, d) => s + d.amount);
        final avgPerDay = totalSum / math.max(1, data.length);
        final peakDay = data.reduce((a, b) => a.amount >= b.amount ? a : b);
        final activeDays = data.where((d) => d.amount > 0).length;
        final zeroDays = data.length - activeDays;

        // Build cumulative series when toggled
        double running = 0;
        final List<double> seriesValues = data.map((d) {
          if (_cumulativeMode) {
            running += d.amount;
            return running;
          }
          return d.amount;
        }).toList();

        final rawMaxY = seriesValues.reduce(math.max);
        final safeMaxY = rawMaxY > 0 ? rawMaxY * 1.18 : 100.0;
        final horizontalInterval = rawMaxY > 0 ? rawMaxY / 4 : 25.0;

        final chartContent = LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = _cumulativeMode
                ? constraints.maxWidth
                : (data.length * 44.0).clamp(constraints.maxWidth, 5000.0);

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top analytics pills + Daily / Cumulative switch
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _TrendPill(
                          label: 'Avg/Day',
                          value: Formatters.compactCurrency(
                            avgPerDay,
                            symbol: currencySymbol,
                          ),
                          color: colorScheme.primary,
                        ),
                        _TrendPill(
                          label: 'Peak',
                          value:
                              '${Formatters.shortDate(peakDay.date)} (${Formatters.compactCurrency(peakDay.amount, symbol: currencySymbol)})',
                          color: lineColor,
                        ),
                        if (isExpense)
                          _TrendPill(
                            label: 'No-Spend',
                            value: '$zeroDays/${data.length}d',
                            color: AppTheme.incomeGreen,
                          ),
                      ],
                    ),
                    _TrendModeToggle(
                      cumulative: _cumulativeMode,
                      onChanged: (val) => setState(() => _cumulativeMode = val),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    height: 255,
                    width: contentWidth,
                    child: LineChart(
                      LineChartData(
                        gridData: FlGridData(
                          show: true,
                          drawVerticalLine: false,
                          horizontalInterval: horizontalInterval,
                          getDrawingHorizontalLine: (value) => FlLine(
                            color: colorScheme.outlineVariant.withAlpha(50),
                            strokeWidth: 1,
                          ),
                        ),
                        extraLinesData: !_cumulativeMode && avgPerDay > 0
                            ? ExtraLinesData(
                                horizontalLines: [
                                  HorizontalLine(
                                    y: avgPerDay,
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
                                          'Avg ${Formatters.compactCurrency(avgPerDay, symbol: currencySymbol)}',
                                    ),
                                  ),
                                ],
                              )
                            : null,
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
                              reservedSize: 54,
                              interval: horizontalInterval,
                              getTitlesWidget: (value, meta) {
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
                              reservedSize: 24,
                              interval: _getInterval(data.length),
                              getTitlesWidget: (value, meta) {
                                final index = value.toInt();
                                if (index >= 0 && index < data.length) {
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      _formatDate(data[index].date),
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        fontSize: 10,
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
                        lineTouchData: LineTouchData(
                          enabled: true,
                          touchTooltipData: LineTouchTooltipData(
                            fitInsideHorizontally: true,
                            fitInsideVertically: true,
                            getTooltipColor: (_) => isDark
                                ? const Color(0xFF1E1E26)
                                : const Color(0xFF0F172A),
                            getTooltipItems: (spots) {
                              return spots.map((spot) {
                                final idx = spot.x.toInt();
                                final dailySpend = data[idx];
                                final date = dailySpend.date;

                                final sb = StringBuffer();
                                sb.writeln(Formatters.shortDate(date));
                                if (_cumulativeMode) {
                                  sb.writeln(
                                    'Cumulative: ${Formatters.currency(spot.y, symbol: currencySymbol)}',
                                  );
                                  sb.writeln(
                                    'Day: ${Formatters.currency(dailySpend.amount, symbol: currencySymbol)}',
                                  );
                                } else {
                                  sb.writeln(
                                    Formatters.currency(
                                      spot.y,
                                      symbol: currencySymbol,
                                    ),
                                  );
                                }

                                if (dailySpend.topTransactions.isNotEmpty) {
                                  for (final name in dailySpend.topTransactions) {
                                    sb.writeln('• $name');
                                  }
                                  if (dailySpend.hasMore) {
                                    sb.write('+ more');
                                  }
                                }

                                return LineTooltipItem(
                                  sb.toString().trim(),
                                  GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.white,
                                    height: 1.35,
                                  ),
                                );
                              }).toList();
                            },
                          ),
                          touchCallback: (event, response) {
                            if (event is FlTapUpEvent) {
                              final spotIndex =
                                  response?.lineBarSpots?.first.spotIndex ?? -1;
                              if (spotIndex >= 0 && spotIndex < data.length) {
                                final daily = data[spotIndex];
                                if (daily.amount > 0) {
                                  final range = ref.read(dateRangeProvider);
                                  showChartDrillDown(
                                    context,
                                    params: DrillDownParams(
                                      date: daily.date,
                                      start: range.start,
                                      end: range.end,
                                      transactionType: widget.transactionType,
                                    ),
                                    title: Formatters.date(daily.date),
                                    color: lineColor,
                                  );
                                }
                              }
                            }
                          },
                        ),
                        lineBarsData: [
                          LineChartBarData(
                            spots: seriesValues
                                .asMap()
                                .entries
                                .map((e) => FlSpot(e.key.toDouble(), e.value))
                                .toList(),
                            isCurved: true,
                            curveSmoothness: 0.25,
                            preventCurveOverShooting: true,
                            color: lineColor,
                            barWidth: 2.8,
                            isStrokeCapRound: true,
                            dotData: FlDotData(
                              show: !_cumulativeMode && data.length <= 14,
                              getDotPainter: (spot, percent, bar, index) {
                                return FlDotCirclePainter(
                                  radius: 3.5,
                                  color: lineColor,
                                  strokeWidth: 2,
                                  strokeColor: colorScheme.surface,
                                );
                              },
                            ),
                            belowBarData: BarAreaData(
                              show: true,
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  lineColor.withAlpha(75),
                                  lineColor.withAlpha(8),
                                ],
                              ),
                            ),
                          ),
                        ],
                        minX: 0,
                        maxX: math.max(1, data.length - 1).toDouble(),
                        minY: 0,
                        maxY: safeMaxY,
                      ),
                      duration: const Duration(milliseconds: 280),
                    ),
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
                          'Tap any point on the curve for day details',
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

        if (widget.wrapInCard) {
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

  Future<List<_DailySpend>> _getDailySpending(
    WidgetRef ref,
    DateTime start,
    DateTime end,
  ) async {
    final db = ref.read(databaseProvider);

    DateTime effectiveEnd = end;
    final now = DateTime.now();
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
    if (effectiveEnd.isAfter(todayEnd)) {
      effectiveEnd = todayEnd;
    }
    final daysDiff = effectiveEnd.difference(start).inDays;
    if (daysDiff > 365) {
      effectiveEnd = start.add(const Duration(days: 365));
    }
    if (effectiveEnd.isBefore(start)) {
      return const [];
    }

    final allTransactions =
        await (db.select(db.transactions)..where(
              (t) =>
                  t.type.equals(widget.transactionType) &
                  t.timestamp.isBetweenValues(start, effectiveEnd),
            ))
            .join([
              leftOuterJoin(
                db.categories,
                db.categories.id.equalsExp(db.transactions.categoryId),
              ),
            ])
            .get();

    final Map<DateTime, double> dailyTotals = {};
    final Map<DateTime, List<String>> dailyNotes = {};
    final Map<DateTime, int> dailyCounts = {};

    for (final row in allTransactions) {
      final t = row.readTable(db.transactions);
      final c = row.readTableOrNull(db.categories);

      if (TransactionClassifier.isTransfer(t)) continue;
      if (widget.transactionType == 'expense' &&
          TransactionClassifier.isExcludedFromExpenses(t, c)) {
        continue;
      }

      final date = DateTime(
        t.timestamp.year,
        t.timestamp.month,
        t.timestamp.day,
      );

      dailyTotals[date] = (dailyTotals[date] ?? 0) + t.amount;
      dailyCounts[date] = (dailyCounts[date] ?? 0) + 1;

      dailyNotes[date] ??= [];
      String label = t.note ?? c?.name ?? 'Transaction';
      if (label.isEmpty) label = c?.name ?? 'Transaction';

      if (dailyNotes[date]!.length < 3) {
        dailyNotes[date]!.add(label);
      }
    }

    final List<_DailySpend> result = [];
    DateTime current = DateTime(start.year, start.month, start.day);
    final endDate = DateTime(
      effectiveEnd.year,
      effectiveEnd.month,
      effectiveEnd.day,
    );

    while (!current.isAfter(endDate)) {
      final amount = dailyTotals[current] ?? 0;
      final notes = dailyNotes[current] ?? [];
      final totalCount = dailyCounts[current] ?? 0;

      result.add(
        _DailySpend(
          date: current,
          amount: amount,
          topTransactions: notes,
          hasMore: totalCount > 3,
        ),
      );
      current = current.add(const Duration(days: 1));
    }

    return result;
  }

  double _getInterval(int dataLength) {
    if (dataLength <= 7) return 1;
    if (dataLength <= 14) return 2;
    if (dataLength <= 31) return 5;
    return math.max(7, (dataLength / 6).floor()).toDouble();
  }

  String _formatDate(DateTime date) {
    return Formatters.shortDate(date);
  }
}

class _DailySpend {
  final DateTime date;
  final double amount;
  final List<String> topTransactions;
  final bool hasMore;

  _DailySpend({
    required this.date,
    required this.amount,
    this.topTransactions = const [],
    this.hasMore = false,
  });
}

class _TrendPill extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _TrendPill({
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

class _TrendModeToggle extends StatelessWidget {
  final bool cumulative;
  final ValueChanged<bool> onChanged;

  const _TrendModeToggle({required this.cumulative, required this.onChanged});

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
          _opt(context, 'Daily', !cumulative, () => onChanged(false), isDark),
          _opt(
            context,
            'Cumulative',
            cumulative,
            () => onChanged(true),
            isDark,
          ),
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

