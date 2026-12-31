import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/database/database.dart';
import '../../../core/presentation/glass_widgets.dart';
import '../../../core/providers/app_state_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../dashboard/providers/dashboard_providers.dart';
import '../../dashboard/widgets/chart_drilldown_sheet.dart';
import '../providers/net_worth_providers.dart';

enum _NetWorthChartMode { trajectory, allocation, cashflow }

enum _TrajectoryWindow { sixMonths, oneYear, all }

enum _AllocationSubView { assetMix, solvency }

/// Interactive chart suite for NetWorthScreen:
/// 1. Trajectory (`6M | 1Y | ALL`) anchored to current total net worth.
/// 2. Asset Mix & Solvency donut with slice telemetry.
/// 3. Monthly Income vs Expenses cashflow bars & surplus rate.
class NetWorthAnalyticsCard extends ConsumerStatefulWidget {
  final NetWorthData data;
  final List<MonthlyNetWorth> months;
  final List<Asset> assets;

  const NetWorthAnalyticsCard({
    super.key,
    required this.data,
    required this.months,
    required this.assets,
  });

  @override
  ConsumerState<NetWorthAnalyticsCard> createState() =>
      _NetWorthAnalyticsCardState();
}

class _NetWorthAnalyticsCardState extends ConsumerState<NetWorthAnalyticsCard> {
  _NetWorthChartMode _mode = _NetWorthChartMode.trajectory;
  _TrajectoryWindow _window = _TrajectoryWindow.sixMonths;
  _AllocationSubView _allocSubView = _AllocationSubView.assetMix;
  int _touchedSliceIndex = -1;

