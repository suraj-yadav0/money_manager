import 'dart:ui';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/database/database.dart';
import '../../../core/presentation/swipe_action_row.dart';
import '../../../core/providers/app_state_provider.dart';
import '../../../core/providers/auth_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/icon_helper.dart';
import '../../accounts/providers/account_providers.dart';
import '../../budget/providers/budget_provider.dart';
import '../../goals/providers/goals_provider.dart';
import '../../insights/screens/insights_screen.dart';
import '../../insights/services/insights_engine.dart';
import '../../networth/providers/net_worth_providers.dart';
import '../../transactions/screens/add_transaction_screen.dart';
import '../../transactions/screens/all_transactions_screen.dart';
import '../../transactions/services/transaction_classifier.dart';
import '../providers/analytics_providers.dart';
import '../providers/dashboard_providers.dart';

/// Shows a modal bottom sheet with all transactions matching [params].
///
/// Pass [color] to tint the header accent strip (matches the chart segment colour).
/// Optionally pass [budgetCeiling] (e.g. from budget analytics) to display
/// utilization telemetry in the sheet header.
void showChartDrillDown(
  BuildContext context, {
  required DrillDownParams params,
  String? title,
  Color? color,
  double? budgetCeiling,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ChartDrillDownSheet(
      params: params,
      title: title,
      accentColor: color,
      budgetCeiling: budgetCeiling,
    ),
  );
}

/// A draggable bottom sheet that displays individual transactions for a
/// chart segment (category, date, weekday, or cashflow slice) with deep links
/// to the filtered ledger and insights, plus Edit & Delete swipe actions.
class ChartDrillDownSheet extends ConsumerWidget {
  final DrillDownParams params;
  final String? title;
  final Color? accentColor;
  final double? budgetCeiling;

