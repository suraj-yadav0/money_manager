import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/presentation/glass_widgets.dart';
import '../../../core/providers/app_state_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../dashboard/providers/analytics_providers.dart';
import '../../dashboard/widgets/cashflow_comparison_chart.dart';
import '../../dashboard/widgets/weekday_velocity_chart.dart';
import '../../transactions/screens/all_transactions_screen.dart';
import '../services/insights_engine.dart';

class InsightsScreen extends ConsumerStatefulWidget {
  const InsightsScreen({super.key});

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends ConsumerState<InsightsScreen> {
  String _insightFilter = 'all'; // 'all', 'alerts', 'wealth'

  @override
  Widget build(BuildContext context) {
    final reportAsync = ref.watch(financialHealthProvider);
    final currencySymbol = ref.watch(currencyProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return GlassScaffold(
      appBar: AppBar(
        title: Text(
          'Financial Intelligence',
          style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
        ),
      ),
      body: reportAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (report) {
          final filteredInsights = _filterInsights(report.insights);

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(financialHealthProvider);
              ref.invalidate(monthlyCashflowProvider);
              ref.invalidate(weekdayVelocityProvider);
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
              children: [
                // 1. Financial Health Score Gauge & 4 Pillars
                _HealthScoreCard(
                  report: report,
                  currencySymbol: currencySymbol,
                ),
                const SizedBox(height: 16),

                // 2. 50/30/20 Capital Allocation Matrix & Benchmark Bar Chart
                _AllocationMatrixCard(
                  report: report,
                  currencySymbol: currencySymbol,
                ),
                const SizedBox(height: 16),

                // 3. 6-Month Cashflow & Retention Trajectory
                _ChartSectionCard(
                  title: '6-Month Cashflow & Retention',
                  subtitle:
                      'Compare monthly inflow, living consumption burn, and capital saved or invested.',
                  icon: Icons.stacked_bar_chart_rounded,
                  child: const CashflowComparisonChart(wrapInCard: false),
                ),
                const SizedBox(height: 16),

                // 4. Weekly Behavioral Spend Velocity
                _ChartSectionCard(
                  title: 'Day-of-Week Velocity',
                  subtitle:
                      'Identify which days trigger higher discretionary spend across the period.',
                  icon: Icons.calendar_view_week_rounded,
                  child: const WeekdayVelocityChart(
                    transactionType: 'expense',
                    wrapInCard: false,
                  ),
                ),
                const SizedBox(height: 20),

                // 5. Rule-Based Observations Header & Filter
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Observations & Alerts',
                      style: GoogleFonts.outfit(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${filteredInsights.length} items',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _FilterPill(
                        label: 'All (${report.insights.length})',
                        selected: _insightFilter == 'all',
                        onTap: () => setState(() => _insightFilter = 'all'),
                      ),
                      const SizedBox(width: 8),
                      _FilterPill(
                        label: 'Alerts',
                        selected: _insightFilter == 'alerts',
                        onTap: () => setState(() => _insightFilter = 'alerts'),
                      ),
                      const SizedBox(width: 8),
                      _FilterPill(
                        label: 'Patterns & Wealth',
                        selected: _insightFilter == 'wealth',
                        onTap: () => setState(() => _insightFilter = 'wealth'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                if (filteredInsights.isEmpty)
                  GlassContainer(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 40,
                          color: AppTheme.incomeGreen.withAlpha(180),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          report.insights.isEmpty
                              ? 'Add transactions this month to unlock personalized alerts.'
                              : 'No alerts in this filter category.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ...filteredInsights
                      .map((insight) => _InsightCard(insight: insight)),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Insight> _filterInsights(List<Insight> list) {
    if (_insightFilter == 'alerts') {
      return list
          .where(
            (i) =>
                i.severity == InsightSeverity.warning ||
                i.severity == InsightSeverity.critical,
          )
          .toList();
    }
    if (_insightFilter == 'wealth') {
      return list
          .where(
            (i) =>
                i.type == InsightType.goalProgress ||
                i.type == InsightType.monthOverMonth ||
                i.type == InsightType.categoryDominance ||
                i.type == InsightType.weekendSpending,
          )
          .toList();
    }
    return list;
  }
}

class _HealthScoreCard extends StatelessWidget {
  final FinancialHealthReport report;
  final String currencySymbol;

  const _HealthScoreCard({
    required this.report,
    required this.currencySymbol,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final score = report.overallScore;
    final scoreColor = score >= 80
        ? AppTheme.incomeGreen
        : score >= 60
            ? AppTheme.chakraBlue
            : score >= 45
                ? AppTheme.warningAmber
                : AppTheme.expenseRed;

    final trackColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    final mom = report.momDeltaPct;
    final momText = mom == null
        ? null
        : '${mom >= 0 ? '+' : ''}${mom.toStringAsFixed(0)}% MoM spend';

    return GlassContainer(
      padding: const EdgeInsets.all(18),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Radial Gauge Ring
              SizedBox(
                width: 96,
                height: 96,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        startDegreeOffset: -90,
                        sectionsSpace: 0,
                        centerSpaceRadius: 34,
                        sections: [
                          PieChartSectionData(
                            value: score.toDouble().clamp(0.0, 100.0),
                            color: scoreColor,
                            radius: 10,
                            showTitle: false,
                          ),
                          PieChartSectionData(
                            value: (100 - score).toDouble().clamp(0.0, 100.0),
                            color: trackColor,
                            radius: 10,
                            showTitle: false,
                          ),
                        ],
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$score',
                          style: GoogleFonts.outfit(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            height: 1.0,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        Text(
                          '/100',
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w500,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: scoreColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        report.tierLabel,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: scoreColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Financial Health Score',
                      style: GoogleFonts.outfit(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      report.summary,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(
            height: 1,
            color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
          ),
          const SizedBox(height: 14),

          // 4 Weighted Pillars Grid
          Row(
            children: [
              Expanded(
                child: _PillarMeter(
                  label: 'Wealth Velocity',
                  score: report.subScores.wealthVelocity,
                  maxScore: 35,
                  color: AppTheme.incomeGreen,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _PillarMeter(
                  label: 'Budget Control',
                  score: report.subScores.budgetControl,
                  maxScore: 25,
                  color: AppTheme.chakraBlue,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _PillarMeter(
                  label: 'MoM Momentum',
                  score: report.subScores.momentum,
                  maxScore: 20,
                  color: AppTheme.rinneganPurple,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _PillarMeter(
                  label: 'Runway Cushion',
                  score: report.subScores.runway,
                  maxScore: 20,
                  color: AppTheme.warningAmber,
                ),
              ),
            ],
          ),

          if (momText != null || report.monthCapitalAllocated > 0) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (momText != null)
                  _MiniBadge(
                    text: momText,
                    color: (report.momDeltaPct ?? 0) <= 0
                        ? AppTheme.incomeGreen
                        : AppTheme.expenseRed,
                  ),
                if (report.monthCapitalAllocated > 0)
                  _MiniBadge(
                    text:
                        '${Formatters.compactCurrency(report.monthCapitalAllocated, symbol: currencySymbol)} invested/saved',
                    color: AppTheme.chakraBlue,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PillarMeter extends StatelessWidget {
  final String label;
  final int score;
  final int maxScore;
  final Color color;

  const _PillarMeter({
    required this.label,
    required this.score,
    required this.maxScore,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = maxScore > 0 ? (score / maxScore).clamp(0.0, 1.0) : 0.0;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Text(
              '$score/$maxScore',
              style: GoogleFonts.outfit(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 5,
            backgroundColor: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ],
    );
  }
}

class _AllocationMatrixCard extends StatelessWidget {
  final FinancialHealthReport report;
  final String currencySymbol;

  const _AllocationMatrixCard({
    required this.report,
    required this.currencySymbol,
  });

  @override
  Widget build(BuildContext context) {
    final alloc = report.allocation;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final maxPct = math.max(
      60.0,
      math.max(alloc.needsPct, math.max(alloc.wantsPct, alloc.wealthPct)),
    );

    return GlassContainer(
      padding: const EdgeInsets.all(18),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.donut_small_rounded, size: 18, color: colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '50 / 30 / 20 Allocation Benchmark',
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Actual monthly cash allocation compared against the 50% Needs, 30% Wants & 20% Wealth benchmark.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),

          if (!alloc.hasData)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                alloc.verdict,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else ...[
            // Stacked proportional ribbon
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    if (alloc.needsPct > 0)
                      Expanded(
                        flex: math.max(1, alloc.needsPct.round()),
                        child: Container(color: AppTheme.chakraBlue),
                      ),
                    if (alloc.wantsPct > 0)
                      Expanded(
                        flex: math.max(1, alloc.wantsPct.round()),
                        child: Container(color: AppTheme.warningAmber),
                      ),
                    if (alloc.wealthPct > 0)
                      Expanded(
                        flex: math.max(1, alloc.wealthPct.round()),
                        child: Container(color: AppTheme.incomeGreen),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Legend items
            Row(
              children: [
                Expanded(
                  child: _AllocStat(
                    label: 'Needs (${alloc.needsPct.round()}%)',
                    amount: Formatters.compactCurrency(
                      alloc.needsAmount,
                      symbol: currencySymbol,
                    ),
                    color: AppTheme.chakraBlue,
                  ),
                ),
                Expanded(
                  child: _AllocStat(
                    label: 'Wants (${alloc.wantsPct.round()}%)',
                    amount: Formatters.compactCurrency(
                      alloc.wantsAmount,
                      symbol: currencySymbol,
                    ),
                    color: AppTheme.warningAmber,
                  ),
                ),
                Expanded(
                  child: _AllocStat(
                    label: 'Wealth (${alloc.wealthPct.round()}%)',
                    amount: Formatters.compactCurrency(
                      alloc.wealthAmount,
                      symbol: currencySymbol,
                    ),
                    color: AppTheme.incomeGreen,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Actual vs Target Grouped BarChart
            SizedBox(
              height: 175,
              child: BarChart(
                BarChartData(
                  maxY: (maxPct * 1.15).ceilToDouble(),
                  minY: 0,
                  alignment: BarChartAlignment.spaceAround,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: 25,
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
                        reservedSize: 34,
                        interval: 25,
                        getTitlesWidget: (v, _) => Text(
                          '${v.toInt()}%',
                          style: theme.textTheme.bodySmall?.copyWith(fontSize: 10),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 24,
                        getTitlesWidget: (v, _) {
                          const labels = ['Needs', 'Wants', 'Wealth'];
                          final idx = v.toInt();
                          if (idx < 0 || idx >= labels.length) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              labels[idx],
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurface,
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
                      getTooltipItem: (group, idx, rod, rodIdx) {
                        final label = rodIdx == 0 ? 'Actual' : 'Target';
                        return BarTooltipItem(
                          '$label: ${rod.toY.toStringAsFixed(0)}%',
                          GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        );
                      },
                    ),
                  ),
                  barGroups: [
                    _pairGroup(
                      0,
                      alloc.needsPct,
                      50,
                      AppTheme.chakraBlue,
                      isDark,
                    ),
                    _pairGroup(
                      1,
                      alloc.wantsPct,
                      30,
                      AppTheme.warningAmber,
                      isDark,
                    ),
                    _pairGroup(
                      2,
                      alloc.wealthPct,
                      20,
                      AppTheme.incomeGreen,
                      isDark,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 14,
              runSpacing: 4,
              children: [
                _LegendDot(color: colorScheme.primary, text: 'Solid = Actual'),
                _LegendDot(
                  color: colorScheme.onSurfaceVariant.withAlpha(110),
                  text: 'Muted = Target (50/30/20)',
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withAlpha(55),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: colorScheme.outlineVariant.withAlpha(55),
                ),
              ),
              child: Text(
                alloc.verdict,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  BarChartGroupData _pairGroup(
    int x,
    double actual,
    double target,
    Color color,
    bool isDark,
  ) {
    return BarChartGroupData(
      x: x,
      barsSpace: 5,
      barRods: [
        BarChartRodData(
          toY: actual,
          color: color,
          width: 18,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
        ),
        BarChartRodData(
          toY: target,
          color: isDark
              ? Colors.white.withValues(alpha: 0.22)
              : Colors.black.withValues(alpha: 0.16),
          width: 14,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
        ),
      ],
    );
  }
}

class _ChartSectionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Widget child;

  const _ChartSectionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _AllocStat extends StatelessWidget {
  final String label;
  final String amount;
  final Color color;

  const _AllocStat({
    required this.label,
    required this.amount,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Padding(
          padding: const EdgeInsets.only(left: 13),
          child: Text(
            amount,
            style: GoogleFonts.outfit(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String text;

  const _LegendDot({required this.color, required this.text});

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
        const SizedBox(width: 5),
        Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10.5),
        ),
      ],
    );
  }
}

class _MiniBadge extends StatelessWidget {
  final String text;
  final Color color;

  const _MiniBadge({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      labelStyle: GoogleFonts.inter(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        color: selected ? colorScheme.onPrimary : colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _InsightCard extends ConsumerWidget {
  final Insight insight;

  const _InsightCard({required this.insight});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final color = _getSeverityColor(insight.severity);
    final icon = _getTypeIcon(insight.type);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: color.withAlpha(30),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        insight.title,
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        _getSeverityLabel(insight.severity),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              insight.description,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (insight.tip != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withAlpha(50),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: colorScheme.outlineVariant.withAlpha(50),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.lightbulb_outline,
                      size: 16,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        insight.tip!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontStyle: FontStyle.italic,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (insight.actionText != null) ...[
              const SizedBox(height: 12),
              TextButton(
                onPressed: () {
                  if (insight.type == InsightType.spendingSpike ||
                      insight.type == InsightType.categoryDominance ||
                      insight.type == InsightType.weekendSpending ||
                      insight.type == InsightType.monthOverMonth) {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const AllTransactionsScreen(),
                      ),
                    );
                  } else if (insight.type == InsightType.budgetOverrun ||
                      insight.type == InsightType.forecastWarning) {
                    Navigator.of(context).pop();
                  }
                },
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(insight.actionText!),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Color _getSeverityColor(InsightSeverity severity) {
    switch (severity) {
      case InsightSeverity.info:
        return AppTheme.categoryColors[0];
      case InsightSeverity.warning:
        return AppTheme.warning;
      case InsightSeverity.critical:
        return AppTheme.danger;
    }
  }

  String _getSeverityLabel(InsightSeverity severity) {
    switch (severity) {
      case InsightSeverity.info:
        return 'Insight';
      case InsightSeverity.warning:
        return 'Attention';
      case InsightSeverity.critical:
        return 'Action Required';
    }
  }

  IconData _getTypeIcon(InsightType type) {
    switch (type) {
      case InsightType.spendingSpike:
        return Icons.trending_up;
      case InsightType.budgetOverrun:
        return Icons.warning_amber;
      case InsightType.categoryDominance:
        return Icons.pie_chart;
      case InsightType.monthOverMonth:
        return Icons.compare_arrows;
      case InsightType.weekendSpending:
        return Icons.weekend;
      case InsightType.goalProgress:
        return Icons.flag;
      case InsightType.forecastWarning:
        return Icons.timeline;
    }
  }
}
