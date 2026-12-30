import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/providers/app_state_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../providers/dashboard_providers.dart';
import 'chart_drilldown_sheet.dart';

/// Category pie chart showing spending or income breakdown with interactive
/// donut center telemetry, concentration summary, and tap-to-drill-down.
class CategoryPieChart extends ConsumerStatefulWidget {
  final String transactionType;
  final bool wrapInCard;

  const CategoryPieChart({
    super.key,
    this.transactionType = 'expense',
    this.wrapInCard = false,
  });

  @override
  ConsumerState<CategoryPieChart> createState() => _CategoryPieChartState();
}

class _CategoryPieChartState extends ConsumerState<CategoryPieChart> {
  int _touchedIndex = -1;

  @override
  Widget build(BuildContext context) {
    final statsAsync = ref.watch(dashboardStatsProvider);
    final currencySymbol = ref.watch(currencyProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return statsAsync.when(
      loading: () => const SizedBox(height: 200),
      error: (error, stack) => const SizedBox(),
      data: (stats) {
        final data = widget.transactionType == 'expense'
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
                  Icons.pie_chart_outline,
                  size: 48,
                  color: colorScheme.onSurfaceVariant.withAlpha(100),
                ),
                const SizedBox(height: 12),
                Text(
                  widget.transactionType == 'expense'
                      ? 'No expenses yet'
                      : 'No income yet',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.transactionType == 'expense'
                      ? 'Add your first expense to see the breakdown'
                      : 'Add your first income to see the breakdown',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          );
          if (widget.wrapInCard) {
            return Card(child: emptyView);
          }
          return emptyView;
        }

        final sorted = data.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final total = sorted.fold<double>(0, (sum, e) => sum + e.value);
        final range = ref.read(dateRangeProvider);

        // Group entries beyond top 5 into 'Other' for slice clarity while
        // preserving exact drill-down on the top 5 categories.
        final List<({String name, double value, bool isOtherRollup})> displaySlices = [];
        for (int i = 0; i < sorted.length && i < 5; i++) {
          displaySlices.add((
            name: sorted[i].key,
            value: sorted[i].value,
            isOtherRollup: false,
          ));
        }
        if (sorted.length > 5) {
          final restTotal = sorted.skip(5).fold<double>(0, (s, e) => s + e.value);
          if (restTotal > 0) {
            displaySlices.add((
              name: 'Other (${sorted.length - 5})',
              value: restTotal,
              isOtherRollup: true,
            ));
          }
        }

        final safeTouchedIndex =
            (_touchedIndex >= 0 && _touchedIndex < displaySlices.length)
                ? _touchedIndex
                : -1;
        final activeSlice =
            safeTouchedIndex >= 0 ? displaySlices[safeTouchedIndex] : null;
        final topPct = total > 0 ? (sorted.first.value / total * 100) : 0.0;
        final topTwoTotal = sorted.take(2).fold<double>(0, (s, e) => s + e.value);
        final topTwoPct = total > 0 ? (topTwoTotal / total * 100) : 0.0;

        final chartContent = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Analytical concentration summary pill
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _PieSummaryPill(
                  label: 'Leader',
                  value: '${sorted.first.key} (${topPct.toStringAsFixed(0)}%)',
                  color: AppTheme.categoryColors[0],
                ),
                if (sorted.length >= 2)
                  _PieSummaryPill(
                    label: 'Top 2 Share',
                    value: '${topTwoPct.toStringAsFixed(0)}%',
                    color: topTwoPct >= 75
                        ? AppTheme.warningAmber
                        : colorScheme.primary,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 204,
              child: Row(
                children: [
                  // Donut Chart with interactive center telemetry
                  Expanded(
                    flex: 5,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        PieChart(
                          PieChartData(
                            sections: _buildSections(displaySlices, total, safeTouchedIndex),
                            sectionsSpace: 2,
                            centerSpaceRadius: 42,
                            startDegreeOffset: -90,
                            pieTouchData: PieTouchData(
                              touchCallback: (event, response) {
                                final sectionIndex =
                                    response?.touchedSection?.touchedSectionIndex ?? -1;
                                if (event is FlTapUpEvent &&
                                    sectionIndex >= 0 &&
                                    sectionIndex < displaySlices.length) {
                                  final slice = displaySlices[sectionIndex];
                                  final color = AppTheme.categoryColors[
                                      sectionIndex % AppTheme.categoryColors.length];
                                  showChartDrillDown(
                                    context,
                                    params: DrillDownParams(
                                      categoryName: slice.isOtherRollup ? null : slice.name,
                                      start: range.start,
                                      end: range.end,
                                      transactionType: widget.transactionType,
                                    ),
                                    title: slice.isOtherRollup
                                        ? 'All ${widget.transactionType == 'expense' ? 'Expenses' : 'Income'}'
                                        : slice.name,
                                    color: color,
                                  );
                                }
                                if (mounted) {
                                  setState(() {
                                    _touchedIndex = sectionIndex;
                                  });
                                }
                              },
                            ),
                          ),
                        ),
                        IgnorePointer(
                          child: SizedBox(
                            width: 76,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  activeSlice != null
                                      ? activeSlice.name
                                      : (widget.transactionType == 'expense'
                                          ? 'Spent'
                                          : 'Inflow'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.inter(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w500,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    Formatters.compactCurrency(
                                      activeSlice?.value ?? total,
                                      symbol: currencySymbol,
                                    ),
                                    style: GoogleFonts.outfit(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                                Text(
                                  activeSlice != null
                                      ? '${total > 0 ? (activeSlice.value / total * 100).toStringAsFixed(0) : 0}% share'
                                      : '${sorted.length} ${sorted.length == 1 ? 'cat' : 'cats'}',
                                  style: GoogleFonts.inter(
                                    fontSize: 9.5,
                                    color: colorScheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Legend with amounts & % shares
                  Expanded(
                    flex: 6,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: displaySlices.asMap().entries.map((e) {
                        final index = e.key;
                        final slice = e.value;
                        final percentage = total > 0 ? (slice.value / total * 100) : 0.0;
                        final color = slice.isOtherRollup
                            ? (isDark ? Colors.white54 : Colors.black45)
                            : AppTheme.categoryColors[index % AppTheme.categoryColors.length];
                        final isHighlighted = index == safeTouchedIndex;
                        return InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => showChartDrillDown(
                            context,
                            params: DrillDownParams(
                              categoryName: slice.isOtherRollup ? null : slice.name,
                              start: range.start,
                              end: range.end,
                              transactionType: widget.transactionType,
                            ),
                            title: slice.isOtherRollup
                                ? 'All Categories'
                                : slice.name,
                            color: color,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: isHighlighted
                                  ? color.withValues(alpha: 0.14)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: color,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    slice.name,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontWeight: isHighlighted
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${Formatters.compactCurrency(slice.value, symbol: currencySymbol)} · ${percentage.toStringAsFixed(0)}%',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ),
            ),
            // Tap hint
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
                      'Tap a slice or row to inspect transactions',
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

  List<PieChartSectionData> _buildSections(
    List<({String name, double value, bool isOtherRollup})> slices,
    double total,
    int touchedIdx,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return slices.asMap().entries.map((e) {
      final index = e.key;
      final slice = e.value;
      final percentage = total > 0 ? slice.value / total * 100 : 0.0;
      final isTouched = index == touchedIdx;
      final color = slice.isOtherRollup
          ? (isDark ? Colors.white54 : Colors.black45)
          : AppTheme.categoryColors[index % AppTheme.categoryColors.length];

      return PieChartSectionData(
        color: color,
        value: slice.value,
        title: percentage >= 12 ? '${percentage.toStringAsFixed(0)}%' : '',
        radius: isTouched ? 46 : 38,
        titleStyle: GoogleFonts.inter(
          fontSize: isTouched ? 12 : 10.5,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      );
    }).toList();
  }
}

class _PieSummaryPill extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _PieSummaryPill({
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
