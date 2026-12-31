import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/presentation/glass_widgets.dart';
import '../../../core/providers/app_state_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../dashboard/providers/dashboard_providers.dart';
import '../../dashboard/widgets/chart_drilldown_sheet.dart';
import '../../insights/screens/insights_screen.dart';
import '../../transactions/screens/all_transactions_screen.dart';
import '../providers/budget_provider.dart';

enum _BudgetChartMode { vsActual, allocation }

/// Interactive analytics card for BudgetScreen featuring:
/// 1. Grouped Budget vs Actual Outflow bar chart with `All` / `At Risk (>=80%)` filter.
/// 2. Budget Pool Allocation donut chart with slice telemetry.
class BudgetAnalyticsCard extends ConsumerStatefulWidget {
  final BudgetStats stats;

  const BudgetAnalyticsCard({super.key, required this.stats});

  @override
  ConsumerState<BudgetAnalyticsCard> createState() =>
      _BudgetAnalyticsCardState();
}

class _BudgetAnalyticsCardState extends ConsumerState<BudgetAnalyticsCard> {
  _BudgetChartMode _mode = _BudgetChartMode.vsActual;
  bool _atRiskOnly = false;
  int _touchedSliceIndex = -1;

  @override
  Widget build(BuildContext context) {
    final stats = widget.stats;
    final currencySymbol = ref.watch(currencyProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    if (stats.categoryStats.isEmpty) {
      return const SizedBox.shrink();
    }

    final sortedByBurn = List<CategoryBudgetStats>.from(stats.categoryStats)
      ..sort((a, b) => b.percentUsed.compareTo(a.percentUsed));
    final overCount =
        stats.categoryStats.where((c) => c.isOverBudget).length;
    final nearCount =
        stats.categoryStats.where((c) => c.isNearLimit).length;
    final atRiskCategories = stats.categoryStats
        .where((c) => c.isOverBudget || c.isNearLimit)
        .toList();
    final highestBurn = sortedByBurn.first;

    return GlassContainer(
      padding: const EdgeInsets.all(18),
      borderRadius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header + segmented view switcher
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Budget Analytics',
                      style: GoogleFonts.outfit(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _mode == _BudgetChartMode.vsActual
                          ? 'Planned ceiling vs realized spending'
                          : 'Monthly pool allocation across categories',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.1)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _ModePill(
                      icon: Icons.bar_chart_rounded,
                      label: 'vs Actual',
                      selected: _mode == _BudgetChartMode.vsActual,
                      onTap: () =>
                          setState(() => _mode = _BudgetChartMode.vsActual),
                    ),
                    _ModePill(
                      icon: Icons.pie_chart_rounded,
                      label: 'Pool',
                      selected: _mode == _BudgetChartMode.allocation,
                      onTap: () =>
                          setState(() => _mode = _BudgetChartMode.allocation),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Summary KPI telemetry pills
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _BudgetKpiPill(
                label: 'Pool Used',
                value: '${stats.percentUsed.toStringAsFixed(0)}%',
                color: stats.isOverBudget
                    ? AppTheme.expenseRed
                    : stats.percentUsed >= 80
                        ? AppTheme.warningAmber
                        : AppTheme.incomeGreen,
              ),
              _BudgetKpiPill(
                label: 'Highest Burn',
                value:
                    '${highestBurn.name} (${highestBurn.percentUsed.toStringAsFixed(0)}%)',
                color: highestBurn.isOverBudget
                    ? AppTheme.expenseRed
                    : highestBurn.isNearLimit
                        ? AppTheme.warningAmber
                        : AppTheme.chakraBlue,
              ),
              _BudgetKpiPill(
                label: overCount > 0
                    ? 'Over Limit'
                    : nearCount > 0
                        ? 'Near Limit'
                        : 'Health',
                value: overCount > 0
                    ? '$overCount ${overCount == 1 ? 'category' : 'categories'}'
                    : nearCount > 0
                        ? '$nearCount ${nearCount == 1 ? 'category' : 'categories'}'
                        : 'All on track',
                color: overCount > 0
                    ? AppTheme.expenseRed
                    : nearCount > 0
                        ? AppTheme.warningAmber
                        : AppTheme.incomeGreen,
              ),
            ],
          ),
          const SizedBox(height: 14),

          if (_mode == _BudgetChartMode.vsActual)
            _buildVsActualView(
              context: context,
              allCategories: sortedByBurn,
              atRiskCategories: atRiskCategories,
              currencySymbol: currencySymbol,
            )
          else
            _buildAllocationView(
              context: context,
              stats: stats,
              currencySymbol: currencySymbol,
            ),
        ],
      ),
    );
  }

  Widget _buildVsActualView({
    required BuildContext context,
    required List<CategoryBudgetStats> allCategories,
    required List<CategoryBudgetStats> atRiskCategories,
    required String currencySymbol,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final displayed = _atRiskOnly ? atRiskCategories : allCategories;

    final budgetBarColor = isDark
        ? Colors.white.withValues(alpha: 0.25)
        : Colors.black.withValues(alpha: 0.16);

    double maxVal = 0;
    for (final c in displayed) {
      maxVal = math.max(maxVal, math.max(c.budget, c.spent));
    }
    final maxY = maxVal > 0 ? maxVal * 1.22 : 100.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // All vs At Risk filter row + Legend
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _FilterPill(
                  label: 'All (${allCategories.length})',
                  selected: !_atRiskOnly,
                  onTap: () => setState(() => _atRiskOnly = false),
                ),
                const SizedBox(width: 6),
                _FilterPill(
                  label: 'At Risk (${atRiskCategories.length})',
                  selected: _atRiskOnly,
                  accent: atRiskCategories.isNotEmpty
                      ? AppTheme.warningAmber
                      : null,
                  onTap: () => setState(() => _atRiskOnly = true),
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                _LegendItem(color: budgetBarColor, label: 'Budget'),
                const _LegendItem(color: AppTheme.incomeGreen, label: 'Safe'),
                const _LegendItem(color: AppTheme.warningAmber, label: '80%+'),
                const _LegendItem(color: AppTheme.expenseRed, label: 'Over'),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),

        if (displayed.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
            decoration: BoxDecoration(
              color: AppTheme.incomeGreen.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppTheme.incomeGreen.withValues(alpha: 0.25),
              ),
            ),
            child: Column(
              children: [
                const Icon(
                  Icons.check_circle_outline_rounded,
                  color: AppTheme.incomeGreen,
                  size: 32,
                ),
                const SizedBox(height: 8),
                Text(
                  'No at-risk categories',
                  style: GoogleFonts.outfit(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.incomeGreen,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Every budgeted category is currently under 80% utilization.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final neededWidth = displayed.length * 66.0;
              final chartWidth = math.max(constraints.maxWidth, neededWidth);
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  height: 230,
                  width: chartWidth,
                  child: BarChart(
                    BarChartData(
                      alignment: BarChartAlignment.spaceAround,
                      maxY: maxY,
                      gridData: FlGridData(
                        show: true,
                        drawVerticalLine: false,
                        horizontalInterval: maxY / 4,
                        getDrawingHorizontalLine: (value) => FlLine(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.06),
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
                            reservedSize: 48,
                            interval: maxY / 4,
                            getTitlesWidget: (value, meta) {
                              if (value <= 0) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Text(
                                  Formatters.compactCurrency(
                                    value,
                                    symbol: currencySymbol,
                                  ),
                                  style: GoogleFonts.inter(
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
                            reservedSize: 34,
                            getTitlesWidget: (value, meta) {
                              final idx = value.toInt();
                              if (idx < 0 || idx >= displayed.length) {
                                return const SizedBox.shrink();
                              }
                              final cat = displayed[idx];
                              final shortName = cat.name.length > 9
                                  ? '${cat.name.substring(0, 8)}…'
                                  : cat.name;
                              return Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  shortName,
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w500,
                                    color: cat.isOverBudget
                                        ? AppTheme.expenseRed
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
                            final idx = response!.spot!.touchedBarGroupIndex;
                            if (idx < 0 || idx >= displayed.length) return;
                            final cat = displayed[idx];
                            final barColor = cat.isOverBudget
                                ? AppTheme.expenseRed
                                : cat.isNearLimit
                                    ? AppTheme.warningAmber
                                    : AppTheme.incomeGreen;
                            _openCategoryDrillDown(context, cat, barColor);
                          }
                        },
                        touchTooltipData: BarTouchTooltipData(
                          fitInsideHorizontally: true,
                          fitInsideVertically: true,
                          getTooltipColor: (_) => isDark
                              ? const Color(0xFF1E1E26)
                              : const Color(0xFF0F172A),
                          getTooltipItem: (group, groupIndex, rod, rodIndex) {
                            final cat = displayed[groupIndex];
                            final diffLabel = cat.isOverBudget
                                ? 'Over by ${Formatters.currency(cat.spent - cat.budget, symbol: currencySymbol)}'
                                : '${Formatters.currency(cat.remaining, symbol: currencySymbol)} left';
                            return BarTooltipItem(
                              '${cat.name}\n'
                              'Spent: ${Formatters.currency(cat.spent, symbol: currencySymbol)} (${cat.percentUsed.toStringAsFixed(0)}%)\n'
                              'Budget: ${Formatters.currency(cat.budget, symbol: currencySymbol)}\n'
                              '$diffLabel',
                              GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            );
                          },
                        ),
                      ),
                      barGroups: List.generate(displayed.length, (i) {
                        final c = displayed[i];
                        final spentColor = c.isOverBudget
                            ? AppTheme.expenseRed
                            : c.isNearLimit
                                ? AppTheme.warningAmber
                                : AppTheme.incomeGreen;
                        return BarChartGroupData(
                          x: i,
                          barsSpace: 4,
                          barRods: [
                            BarChartRodData(
                              toY: c.budget,
                              width: 12,
                              color: budgetBarColor,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4),
                              ),
                            ),
                            BarChartRodData(
                              toY: c.spent,
                              width: 12,
                              color: spentColor,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4),
                              ),
                            ),
                          ],
                        );
                      }),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildAllocationView({
    required BuildContext context,
    required BudgetStats stats,
    required String currencySymbol,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final sortedByBudget = List<CategoryBudgetStats>.from(stats.categoryStats)
      ..sort((a, b) => b.budget.compareTo(a.budget));

    final slices = <({
      String name,
      double budget,
      double spent,
      bool isOver,
      bool isNear,
      Color color,
    })>[];

    for (int i = 0; i < sortedByBudget.length && i < 5; i++) {
      final c = sortedByBudget[i];
      slices.add((
        name: c.name,
        budget: c.budget,
        spent: c.spent,
        isOver: c.isOverBudget,
        isNear: c.isNearLimit,
        color: AppTheme.categoryColors[i % AppTheme.categoryColors.length],
      ));
    }

    if (sortedByBudget.length > 5) {
      final rest = sortedByBudget.skip(5);
      final restBudget = rest.fold<double>(0, (s, c) => s + c.budget);
      final restSpent = rest.fold<double>(0, (s, c) => s + c.spent);
      if (restBudget > 0) {
        slices.add((
          name: 'Other (${sortedByBudget.length - 5})',
          budget: restBudget,
          spent: restSpent,
          isOver: rest.any((c) => c.isOverBudget),
          isNear: rest.any((c) => c.isNearLimit),
          color: AppTheme.categoryColors[5],
        ));
      }
    }

    final totalBudget = stats.totalBudget > 0 ? stats.totalBudget : 1.0;
    final safeIdx =
        (_touchedSliceIndex >= 0 && _touchedSliceIndex < slices.length)
            ? _touchedSliceIndex
            : -1;
    final active = safeIdx >= 0 ? slices[safeIdx] : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 204,
          child: Row(
            children: [
              // Donut Chart + Center Telemetry
              Expanded(
                flex: 5,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        sections: List.generate(slices.length, (i) {
                          final slice = slices[i];
                          final isTouched = i == safeIdx;
                          final pct = (slice.budget / totalBudget) * 100;
                          return PieChartSectionData(
                            value: slice.budget,
                            color: slice.color,
                            radius: isTouched ? 34 : 28,
                            title: pct >= 12 ? '${pct.toStringAsFixed(0)}%' : '',
                            titleStyle: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          );
                        }),
                        sectionsSpace: 2,
                        centerSpaceRadius: 42,
                        pieTouchData: PieTouchData(
                          touchCallback: (event, response) {
                            if (event is FlTapUpEvent) {
                              final touched =
                                  response?.touchedSection?.touchedSectionIndex ??
                                      -1;
                              setState(() {
                                _touchedSliceIndex =
                                    _touchedSliceIndex == touched ? -1 : touched;
                              });
                            }
                          },
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 78,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            active != null ? active.name : 'Budget Pool',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 1),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              Formatters.compactCurrency(
                                active != null ? active.budget : stats.totalBudget,
                                symbol: currencySymbol,
                              ),
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (active != null)
                            Text(
                              '${(active.budget / totalBudget * 100).toStringAsFixed(0)}% pool',
                              style: GoogleFonts.inter(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: active.color,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // Legend
              Expanded(
                flex: 6,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(slices.length, (i) {
                    final s = slices[i];
                    final pct = (s.budget / totalBudget * 100);
                    final isSelected = i == safeIdx;
                    return InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => setState(() {
                        _touchedSliceIndex = isSelected ? -1 : i;
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        margin: const EdgeInsets.symmetric(vertical: 1.5),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? s.color.withValues(alpha: 0.14)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                color: s.color,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                s.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${pct.toStringAsFixed(0)}%',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: s.color,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              Formatters.compactCurrency(
                                s.budget,
                                symbol: currencySymbol,
                              ),
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (active == null)
          Text(
            'Tap any slice or category row to inspect or deep-link transactions.',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 11,
              color: colorScheme.onSurfaceVariant,
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (active.name != 'Other') ...[
                ActionChip(
                  avatar: Icon(Icons.list_alt_rounded, size: 15, color: active.color),
                  label: Text('Inspect ${active.name}'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    final match = sortedByBudget.firstWhere(
                      (c) => c.name == active.name,
                    );
                    _openCategoryDrillDown(context, match, active.color);
                  },
                ),
                ActionChip(
                  avatar: const Icon(Icons.receipt_long_rounded, size: 15),
                  label: const Text('Ledger'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    final month = ref.read(budgetSelectedMonthProvider);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => AllTransactionsScreen(
                          initialMonth: DateTime(month.year, month.month),
                          initialType: 'all',
                          initialCategoryName: active.name,
                        ),
                      ),
                    );
                  },
                ),
                ActionChip(
                  avatar: const Icon(Icons.insights_rounded, size: 15),
                  label: const Text('Insights'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    final month = ref.read(budgetSelectedMonthProvider);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => InsightsScreen(
                          focusCategoryName: active.name,
                          focusTransactionType: 'expense',
                          focusMonth: DateTime(month.year, month.month),
                        ),
                      ),
                    );
                  },
                ),
              ] else
                ActionChip(
                  avatar: const Icon(Icons.receipt_long_rounded, size: 15),
                  label: const Text('View in Ledger'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    final month = ref.read(budgetSelectedMonthProvider);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => AllTransactionsScreen(
                          initialMonth: DateTime(month.year, month.month),
                          initialType: 'expense',
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
      ],
    );
  }

  void _openCategoryDrillDown(
    BuildContext context,
    CategoryBudgetStats cat,
    Color accent,
  ) {
    final month = ref.read(budgetSelectedMonthProvider);
    final monthStart = DateTime(month.year, month.month, 1);
    final monthEnd = DateTime(month.year, month.month + 1, 0, 23, 59, 59, 999);
    showChartDrillDown(
      context,
      params: DrillDownParams(
        categoryName: cat.name,
        start: monthStart,
        end: monthEnd,
        transactionType: 'expense',
        excludeNonConsumption: false,
      ),
      title: cat.name,
      color: accent,
      budgetCeiling: cat.budget,
    );
  }
}

class _ModePill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ModePill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: isDark ? 0.2 : 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final Color? accent;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    required this.selected,
    this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = accent ?? theme.colorScheme.primary;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: 0.16)
              : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? color.withValues(alpha: 0.6)
                : theme.dividerColor.withValues(alpha: 0.2),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? color : theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _BudgetKpiPill extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _BudgetKpiPill({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 11,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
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
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10.5),
        ),
      ],
    );
  }
}