  const ChartDrillDownSheet({
    super.key,
    required this.params,
    this.title,
    this.accentColor,
    this.budgetCeiling,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final accent = accentColor ?? colorScheme.primary;
    final currencySymbol = ref.watch(currencyProvider);

    final transactionsAsync = ref.watch(
      drillDownTransactionsProvider(params),
    );

    final sheetTitle = _resolveTitle();
    final loadedTransactions = transactionsAsync.maybeWhen(
      data: (list) => list,
      orElse: () => const <TransactionWithCategory>[],
    );
    final topCategoryName = _resolveTopCategory(loadedTransactions);

    return DraggableScrollableSheet(
      initialChildSize: 0.64,
      minChildSize: 0.42,
      maxChildSize: 0.92,
      expand: false,
      builder: (_, scrollController) {
        final isDark = theme.brightness == Brightness.dark;
        final backgroundColor = isDark
            ? AppTheme.glassBackgroundDark.withValues(alpha: 0.9)
            : AppTheme.glassBackgroundWhite.withValues(alpha: 0.94);
        final borderColor = isDark
            ? Colors.white.withValues(alpha: 0.15)
            : Colors.black.withValues(alpha: 0.08);
        final rowSurfaceColor = isDark
            ? const Color(0xFF17181E)
            : colorScheme.surface;

        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
            child: Container(
              decoration: BoxDecoration(
                color: backgroundColor,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(
                  top: BorderSide(color: borderColor, width: 1.5),
                  left: BorderSide(color: borderColor, width: 1.5),
                  right: BorderSide(color: borderColor, width: 1.5),
                ),
              ),
              child: Column(
                children: [
                  _DragHandle(color: colorScheme.onSurfaceVariant),
                  _SheetHeader(
                    title: sheetTitle,
                    accent: accent,
                    transactionsAsync: transactionsAsync,
                    transactionType: params.transactionType,
                    onlyCapitalAllocations: params.onlyCapitalAllocations,
                    currencySymbol: currencySymbol,
                    budgetCeiling: budgetCeiling,
                    topCategoryName:
                        params.categoryName == null ? topCategoryName : null,
                  ),
                  _DeepLinkBar(
                    hasCategoryFocus: params.categoryName != null,
                    onViewCategory: () => _openInLedger(
                      context,
                      loadedTransactions,
                    ),
                    onGetInsights: () => _openInsights(
                      context,
                      params.categoryName ?? topCategoryName,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Divider(height: 1),
                  Expanded(
                    child: transactionsAsync.when(
                      loading: () => const Center(
                        child: CircularProgressIndicator(),
                      ),
                      error: (e, _) => Center(
                        child: Text(
                          'Failed to load transactions',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      data: (transactions) {
                        if (transactions.isEmpty) {
                          return _EmptyState(
                            transactionType: params.transactionType,
                          );
                        }
                        return ListView.separated(
                          controller: scrollController,
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                          itemCount: transactions.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final item = transactions[index];
                            return SwipeActionRow(
                              key: ValueKey(
                                'drilldown_tx_${item.transaction.id}',
                              ),
                              borderRadius: BorderRadius.circular(14),
                              surfaceColor: rowSurfaceColor,
                              startAction: SwipeActionConfig(
                                icon: Icons.delete_outline_rounded,
                                label: 'Delete',
                                color: colorScheme.error,
                                dismissOnConfirm: true,
                                confirmAction: () =>
                                    _confirmDelete(context, item),
                                onTriggered: () =>
                                    _deleteTransaction(context, ref, item),
                              ),
                              endAction: SwipeActionConfig(
                                icon: Icons.edit_outlined,
                                label: 'Edit',
                                color: AppTheme.editActionBlue,
                                foregroundColor: Colors.white,
                                onTriggered: () =>
                                    _editTransaction(context, ref, item),
                              ),
                              child: _TransactionTile(
                                item: item,
                                accentColor: accent,
                                currencySymbol: currencySymbol,
                                onTap: () =>
                                    _editTransaction(context, ref, item),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _resolveTitle() {
    if (title != null) return title!;
    if (params.categoryName != null) return params.categoryName!;
    if (params.date != null) return Formatters.date(params.date!);
    return params.transactionType == 'expense' ? 'Expenses' : 'Income';
  }

  String? _resolveTopCategory(List<TransactionWithCategory> transactions) {
    if (transactions.isEmpty) return null;
    final totals = <String, double>{};
    for (final item in transactions) {
      final name = item.transaction.goalId != null
          ? 'Savings Goals'
          : item.category?.name;
      if (name != null && name.isNotEmpty) {
        totals[name] = (totals[name] ?? 0) + item.transaction.amount;
      }
    }
    if (totals.isEmpty) return null;
    return totals.entries
        .reduce((a, b) => a.value >= b.value ? a : b)
        .key;
  }

  void _openInLedger(
    BuildContext context,
    List<TransactionWithCategory> loadedTransactions,
  ) {
    final targetDate = params.date ?? params.start;
    final spansMultipleMonths =
        params.end.difference(params.start).inDays > 32;

    String initialType = 'all';
    if (params.onlyCapitalAllocations) {
      initialType = 'capital';
    } else if (params.transactionType == 'income') {
      initialType = 'income';
    } else if (params.categoryName == 'Savings Goals') {
      initialType = 'capital';
    } else if (loadedTransactions.isNotEmpty) {
      final hasCapital = loadedTransactions.any(
        (t) =>
            TransactionClassifier.isCapitalAllocation(
              t.transaction,
              t.category,
            ) ||
            TransactionClassifier.isTransfer(t.transaction),
      );
      final hasConsumption = loadedTransactions.any(
        (t) => TransactionClassifier.isConsumptionExpense(
          t.transaction,
          t.category,
        ),
      );
      if (hasConsumption && !hasCapital) {
        initialType = 'expense';
      } else if (hasCapital && !hasConsumption) {
        initialType = 'capital';
      }
    } else if (params.excludeNonConsumption && params.categoryName == null) {
      initialType = 'expense';
    }

    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    }
    navigator.push(
      MaterialPageRoute(
        builder: (_) => AllTransactionsScreen(
          initialMonth: spansMultipleMonths
              ? null
              : DateTime(targetDate.year, targetDate.month),
          clearMonthFilter: spansMultipleMonths,
          initialType: initialType,
          initialCategoryName: params.categoryName,
        ),
      ),
    );
  }

  void _openInsights(BuildContext context, String? categoryName) {
    final targetDate = params.date ?? params.start;
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    }
    navigator.push(
      MaterialPageRoute(
        builder: (_) => InsightsScreen(
          focusCategoryName: categoryName,
          focusTransactionType: params.transactionType,
          focusMonth: DateTime(targetDate.year, targetDate.month),
        ),
      ),
    );
  }

  Future<void> _editTransaction(
    BuildContext context,
    WidgetRef ref,
    TransactionWithCategory item,
  ) async {
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AddTransactionScreen(transactionToEdit: item),
      ),
    );
    ref.invalidate(drillDownTransactionsProvider(params));
    ref.invalidate(dashboardStatsProvider);
    ref.invalidate(recentTransactionsProvider);
    ref.invalidate(allTransactionsProvider);
    ref.invalidate(budgetStatsProvider);
    ref.invalidate(monthlyCashflowProvider);
    ref.invalidate(weekdayVelocityProvider);
    ref.invalidate(financialHealthProvider);
  }

  Future<bool?> _confirmDelete(
    BuildContext context,
    TransactionWithCategory item,
  ) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Transaction'),
        content: const Text(
          'Are you sure you want to delete this transaction?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppTheme.danger),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteTransaction(
    BuildContext context,
    WidgetRef ref,
    TransactionWithCategory item,
  ) async {
    final db = ref.read(databaseProvider);

    if (item.transaction.accountId != null) {
      final acc = await (db.select(db.bankAccounts)
            ..where((a) => a.id.equals(item.transaction.accountId!)))
          .getSingleOrNull();
      if (acc != null) {
        final isExpense = item.transaction.type == 'expense';
        final restoredBal = isExpense
            ? acc.balance + item.transaction.amount
            : acc.balance - item.transaction.amount;
        await (db.update(db.bankAccounts)..where((a) => a.id.equals(acc.id)))
            .write(
          BankAccountsCompanion(
            balance: Value(restoredBal),
            updatedAt: Value(DateTime.now()),
          ),
        );
      }
    }

    if (item.transaction.goalId != null) {
      final goal = await (db.select(db.goals)
            ..where((g) => g.id.equals(item.transaction.goalId!)))
          .getSingleOrNull();
      if (goal != null) {
        final restoredSaved = (goal.savedAmount - item.transaction.amount)
            .clamp(0.0, double.infinity);
        await (db.update(db.goals)..where((g) => g.id.equals(goal.id))).write(
          GoalsCompanion(
            savedAmount: Value(restoredSaved),
            isCompleted: Value(restoredSaved >= goal.targetAmount),
          ),
        );
      }
    }

    await (db.delete(db.transactions)
          ..where((t) => t.id.equals(item.transaction.id)))
        .go();

    if (item.transaction.syncId != null) {
      ref
          .read(syncServiceProvider)
          .deleteRemoteDoc('transactions', item.transaction.syncId);
    }

    ref.invalidate(drillDownTransactionsProvider(params));
    ref.invalidate(dashboardStatsProvider);
    ref.invalidate(recentTransactionsProvider);
    ref.invalidate(allTransactionsProvider);
    ref.invalidate(budgetStatsProvider);
    ref.invalidate(netWorthProvider);
    ref.invalidate(monthlyNetWorthProvider);
    ref.invalidate(assetsProvider);
    ref.invalidate(bankAccountsStreamProvider);
    ref.invalidate(activeGoalsProvider);
    ref.invalidate(monthlyCashflowProvider);
    ref.invalidate(weekdayVelocityProvider);
    ref.invalidate(financialHealthProvider);

    if (context.mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Transaction deleted'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }
}

// ─── Private helper widgets ──────────────────────────────────────────────────

class _DragHandle extends StatelessWidget {
  final Color color;
  const _DragHandle({required this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Container(
        width: 40,
        height: 4,
        decoration: BoxDecoration(
          color: color.withAlpha(80),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _SheetHeader extends StatelessWidget {
  final String title;
  final Color accent;
  final AsyncValue<List<TransactionWithCategory>> transactionsAsync;
  final String transactionType;
  final bool onlyCapitalAllocations;
  final String currencySymbol;
  final double? budgetCeiling;
  final String? topCategoryName;

  const _SheetHeader({
    required this.title,
    required this.accent,
    required this.transactionsAsync,
    required this.transactionType,
    required this.onlyCapitalAllocations,
    required this.currencySymbol,
    this.budgetCeiling,
    this.topCategoryName,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final metrics = transactionsAsync.when(
      data: (txns) {
        final sum = txns.fold<double>(0, (s, t) => s + t.transaction.amount);
        final peak = txns.isEmpty
            ? 0.0
            : txns
                .map((t) => t.transaction.amount)
                .reduce((a, b) => a >= b ? a : b);
        final avg = txns.isEmpty ? 0.0 : sum / txns.length;
        return (total: sum, count: txns.length, avg: avg, peak: peak);
      },
      loading: () => (total: 0.0, count: 0, avg: 0.0, peak: 0.0),
      error: (_, _) => (total: 0.0, count: 0, avg: 0.0, peak: 0.0),
    );

    final amountColor = onlyCapitalAllocations
        ? AppTheme.chakraBlue
        : transactionType == 'expense'
            ? AppTheme.expenseRed
            : AppTheme.incomeGreen;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 4,
                height: 40,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (metrics.count > 0)
                      Text(
                        '${metrics.count} transaction${metrics.count == 1 ? '' : 's'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (metrics.total > 0)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      Formatters.currency(
                        metrics.total,
                        symbol: currencySymbol,
                      ),
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: amountColor,
                      ),
                    ),
                    Text(
                      'total',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (metrics.count > 0) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _MiniInsightChip(
                  label: 'Avg/Tx',
                  value: Formatters.compactCurrency(
                    metrics.avg,
                    symbol: currencySymbol,
                  ),
                  accent: AppTheme.chakraBlue,
                ),
                _MiniInsightChip(
                  label: 'Peak',
                  value: Formatters.compactCurrency(
                    metrics.peak,
                    symbol: currencySymbol,
                  ),
                  accent: amountColor,
                ),
                if (budgetCeiling != null && budgetCeiling! > 0)
                  _MiniInsightChip(
                    label: 'Budget',
                    value:
                        '${(metrics.total / budgetCeiling! * 100).round()}% of ${Formatters.compactCurrency(budgetCeiling!, symbol: currencySymbol)}',
                    accent: metrics.total > budgetCeiling!
                        ? AppTheme.expenseRed
                        : metrics.total >= budgetCeiling! * 0.8
                            ? AppTheme.warningAmber
                            : AppTheme.incomeGreen,
                  ),
                if (topCategoryName != null)
                  _MiniInsightChip(
                    label: 'Top',
                    value: topCategoryName!,
                    accent: colorScheme.primary,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniInsightChip extends StatelessWidget {
  final String label;
  final String value;
  final Color accent;

  const _MiniInsightChip({
    required this.label,
    required this.value,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 11,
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
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeepLinkBar extends StatelessWidget {
  final bool hasCategoryFocus;
  final VoidCallback onViewCategory;
  final VoidCallback onGetInsights;

  const _DeepLinkBar({
    required this.hasCategoryFocus,
    required this.onViewCategory,
    required this.onGetInsights,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.receipt_long_rounded, size: 16),
              label: Text(
                hasCategoryFocus ? 'View Category' : 'View in Ledger',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: onViewCategory,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.tonalIcon(
              icon: const Icon(Icons.insights_rounded, size: 16),
              label: const Text(
                'Get Insights',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: onGetInsights,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final String transactionType;
  const _EmptyState({required this.transactionType});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            transactionType == 'expense'
                ? Icons.receipt_long_outlined
                : Icons.account_balance_wallet_outlined,
            size: 56,
            color: colorScheme.onSurfaceVariant.withAlpha(100),
          ),
          const SizedBox(height: 16),
          Text(
            'No transactions found',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _TransactionTile extends StatelessWidget {
  final TransactionWithCategory item;
  final Color accentColor;
  final String currencySymbol;
  final VoidCallback onTap;

  const _TransactionTile({
    required this.item,
    required this.accentColor,
    required this.currencySymbol,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tx = item.transaction;
    final category = item.category;

    final label = (tx.note != null && tx.note!.isNotEmpty)
        ? tx.note!
        : (category?.name ?? 'Transaction');

    final subtitle = StringBuffer();
    if (category != null && tx.note != null && tx.note!.isNotEmpty) {
      subtitle.write('${category.name} · ');
    }
    subtitle.write(Formatters.dateTime(tx.timestamp));
    if (tx.paymentMode != null && tx.paymentMode!.isNotEmpty) {
      subtitle.write(' · ${tx.paymentMode}');
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: accentColor.withAlpha(30),
                shape: BoxShape.circle,
              ),
              child: Icon(
                IconHelper.getIcon(category?.icon),
                size: 20,
                color: accentColor,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle.toString(),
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
            Text(
              Formatters.currency(tx.amount, symbol: currencySymbol),
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: tx.type == 'expense'
                    ? AppTheme.expenseRed
                    : AppTheme.incomeGreen,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: colorScheme.onSurfaceVariant.withAlpha(140),
            ),
          ],
        ),
      ),
    );
  }
}

