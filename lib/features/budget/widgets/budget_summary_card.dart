import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/providers/app_state_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/presentation/glass_widgets.dart';
import '../../../core/utils/formatters.dart';
import '../providers/budget_provider.dart';

/// Summary card showing total budget overview and month-pace burn indicator
class BudgetSummaryCard extends ConsumerWidget {
  final BudgetStats stats;

  const BudgetSummaryCard({super.key, required this.stats});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final currencySymbol = ref.watch(currencyProvider);

    final statusColor = _getStatusColor();
    final statusLabel = _getStatusLabel();
    final isCurrentMonth = stats.periodLabel == 'This Month';
    final daysElapsed = Formatters.daysElapsedInMonth();
    final totalDays = Formatters.daysInCurrentMonth();
    final expectedPct =
        totalDays > 0 ? (daysElapsed / totalDays * 100).clamp(0.0, 100.0) : 0.0;
    final paceDiff = stats.percentUsed - expectedPct;

    return GlassContainer(
      padding: const EdgeInsets.all(20),
      borderRadius: 24,
      child: Column(
        children: [
          // Main stats row
          Row(
            children: [
              // Status icon
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: statusColor.withValues(alpha: 0.5),
                    width: 1.5,
                  ),
                ),
                child: Icon(
                  stats.isOverBudget
                      ? Icons.warning_rounded
                      : Icons.account_balance_wallet,
                  color: statusColor,
                  size: 28,
                ),
              ),
              const SizedBox(width: 16),
              // Budget info
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            statusLabel,
                            style: GoogleFonts.outfit(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: statusColor,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isCurrentMonth)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: (paceDiff > 10
                                      ? AppTheme.warningAmber
                                      : AppTheme.incomeGreen)
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              paceDiff > 10
                                  ? '+${paceDiff.round()}% fast'
                                  : 'On pace',
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: paceDiff > 10
                                    ? AppTheme.warningAmber
                                    : AppTheme.incomeGreen,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${Formatters.currency(stats.totalSpent, symbol: currencySymbol)} / ${Formatters.currency(stats.totalBudget, symbol: currencySymbol)}',
                        style: GoogleFonts.outfit(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: theme.textTheme.bodyLarge?.color,
                        ),
                      ),
                    ),
                    if (stats.totalRollover != 0) ...[
                      const SizedBox(height: 3),
                      Text(
                        stats.totalRollover > 0
                            ? 'Includes +${Formatters.currency(stats.totalRollover, symbol: currencySymbol)} carried forward'
                            : 'Includes -${Formatters.currency(stats.totalRollover.abs(), symbol: currencySymbol)} carried deficit',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: stats.totalRollover > 0
                              ? AppTheme.incomeGreen
                              : AppTheme.expenseRed,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),

          // Progress bar with optional month-elapsed pace marker
          LayoutBuilder(
            builder: (context, constraints) {
              final markerX =
                  (constraints.maxWidth * (expectedPct / 100)).clamp(
                4.0,
                constraints.maxWidth - 4.0,
              );
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: (stats.percentUsed / 100).clamp(0.0, 1.0),
                      backgroundColor: theme.brightness == Brightness.dark
                          ? Colors.white.withValues(alpha: 0.1)
                          : Colors.black.withValues(alpha: 0.05),
                      valueColor: AlwaysStoppedAnimation(statusColor),
                      minHeight: 12,
                    ),
                  ),
                  if (isCurrentMonth)
                    Positioned(
                      left: markerX - 1,
                      top: -2,
                      bottom: -2,
                      child: Container(
                        width: 2.5,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          if (isCurrentMonth) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    '${stats.percentUsed.round()}% budget used',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 10.5,
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Month elapsed: ${expectedPct.round()}%',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 10.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 20),

          // Stats row
          Row(
            children: [
              Expanded(
                child: _StatItem(
                  label: 'Remaining',
                  value: Formatters.currency(
                    stats.totalRemaining.clamp(0, double.infinity),
                    symbol: currencySymbol,
                  ),
                  color: stats.isOverBudget
                      ? AppTheme.expenseRed
                      : AppTheme.incomeGreen,
                ),
              ),
              Container(
                width: 1,
                height: 40,
                color: theme.dividerColor.withValues(alpha: 0.2),
              ),
              Expanded(
                child: _StatItem(
                  label: 'Daily Limit',
                  value: Formatters.currency(
                    stats.dailyAllowance.clamp(0, double.infinity),
                    symbol: currencySymbol,
                  ),
                  color: stats.dailyAllowance < 0 ? AppTheme.expenseRed : null,
                ),
              ),
              Container(
                width: 1,
                height: 40,
                color: theme.dividerColor.withValues(alpha: 0.2),
              ),
              Expanded(
                child: _StatItem(
                  label: 'Days Left',
                  value: '${stats.daysRemaining}',
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Color _getStatusColor() {
    if (stats.isOverBudget) return AppTheme.danger;
    if (stats.percentUsed >= 80) return AppTheme.caution;
    return AppTheme.safe;
  }

  String _getStatusLabel() {
    if (stats.isOverBudget) return 'Over Budget!';
    if (stats.percentUsed >= 90) return 'Almost at limit';
    if (stats.percentUsed >= 80) return 'Approaching limit';
    if (stats.percentUsed >= 50) return 'On track';
    return 'Under budget';
  }
}

class _StatItem extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _StatItem({required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: color,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}