  @override
  Widget build(BuildContext context) {
    final currencySymbol = ref.watch(currencyProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return GlassContainer(
      padding: const EdgeInsets.all(18),
      borderRadius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header + mode pills
          Text(
            'Wealth & Cashflow Analytics',
            style: GoogleFonts.outfit(
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            _subtitleFor(_mode),
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),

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
              children: [
                Expanded(
                  child: _SectionTabPill(
                    icon: Icons.show_chart_rounded,
                    label: 'Trajectory',
                    selected: _mode == _NetWorthChartMode.trajectory,
                    onTap: () =>
                        setState(() => _mode = _NetWorthChartMode.trajectory),
                  ),
                ),
                Expanded(
                  child: _SectionTabPill(
                    icon: Icons.pie_chart_rounded,
                    label: 'Asset Mix',
                    selected: _mode == _NetWorthChartMode.allocation,
                    onTap: () => setState(() {
                      _mode = _NetWorthChartMode.allocation;
                      _touchedSliceIndex = -1;
                    }),
                  ),
                ),
                Expanded(
                  child: _SectionTabPill(
                    icon: Icons.bar_chart_rounded,
                    label: 'Cashflow',
                    selected: _mode == _NetWorthChartMode.cashflow,
                    onTap: () =>
                        setState(() => _mode = _NetWorthChartMode.cashflow),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          if (_mode == _NetWorthChartMode.trajectory)
            _buildTrajectoryView(context, currencySymbol)
          else if (_mode == _NetWorthChartMode.allocation)
            _buildAllocationView(context, currencySymbol)
          else
            _buildCashflowView(context, currencySymbol),
        ],
      ),
    );
  }

  String _subtitleFor(_NetWorthChartMode mode) {
    switch (mode) {
      case _NetWorthChartMode.trajectory:
        return 'Cumulative net worth progression anchored to holdings';
      case _NetWorthChartMode.allocation:
        return 'Asset class distribution and debt-to-equity solvency';
      case _NetWorthChartMode.cashflow:
        return 'Monthly inflow vs outflow and retained surplus';
    }
  }

  List<({DateTime month, double income, double expenses, double net, double netWorth})>
      _computeAnchoredTrajectory() {
    final months = widget.months;
    if (months.isEmpty) {
      final now = DateTime.now();
      return [
        (
          month: DateTime(now.year, now.month, 1),
          income: widget.data.totalIncome,
          expenses: widget.data.totalExpenses,
          net: widget.data.totalIncome - widget.data.totalExpenses,
          netWorth: widget.data.netWorth,
        ),
      ];
    }

    // Back-propagate from current consolidated NetWorthData.netWorth so the
    // chart terminus matches the Hero Net Worth value accurately.
    final values = List<double>.filled(months.length, 0);
    values[months.length - 1] = widget.data.netWorth;
    for (int i = months.length - 1; i > 0; i--) {
      values[i - 1] = values[i] - months[i].net;
    }

    final all = List.generate(
      months.length,
      (i) => (
        month: months[i].month,
        income: months[i].income,
        expenses: months[i].expenses,
        net: months[i].net,
        netWorth: values[i],
      ),
    );

    switch (_window) {
      case _TrajectoryWindow.sixMonths:
        return all.length > 6 ? all.sublist(all.length - 6) : all;
      case _TrajectoryWindow.oneYear:
        return all.length > 12 ? all.sublist(all.length - 12) : all;
      case _TrajectoryWindow.all:
        return all;
    }
  }

  Widget _buildTrajectoryView(BuildContext context, String currencySymbol) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final hasAnyData = widget.months.isNotEmpty ||
        widget.assets.isNotEmpty ||
        widget.data.netWorth != 0;

    if (!hasAnyData) {
      return _EmptyChartState(
        icon: Icons.show_chart_rounded,
        title: 'No trajectory data yet',
        subtitle:
            'Add assets, liabilities, or transactions to track your net worth curve.',
      );
    }

    final points = _computeAnchoredTrajectory();
    final spots = points
        .asMap()
        .entries
        .map((e) => FlSpot(e.key.toDouble(), e.value.netWorth))
        .toList();

    final startVal = points.first.netWorth;
    final endVal = points.last.netWorth;
    final periodDelta = endVal - startVal;
    final avgNetPerMonth = points.isNotEmpty
        ? points.fold<double>(0, (s, p) => s + p.net) / points.length
        : 0.0;
    final peakVal = points.map((p) => p.netWorth).reduce(math.max);

    final minYRaw = spots.map((s) => s.y).reduce(math.min);
    final maxYRaw = spots.map((s) => s.y).reduce(math.max);
    final spanY = (maxYRaw - minYRaw).abs();
    final padY = spanY > 0
        ? spanY * 0.16
        : (maxYRaw.abs() > 0 ? maxYRaw.abs() * 0.2 : 100.0);
    final minY = minYRaw - padY;
    final maxY = maxYRaw + padY;
    final crossesZero = minY < 0 && maxY > 0;
    final gridInterval = (maxY - minY) > 0 ? (maxY - minY) / 4 : 100.0;
    final lineColor =
        endVal >= 0 ? AppTheme.incomeGreen : AppTheme.expenseRed;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // KPI Telemetry + Window Selector
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _MetricChip(
                  label: 'Delta',
                  value:
                      '${periodDelta >= 0 ? '+' : '-'}${Formatters.compactCurrency(periodDelta.abs(), symbol: currencySymbol)}',
                  color: periodDelta >= 0
                      ? AppTheme.incomeGreen
                      : AppTheme.expenseRed,
                ),
                _MetricChip(
                  label: 'Avg Net/Mo',
                  value:
                      '${avgNetPerMonth >= 0 ? '+' : '-'}${Formatters.compactCurrency(avgNetPerMonth.abs(), symbol: currencySymbol)}',
                  color: avgNetPerMonth >= 0
                      ? AppTheme.chakraBlue
                      : AppTheme.warningAmber,
                ),
                _MetricChip(
                  label: 'Peak',
                  value: Formatters.compactCurrency(
                    peakVal,
                    symbol: currencySymbol,
                  ),
                  color: colorScheme.primary,
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SmallWindowChip(
                  label: '6M',
                  selected: _window == _TrajectoryWindow.sixMonths,
                  onTap: () =>
                      setState(() => _window = _TrajectoryWindow.sixMonths),
                ),
                const SizedBox(width: 4),
                _SmallWindowChip(
                  label: '1Y',
                  selected: _window == _TrajectoryWindow.oneYear,
                  onTap: () =>
                      setState(() => _window = _TrajectoryWindow.oneYear),
                ),
                const SizedBox(width: 4),
                _SmallWindowChip(
                  label: 'ALL',
                  selected: _window == _TrajectoryWindow.all,
                  onTap: () => setState(() => _window = _TrajectoryWindow.all),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),

        SizedBox(
          height: 225,
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: math.max(1, points.length - 1).toDouble(),
              minY: minY,
              maxY: maxY,
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                horizontalInterval: gridInterval,
                getDrawingHorizontalLine: (_) => FlLine(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.06),
                  strokeWidth: 1,
                ),
              ),
              extraLinesData: crossesZero
                  ? ExtraLinesData(
                      horizontalLines: [
                        HorizontalLine(
                          y: 0,
                          color: colorScheme.onSurfaceVariant.withAlpha(140),
                          strokeWidth: 1.2,
                          dashArray: [5, 4],
                        ),
                      ],
                    )
                  : null,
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
                    getTitlesWidget: (value, meta) => Padding(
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
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 28,
                    interval: _bottomInterval(points.length),
                    getTitlesWidget: (value, meta) {
                      final idx = value.toInt();
                      if (idx < 0 || idx >= points.length) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _shortMonth(points[idx].month),
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: spots,
                  isCurved: true,
                  curveSmoothness: 0.28,
                  color: lineColor,
                  barWidth: 3,
                  isStrokeCapRound: true,
                  dotData: FlDotData(
                    show: points.length <= 14,
                    getDotPainter: (spot, percent, bar, index) =>
                        FlDotCirclePainter(
                      radius: 3.8,
                      color: lineColor,
                      strokeWidth: 2,
                      strokeColor: isDark
                          ? const Color(0xFF121216)
                          : Colors.white,
                    ),
                  ),
                  belowBarData: BarAreaData(
                    show: true,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        lineColor.withAlpha(72),
                        lineColor.withAlpha(0),
                      ],
                    ),
                  ),
                ),
              ],
              lineTouchData: LineTouchData(
                touchCallback: (event, response) {
                  if (event is FlTapUpEvent &&
                      response?.lineBarSpots != null &&
                      response!.lineBarSpots!.isNotEmpty) {
                    final idx = response.lineBarSpots!.first.x.toInt();
                    if (idx < 0 || idx >= points.length) return;
                    final pt = points[idx];
                    final type = pt.expenses > 0 ? 'expense' : 'income';
                    _openMonthDrillDown(
                      context,
                      pt.month,
                      transactionType: type,
                      accent: pt.net >= 0
                          ? AppTheme.incomeGreen
                          : AppTheme.expenseRed,
                    );
                  }
                },
                touchTooltipData: LineTouchTooltipData(
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  getTooltipColor: (_) => isDark
                      ? const Color(0xFF1E1E26)
                      : const Color(0xFF0F172A),
                  getTooltipItems: (touchedSpots) => touchedSpots.map((spot) {
                    final idx = spot.x.toInt();
                    if (idx < 0 || idx >= points.length) return null;
                    final pt = points[idx];
                    return LineTooltipItem(
                      '${_monthYear(pt.month)}\n'
                      '${Formatters.currency(pt.netWorth, symbol: currencySymbol)}\n'
                      'Monthly Net: ${pt.net >= 0 ? '+' : '-'}${Formatters.compactCurrency(pt.net.abs(), symbol: currencySymbol)}',
                      GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAllocationView(BuildContext context, String currencySymbol) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // Group non-liability assets by AssetType cleanly for Asset Mix.
    final Map<AssetType, double> byType = {};
    for (final a in widget.assets) {
      if (!a.isLiability && a.value > 0) {
        final t = AssetType.fromKey(a.type);
        byType[t] = (byType[t] ?? 0) + a.value;
      }
    }
    final sortedTypes = byType.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final totalPositiveAssets =
        sortedTypes.fold<double>(0, (s, e) => s + e.value);

    // Solvency data: Net Equity vs Liabilities
    final equity = math.max(0.0, widget.data.netWorth);
    final liabilities = math.max(0.0, widget.data.totalLiabilities);
    final grossAssetBase = widget.data.totalAssets > 0
        ? widget.data.totalAssets
        : (equity + liabilities);
    final debtRatio = grossAssetBase > 0
        ? (liabilities / grossAssetBase * 100).round()
        : 0;
    final solvencyTier = liabilities == 0
        ? 'Debt-Free'
        : debtRatio < 30
            ? 'Healthy'
            : debtRatio < 60
                ? 'Moderate'
                : 'Leveraged';

    final selectedAssetFilter = ref.watch(selectedAssetTypeProvider);
    final slices = <({
      String name,
      double value,
      Color color,
      AssetType? assetType,
    })>[];
    if (_allocSubView == _AllocationSubView.assetMix) {
      for (int i = 0; i < sortedTypes.length; i++) {
        slices.add((
          name: sortedTypes[i].key.label,
          value: sortedTypes[i].value,
          color: AppTheme.categoryColors[i % AppTheme.categoryColors.length],
          assetType: sortedTypes[i].key,
        ));
      }
    } else {
      if (equity > 0) {
        slices.add((
          name: 'Net Equity',
          value: equity,
          color: AppTheme.incomeGreen,
          assetType: null,
        ));
      }
      if (liabilities > 0) {
        slices.add((
          name: 'Liabilities',
          value: liabilities,
          color: AppTheme.expenseRed,
          assetType: null,
        ));
      }
    }

    final totalSliceVal = slices.fold<double>(0, (s, x) => s + x.value);
    final safeIdx =
        (_touchedSliceIndex >= 0 && _touchedSliceIndex < slices.length)
            ? _touchedSliceIndex
            : -1;
    final active = safeIdx >= 0 ? slices[safeIdx] : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Sub-view toggle + solvency status pill
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _SmallWindowChip(
              label: 'Asset Classes',
              selected: _allocSubView == _AllocationSubView.assetMix,
              onTap: () => setState(() {
                _allocSubView = _AllocationSubView.assetMix;
                _touchedSliceIndex = -1;
              }),
            ),
            _SmallWindowChip(
              label: 'Solvency Ratio',
              selected: _allocSubView == _AllocationSubView.solvency,
              onTap: () => setState(() {
                _allocSubView = _AllocationSubView.solvency;
                _touchedSliceIndex = -1;
              }),
            ),
            _MetricChip(
              label: 'Solvency',
              value: '$solvencyTier ($debtRatio% debt)',
              color: liabilities == 0 || debtRatio < 30
                  ? AppTheme.incomeGreen
                  : debtRatio < 60
                      ? AppTheme.warningAmber
                      : AppTheme.expenseRed,
            ),
          ],
        ),
        const SizedBox(height: 14),

        if (slices.isEmpty || totalSliceVal <= 0)
          _EmptyChartState(
            icon: Icons.pie_chart_outline_rounded,
            title: _allocSubView == _AllocationSubView.assetMix
                ? 'No asset holdings yet'
                : 'No equity or liabilities recorded',
            subtitle:
                'Tap "+" above to add savings, investments, property, gold, or loans.',
          )
        else
          SizedBox(
            height: 200,
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      PieChart(
                        PieChartData(
                          sections: List.generate(slices.length, (i) {
                            final slice = slices[i];
                            final pct = (slice.value / totalSliceVal) * 100;
                            final isTouched = i == safeIdx;
                            return PieChartSectionData(
                              value: slice.value,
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
                                final touched = response
                                        ?.touchedSection?.touchedSectionIndex ??
                                    -1;
                                setState(() {
                                  _touchedSliceIndex =
                                      _touchedSliceIndex == touched
                                          ? -1
                                          : touched;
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
                              active != null
                                  ? active.name
                                  : (_allocSubView == _AllocationSubView.assetMix
                                      ? 'Total Assets'
                                      : 'Debt Ratio'),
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
                                active != null
                                    ? Formatters.compactCurrency(
                                        active.value,
                                        symbol: currencySymbol,
                                      )
                                    : (_allocSubView ==
                                            _AllocationSubView.assetMix
                                        ? Formatters.compactCurrency(
                                            totalPositiveAssets,
                                            symbol: currencySymbol,
                                          )
                                        : '$debtRatio%'),
                                style: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            if (active != null)
                              Text(
                                '${(active.value / totalSliceVal * 100).toStringAsFixed(0)}%',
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
                Expanded(
                  flex: 6,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(slices.length, (i) {
                      final s = slices[i];
                      final pct = (s.value / totalSliceVal * 100);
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
                                  s.value,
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
        if (_allocSubView == _AllocationSubView.assetMix &&
            active?.assetType != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
              avatar: Icon(
                selectedAssetFilter == active!.assetType
                    ? Icons.filter_alt_off_outlined
                    : Icons.filter_list_rounded,
                size: 15,
                color: active.color,
              ),
              label: Text(
                selectedAssetFilter == active.assetType
                    ? 'Clear ${active.name} Filter'
                    : 'Filter ${active.name} Below',
              ),
              visualDensity: VisualDensity.compact,
              onPressed: () {
                ref.read(selectedAssetTypeProvider.notifier).state =
                    selectedAssetFilter == active.assetType
                        ? null
                        : active.assetType;
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCashflowView(BuildContext context, String currencySymbol) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    if (widget.months.isEmpty) {
      return const _EmptyChartState(
        icon: Icons.bar_chart_rounded,
        title: 'No monthly cashflow yet',
        subtitle:
            'Record income or expenses to compare monthly inflow vs outflow.',
      );
    }

    final recent = widget.months.length > 8
        ? widget.months.sublist(widget.months.length - 8)
        : widget.months;

    final surplusMonths = recent.where((m) => m.net >= 0).length;
    final bestMonth = recent.reduce((a, b) => a.net >= b.net ? a : b);
    final avgNet =
        recent.fold<double>(0, (s, m) => s + m.net) / recent.length;

    double maxVal = 0;
    for (final m in recent) {
      maxVal = math.max(maxVal, math.max(m.income, m.expenses));
    }
    final maxY = maxVal > 0 ? maxVal * 1.22 : 100.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _MetricChip(
              label: 'Surplus Months',
              value: '$surplusMonths / ${recent.length}',
              color: surplusMonths >= (recent.length / 2).ceil()
                  ? AppTheme.incomeGreen
                  : AppTheme.warningAmber,
            ),
            _MetricChip(
              label: 'Best Month',
              value:
                  '${_shortMonth(bestMonth.month)} (${bestMonth.net >= 0 ? '+' : '-'}${Formatters.compactCurrency(bestMonth.net.abs(), symbol: currencySymbol)})',
              color: AppTheme.incomeGreen,
            ),
            _MetricChip(
              label: 'Avg Net',
              value:
                  '${avgNet >= 0 ? '+' : '-'}${Formatters.compactCurrency(avgNet.abs(), symbol: currencySymbol)}',
              color: avgNet >= 0 ? AppTheme.chakraBlue : AppTheme.expenseRed,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _DotLegend(color: AppTheme.incomeGreen, label: 'Income'),
            const SizedBox(width: 14),
            _DotLegend(color: AppTheme.expenseRed, label: 'Expenses'),
          ],
        ),
        const SizedBox(height: 12),

        LayoutBuilder(
          builder: (context, constraints) {
            final chartWidth =
                math.max(constraints.maxWidth, recent.length * 58.0);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                height: 220,
                width: chartWidth,
                child: BarChart(
                  BarChartData(
                    alignment: BarChartAlignment.spaceAround,
                    maxY: maxY,
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      horizontalInterval: maxY / 4,
                      getDrawingHorizontalLine: (_) => FlLine(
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
                            if (value <= 0) return const SizedBox.shrink();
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
                          reservedSize: 28,
                          getTitlesWidget: (value, meta) {
                            final idx = value.toInt();
                            if (idx < 0 || idx >= recent.length) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                _shortMonth(recent[idx].month),
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  color: colorScheme.onSurfaceVariant,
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
                          final rodIdx = response.spot!.touchedRodDataIndex;
                          if (idx < 0 || idx >= recent.length) return;
                          final m = recent[idx];
                          final isIncomeRod = rodIdx == 0;
                          _openMonthDrillDown(
                            context,
                            m.month,
                            transactionType: isIncomeRod ? 'income' : 'expense',
                            accent: isIncomeRod
                                ? AppTheme.incomeGreen
                                : AppTheme.expenseRed,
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
                          final m = recent[groupIndex];
                          final netStr =
                              '${m.net >= 0 ? '+' : '-'}${Formatters.currency(m.net.abs(), symbol: currencySymbol)}';
                          return BarTooltipItem(
                            '${_monthYear(m.month)}\n'
                            'Income: ${Formatters.currency(m.income, symbol: currencySymbol)}\n'
                            'Expenses: ${Formatters.currency(m.expenses, symbol: currencySymbol)}\n'
                            'Net: $netStr',
                            GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          );
                        },
                      ),
                    ),
                    barGroups: List.generate(recent.length, (i) {
                      final m = recent[i];
                      return BarChartGroupData(
                        x: i,
                        barsSpace: 4,
                        barRods: [
                          BarChartRodData(
                            toY: m.income,
                            width: 11,
                            color: AppTheme.incomeGreen,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                          ),
                          BarChartRodData(
                            toY: m.expenses,
                            width: 11,
                            color: AppTheme.expenseRed,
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

  void _openMonthDrillDown(
    BuildContext context,
    DateTime month, {
    required String transactionType,
    required Color accent,
  }) {
    final monthStart = DateTime(month.year, month.month, 1);
    final monthEnd =
        DateTime(month.year, month.month + 1, 0, 23, 59, 59, 999);
    showChartDrillDown(
      context,
      params: DrillDownParams(
        start: monthStart,
        end: monthEnd,
        transactionType: transactionType,
        excludeNonConsumption: false,
      ),
      title:
          '${_monthYear(month)} · ${transactionType == 'income' ? 'Income' : 'Outflow'}',
      color: accent,
    );
  }

  double _bottomInterval(int count) {
    if (count <= 6) return 1;
    if (count <= 12) return 2;
    return (count / 6).ceilToDouble();
  }

  String _shortMonth(DateTime m) {
    const names = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return names[m.month - 1];
  }

  String _monthYear(DateTime m) {
    const names = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${names[m.month - 1]} ${m.year}';
  }
}

class _SectionTabPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SectionTabPill({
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
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: isDark ? 0.2 : 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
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
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmallWindowChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SmallWindowChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
        decoration: BoxDecoration(
          color: selected
              ? primary.withValues(alpha: 0.16)
              : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected
                ? primary.withValues(alpha: 0.6)
                : theme.dividerColor.withValues(alpha: 0.2),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? primary : theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MetricChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 10.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 11,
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

class _DotLegend extends StatelessWidget {
  final Color color;
  final String label;

  const _DotLegend({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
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

class _EmptyChartState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _EmptyChartState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Column(
        children: [
          Icon(
            icon,
            size: 40,
            color: colorScheme.onSurfaceVariant.withAlpha(110),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: GoogleFonts.outfit(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
