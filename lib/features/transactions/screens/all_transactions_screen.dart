import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/presentation/glass_widgets.dart';
import '../../../core/presentation/swipe_action_row.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/icon_helper.dart';

import 'package:drift/drift.dart' show Value;
import '../../../core/database/database.dart';
import '../../../core/providers/app_state_provider.dart';
import '../../../core/providers/auth_providers.dart';
import 'add_transaction_screen.dart';
import '../services/transaction_classifier.dart';
import '../../dashboard/providers/dashboard_providers.dart';
import '../../accounts/providers/account_providers.dart';
import '../../goals/providers/goals_provider.dart';
import '../../budget/providers/budget_provider.dart';
import '../../networth/providers/net_worth_providers.dart';

class AllTransactionsScreen extends ConsumerStatefulWidget {
  final DateTime? initialMonth;
  final bool clearMonthFilter;
  final String? initialType;
  final bool? initialHideExcludedInAll;
  final String? initialCategoryName;
  final Set<int>? initialCategoryIds;

  const AllTransactionsScreen({
    super.key,
    this.initialMonth,
    this.clearMonthFilter = false,
    this.initialType,
    this.initialHideExcludedInAll,
    this.initialCategoryName,
    this.initialCategoryIds,
  });

  @override
  ConsumerState<AllTransactionsScreen> createState() =>
      _AllTransactionsScreenState();
}

class _AllTransactionsScreenState extends ConsumerState<AllTransactionsScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  DateTime? _selectedMonth =
      DateTime(DateTime.now().year, DateTime.now().month);
  String _selectedType = 'all'; // 'all', 'expense', 'capital', 'income', 'recurring'
  bool _hideExcludedInAll = false;
  final Set<int> _selectedCategoryIds = {};
  String? _pendingCategoryName;
  bool _onlySavingsGoals = false;
  String? _selectedPaymentMode;
  String _sortBy = 'newest'; // 'newest', 'oldest', 'highest', 'lowest'
  bool _hideGestureTip = false;

  @override
  void initState() {
    super.initState();
    if (widget.clearMonthFilter) {
      _selectedMonth = null;
    } else if (widget.initialMonth != null) {
      _selectedMonth = DateTime(
        widget.initialMonth!.year,
        widget.initialMonth!.month,
      );
    }
    if (widget.initialType != null) {
      _selectedType = widget.initialType!;
    }
    if (widget.initialHideExcludedInAll != null) {
      _hideExcludedInAll = widget.initialHideExcludedInAll!;
    }
    if (widget.initialCategoryIds != null) {
      _selectedCategoryIds.addAll(widget.initialCategoryIds!);
    }
    final catName = widget.initialCategoryName?.trim();
    if (catName != null && catName.isNotEmpty) {
      if (catName == 'Savings Goals' || catName.contains('Savings Goals')) {
        _onlySavingsGoals = true;
      } else {
        _pendingCategoryName = catName;
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _shiftMonth(int delta) {
    setState(() {
      final base = _selectedMonth ??
          DateTime(DateTime.now().year, DateTime.now().month);
      _selectedMonth = DateTime(base.year, base.month + delta);
    });
  }

  bool _matchesMonth(DateTime ts, DateTime? month) {
    if (month == null) return true;
    return ts.year == month.year && ts.month == month.month;
  }

  void _clearSubFilters({bool includeMonthReset = false}) {
    setState(() {
      _searchController.clear();
      _searchQuery = '';
      _selectedType = 'all';
      _hideExcludedInAll = false;
      _selectedCategoryIds.clear();
      _pendingCategoryName = null;
      _onlySavingsGoals = false;
      _selectedPaymentMode = null;
      _sortBy = 'newest';
      if (includeMonthReset) {
        _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
      }
    });
  }

  Future<void> _openMonthPicker(
    BuildContext context,
    List<TransactionWithCategory> allTransactions,
  ) async {
    final now = DateTime.now();
    int pickerYear = _selectedMonth?.year ?? now.year;

    // Count transactions per (year, month)
    final monthCounts = <String, int>{};
    for (final item in allTransactions) {
      final ts = item.transaction.timestamp;
      final key = '${ts.year}-${ts.month}';
      monthCounts[key] = (monthCounts[key] ?? 0) + 1;
    }

    const monthShortNames = [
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

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final colorScheme = theme.colorScheme;
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Filter by Month',
                          style: GoogleFonts.outfit(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () {
                            setState(() => _selectedMonth = null);
                            Navigator.of(sheetCtx).pop();
                          },
                          child: const Text('All Months'),
                        ),
                        FilledButton.tonal(
                          onPressed: () {
                            setState(
                              () => _selectedMonth =
                                  DateTime(now.year, now.month),
                            );
                            Navigator.of(sheetCtx).pop();
                          },
                          child: const Text('This Month'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          onPressed: () => setSheetState(() => pickerYear--),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            '$pickerYear',
                            style: GoogleFonts.outfit(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => setSheetState(() => pickerYear++),
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: 12,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 4,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: 2.0,
                      ),
                      itemBuilder: (_, idx) {
                        final m = idx + 1;
                        final isSelected = _selectedMonth != null &&
                            _selectedMonth!.year == pickerYear &&
                            _selectedMonth!.month == m;
                        final count = monthCounts['$pickerYear-$m'] ?? 0;
                        return InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            setState(
                              () => _selectedMonth = DateTime(pickerYear, m),
                            );
                            Navigator.of(sheetCtx).pop();
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? colorScheme.primary
                                  : colorScheme.surfaceContainerHighest
                                      .withAlpha(count > 0 ? 140 : 60),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected
                                    ? colorScheme.primary
                                    : colorScheme.outlineVariant.withAlpha(
                                        count > 0 ? 110 : 40,
                                      ),
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  monthShortNames[idx],
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: isSelected
                                        ? colorScheme.onPrimary
                                        : count > 0
                                            ? colorScheme.onSurface
                                            : colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                if (count > 0)
                                  Text(
                                    '$count',
                                    style:
                                        theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      color: isSelected
                                          ? colorScheme.onPrimary.withAlpha(220)
                                          : colorScheme.primary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final transactionsAsync = ref.watch(allTransactionsProvider);
    final currencySymbol = ref.watch(currencyProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return GlassScaffold(
      appBar: AppBar(
        title: Text(
          'All Transactions',
          style: GoogleFonts.outfit(
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.onSurface,
          ),
        ),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: theme.colorScheme.onSurface),
        actions: [
          if (_selectedType != 'all' ||
              _hideExcludedInAll ||
              _selectedCategoryIds.isNotEmpty ||
              _pendingCategoryName != null ||
              _onlySavingsGoals ||
              _selectedPaymentMode != null ||
              _searchQuery.isNotEmpty ||
              _sortBy != 'newest')
            IconButton(
              tooltip: 'Reset Filters',
              icon: const Icon(Icons.filter_alt_off_outlined),
              onPressed: () => _clearSubFilters(),
            ),
        ],
      ),
      body: transactionsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (transactions) {
          if (transactions.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.receipt_long_outlined,
                    size: 64,
                    color: colorScheme.onSurfaceVariant.withAlpha(100),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No transactions found',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            );
          }

          // Scope by selected month first (null = All Months)
          final monthScoped = transactions
              .where((item) => _matchesMonth(item.transaction.timestamp, _selectedMonth))
              .toList();

          // Compute monthly summary totals (consumption vs capital vs income)
          double monthConsumptionSpend = 0;
          double monthSavedAndInvested = 0;
          double monthIncome = 0;
          for (final item in monthScoped) {
            if (item.transaction.type == 'income') {
              monthIncome += item.transaction.amount;
            } else if (TransactionClassifier.isConsumptionExpense(
              item.transaction,
              item.category,
            )) {
              monthConsumptionSpend += item.transaction.amount;
            } else if (TransactionClassifier.isCapitalAllocation(
              item.transaction,
              item.category,
            )) {
              monthSavedAndInvested += item.transaction.amount;
            }
          }

          // Extract available payment modes and categories in active month
          final availablePaymentModes = <String>{};
          final categoryById = <int, Category>{};
          for (final item in transactions) {
            if (item.category != null) {
              categoryById[item.category!.id] = item.category!;
            }
          }
          final monthCategoryIds = <int>{};
          for (final item in monthScoped) {
            final pm = item.transaction.paymentMode?.trim();
            if (pm != null && pm.isNotEmpty) {
              availablePaymentModes.add(pm);
            }
            if (item.category != null) {
              monthCategoryIds.add(item.category!.id);
            }
          }
          final sortedModes = availablePaymentModes.toList()..sort();

          final resolvedPendingIds = <int>{};
          if (_pendingCategoryName != null) {
            final targetName = _pendingCategoryName!.toLowerCase();
            for (final cat in categoryById.values) {
              if (cat.name.toLowerCase() == targetName) {
                resolvedPendingIds.add(cat.id);
              }
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || _pendingCategoryName == null) return;
              setState(() {
                _selectedCategoryIds.addAll(resolvedPendingIds);
                _pendingCategoryName = null;
              });
            });
          }
          final effectiveCategoryIds = <int>{
            ..._selectedCategoryIds,
            ...resolvedPendingIds,
          };

          final availableCategories = <Category>[];
          for (final catId in {...monthCategoryIds, ...effectiveCategoryIds}) {
            final cat = categoryById[catId];
            if (cat == null) continue;
            if (!effectiveCategoryIds.contains(catId)) {
              if (_selectedType == 'expense' &&
                  (cat.type == 'income' ||
                      TransactionClassifier.isCapitalCategory(cat))) {
                continue;
              }
              if (_selectedType == 'capital' &&
                  !TransactionClassifier.isCapitalCategory(cat)) {
                continue;
              }
              if (_selectedType == 'income' && cat.type != 'income') {
                continue;
              }
            }
            availableCategories.add(cat);
          }
          availableCategories.sort((a, b) => a.name.compareTo(b.name));

          // Filter transactions cleanly
          final filtered = monthScoped.where((item) {
            final tx = item.transaction;
            final cat = item.category;
            final isIncome = tx.type == 'income';
            final isConsumption =
                TransactionClassifier.isConsumptionExpense(tx, cat);
            final isCapitalOrTransfer =
                TransactionClassifier.isCapitalAllocation(tx, cat) ||
                    TransactionClassifier.isTransfer(tx);

            if (_selectedType == 'expense' && !isConsumption) {
              return false;
            }
            if (_selectedType == 'capital' && !isCapitalOrTransfer) {
              return false;
            }
            if (_selectedType == 'income' && !isIncome) {
              return false;
            }
            if (_selectedType == 'recurring' && !tx.isRecurring) {
              return false;
            }
            if (_selectedType == 'all' &&
                _hideExcludedInAll &&
                TransactionClassifier.isExcludedFromExpenses(tx, cat)) {
              return false;
            }

            if (_onlySavingsGoals && tx.goalId == null) {
              return false;
            }
            if (effectiveCategoryIds.isNotEmpty &&
                !effectiveCategoryIds.contains(tx.categoryId)) {
              return false;
            }

            if (_selectedPaymentMode != null &&
                (tx.paymentMode ?? '').toLowerCase() !=
                    _selectedPaymentMode!.toLowerCase()) {
              return false;
            }

            if (_searchQuery.isNotEmpty) {
              final q = _searchQuery.toLowerCase();
              final noteMatch = (tx.note ?? '').toLowerCase().contains(q);
              final catMatch = (cat?.name ?? '').toLowerCase().contains(q);
              final paymentMatch =
                  (tx.paymentMode ?? '').toLowerCase().contains(q);
              final badgeMatch =
                  (TransactionClassifier.nonExpenseBadgeLabel(tx, cat) ?? '')
                      .toLowerCase()
                      .contains(q);
              final amountStr = tx.amount.toString();
              final amountFormatted = Formatters.currency(
                tx.amount,
                symbol: '',
              ).toLowerCase();
              final amountMatch =
                  amountStr.contains(q) || amountFormatted.contains(q);
              if (!noteMatch &&
                  !catMatch &&
                  !paymentMatch &&
                  !badgeMatch &&
                  !amountMatch) {
                return false;
              }
            }
            return true;
          }).toList();

          // Sort filtered transactions
          filtered.sort((a, b) {
            switch (_sortBy) {
              case 'oldest':
                return a.transaction.timestamp
                    .compareTo(b.transaction.timestamp);
              case 'highest':
                return b.transaction.amount.compareTo(a.transaction.amount);
              case 'lowest':
                return a.transaction.amount.compareTo(b.transaction.amount);
              case 'newest':
              default:
                return b.transaction.timestamp
                    .compareTo(a.transaction.timestamp);
            }
          });

          // Group filtered transactions by date when chronological sort is active
          final groupByDate = _sortBy == 'newest' || _sortBy == 'oldest';
          final grouped = <String, List<TransactionWithCategory>>{};
          if (groupByDate) {
            for (final item in filtered) {
              final dateKey = Formatters.date(item.transaction.timestamp);
              grouped.putIfAbsent(dateKey, () => []).add(item);
            }
          }

          final latestTxDate = transactions
              .map((e) => e.transaction.timestamp)
              .reduce((a, b) => a.isAfter(b) ? a : b);

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(allTransactionsProvider);
            },
            child: Column(
              children: [
                // Month-Wise Navigator Bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 40,
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest
                                .withAlpha(110),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: colorScheme.outlineVariant.withAlpha(70),
                            ),
                          ),
                          child: Row(
                            children: [
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 34,
                                  minHeight: 34,
                                ),
                                tooltip: 'Previous month',
                                icon: const Icon(Icons.chevron_left, size: 20),
                                onPressed: () => _shiftMonth(-1),
                              ),
                              Expanded(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () =>
                                      _openMonthPicker(context, transactions),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.calendar_month_outlined,
                                        size: 15,
                                        color: colorScheme.primary,
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          _selectedMonth == null
                                              ? 'All Months'
                                              : Formatters.month(
                                                  _selectedMonth!,
                                                ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.outfit(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      const Icon(
                                        Icons.keyboard_arrow_down,
                                        size: 16,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 34,
                                  minHeight: 34,
                                ),
                                tooltip: 'Next month',
                                icon: const Icon(Icons.chevron_right, size: 20),
                                onPressed: () => _shiftMonth(1),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('All Months'),
                        selected: _selectedMonth == null,
                        visualDensity: VisualDensity.compact,
                        onSelected: (selected) {
                          setState(() {
                            if (selected) {
                              _selectedMonth = null;
                            } else {
                              _selectedMonth = DateTime(
                                DateTime.now().year,
                                DateTime.now().month,
                              );
                            }
                          });
                        },
                      ),
                    ],
                  ),
                ),

                // Monthly Summary Strip (Consumption Spend, Saved & Inv., Income)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color:
                          colorScheme.surfaceContainerHighest.withAlpha(85),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: colorScheme.outlineVariant.withAlpha(60),
                      ),
                    ),
                    child: Row(
                      children: [
                        _buildSummaryMetric(
                          context,
                          label: 'Expenses',
                          value: Formatters.compactCurrency(
                            monthConsumptionSpend,
                            symbol: currencySymbol,
                          ),
                          valueColor: colorScheme.error,
                        ),
                        _verticalMetricDivider(colorScheme),
                        _buildSummaryMetric(
                          context,
                          label: 'Saved & Inv.',
                          value: Formatters.compactCurrency(
                            monthSavedAndInvested,
                            symbol: currencySymbol,
                          ),
                          valueColor: AppTheme.chakraBlue,
                        ),
                        _verticalMetricDivider(colorScheme),
                        _buildSummaryMetric(
                          context,
                          label: 'Income',
                          value: Formatters.compactCurrency(
                            monthIncome,
                            symbol: currencySymbol,
                          ),
                          valueColor: AppTheme.success,
                        ),
                        _verticalMetricDivider(colorScheme),
                        _buildSummaryMetric(
                          context,
                          label: 'Shown',
                          value: '${filtered.length}',
                          valueColor: colorScheme.onSurface,
                        ),
                      ],
                    ),
                  ),
                ),

                // Search Input + Payment Mode & Sort Controls
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest
                                .withAlpha(120),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: colorScheme.outlineVariant.withAlpha(70),
                            ),
                          ),
                          child: TextField(
                            controller: _searchController,
                            onChanged: (val) =>
                                setState(() => _searchQuery = val.trim()),
                            style: GoogleFonts.inter(fontSize: 13.5),
                            decoration: InputDecoration(
                              hintText: 'Search note, payee, amount...',
                              hintStyle: GoogleFonts.inter(
                                fontSize: 13.5,
                                color: colorScheme.onSurfaceVariant,
                              ),
                              prefixIcon: const Icon(Icons.search, size: 19),
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, size: 18),
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                    )
                                  : null,
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 10,
                                horizontal: 10,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (sortedModes.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        PopupMenuButton<String>(
                          tooltip: 'Payment Mode',
                          initialValue: _selectedPaymentMode ?? '__all__',
                          onSelected: (val) {
                            setState(() {
                              _selectedPaymentMode =
                                  val == '__all__' ? null : val;
                            });
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: '__all__',
                              child: Text('All Payment Modes'),
                            ),
                            ...sortedModes.map(
                              (mode) => PopupMenuItem(
                                value: mode,
                                child: Text(mode),
                              ),
                            ),
                          ],
                          child: Container(
                            height: 44,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: _selectedPaymentMode != null
                                  ? colorScheme.primary.withAlpha(30)
                                  : colorScheme.surfaceContainerHighest
                                      .withAlpha(120),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: _selectedPaymentMode != null
                                    ? colorScheme.primary
                                    : colorScheme.outlineVariant.withAlpha(70),
                              ),
                            ),
                            child: Icon(
                              Icons.account_balance_wallet_outlined,
                              size: 19,
                              color: _selectedPaymentMode != null
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      PopupMenuButton<String>(
                        tooltip: 'Sort Order',
                        initialValue: _sortBy,
                        onSelected: (val) => setState(() => _sortBy = val),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'newest',
                            child: Text('Newest First'),
                          ),
                          PopupMenuItem(
                            value: 'oldest',
                            child: Text('Oldest First'),
                          ),
                          PopupMenuItem(
                            value: 'highest',
                            child: Text('Highest Amount'),
                          ),
                          PopupMenuItem(
                            value: 'lowest',
                            child: Text('Lowest Amount'),
                          ),
                        ],
                        child: Container(
                          height: 44,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: _sortBy != 'newest'
                                ? colorScheme.primary.withAlpha(30)
                                : colorScheme.surfaceContainerHighest
                                    .withAlpha(120),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _sortBy != 'newest'
                                  ? colorScheme.primary
                                  : colorScheme.outlineVariant.withAlpha(70),
                            ),
                          ),
                          child: Icon(
                            Icons.sort_rounded,
                            size: 19,
                            color: _sortBy != 'newest'
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Type & Exclusion & Category Filter Chips Bar
                SizedBox(
                  height: 42,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                      ChoiceChip(
                        label: const Text('All'),
                        selected: _selectedType == 'all' &&
                            _selectedCategoryIds.isEmpty &&
                            !_hideExcludedInAll &&
                            _selectedPaymentMode == null,
                        onSelected: (selected) {
                          if (selected) {
                            _clearSubFilters();
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('Expenses'),
                        selected: _selectedType == 'expense',
                        onSelected: (selected) {
                          setState(() {
                            _selectedType = selected ? 'expense' : 'all';
                          });
                        },
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('Savings & Inv.'),
                        selected: _selectedType == 'capital',
                        onSelected: (selected) {
                          setState(() {
                            _selectedType = selected ? 'capital' : 'all';
                          });
                        },
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('Income'),
                        selected: _selectedType == 'income',
                        onSelected: (selected) {
                          setState(() {
                            _selectedType = selected ? 'income' : 'all';
                          });
                        },
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('Recurring'),
                        selected: _selectedType == 'recurring',
                        onSelected: (selected) {
                          setState(() {
                            _selectedType = selected ? 'recurring' : 'all';
                          });
                        },
                      ),
                      if (_selectedType == 'all') ...[
                        const SizedBox(width: 8),
                        FilterChip(
                          label: const Text('Hide Savings & Inv.'),
                          selected: _hideExcludedInAll,
                          onSelected: (selected) {
                            setState(() => _hideExcludedInAll = selected);
                          },
                        ),
                      ],
                      if (_selectedPaymentMode != null) ...[
                        const SizedBox(width: 8),
                        FilterChip(
                          label: Text(_selectedPaymentMode!),
                          selected: true,
                          avatar: const Icon(
                            Icons.account_balance_wallet_outlined,
                            size: 14,
                          ),
                          onSelected: (_) {
                            setState(() => _selectedPaymentMode = null);
                          },
                        ),
                      ],
                      if (_onlySavingsGoals) ...[
                        const SizedBox(width: 8),
                        FilterChip(
                          label: const Text('Savings Goals'),
                          selected: true,
                          avatar: const Icon(
                            Icons.savings_outlined,
                            size: 14,
                          ),
                          onSelected: (_) {
                            setState(() => _onlySavingsGoals = false);
                          },
                        ),
                      ],
                      ...availableCategories.map((cat) {
                        final isSelected =
                            _selectedCategoryIds.contains(cat.id);
                        return Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: FilterChip(
                            label: Text(cat.name),
                            selected: isSelected,
                            avatar: Icon(IconHelper.getIcon(cat.icon), size: 14),
                            onSelected: (selected) {
                              setState(() {
                                if (selected) {
                                  _selectedCategoryIds.add(cat.id);
                                } else {
                                  _selectedCategoryIds.remove(cat.id);
                                }
                              });
                            },
                          ),
                        );
                      }),
                      ],
                    ),
                  ),
                ),

                // Dismissible Gesture Cue Tip
                if (!_hideGestureTip) ...[
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer.withAlpha(60),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: colorScheme.primary.withAlpha(35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.swipe_outlined,
                              size: 16, color: colorScheme.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Tip: Swipe right to delete, left to edit',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface,
                                fontWeight: FontWeight.w500,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => setState(() => _hideGestureTip = true),
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Icon(
                                Icons.close,
                                size: 15,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 6),

                // Main Transaction List or Empty Match State
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  monthScoped.isEmpty
                                      ? Icons.event_busy_outlined
                                      : Icons.search_off_rounded,
                                  size: 52,
                                  color: colorScheme.onSurfaceVariant
                                      .withAlpha(120),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  monthScoped.isEmpty && _selectedMonth != null
                                      ? 'No transactions in ${Formatters.month(_selectedMonth!)}'
                                      : 'No matching transactions',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  monthScoped.isEmpty && _selectedMonth != null
                                      ? 'Switch months or clear filters to explore history'
                                      : 'Try adjusting your search query or filters',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    if (monthScoped.isEmpty &&
                                        _selectedMonth != null) ...[
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          setState(() => _selectedMonth = null);
                                        },
                                        icon: const Icon(
                                          Icons.date_range_outlined,
                                          size: 16,
                                        ),
                                        label: const Text('View All Months'),
                                      ),
                                      FilledButton.tonalIcon(
                                        onPressed: () {
                                          setState(() {
                                            _selectedMonth = DateTime(
                                              latestTxDate.year,
                                              latestTxDate.month,
                                            );
                                          });
                                        },
                                        icon: const Icon(
                                          Icons.history,
                                          size: 16,
                                        ),
                                        label: Text(
                                          'Jump to ${Formatters.month(latestTxDate)}',
                                        ),
                                      ),
                                    ] else
                                      OutlinedButton.icon(
                                        onPressed: () => _clearSubFilters(),
                                        icon: const Icon(
                                          Icons.clear_all,
                                          size: 16,
                                        ),
                                        label: const Text('Clear Filters'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        )
                      : !groupByDate
                          ? ListView(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 4, 16, 16),
                              children: [
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        _sortBy == 'highest'
                                            ? 'Highest Amount First'
                                            : 'Lowest Amount First',
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                          color: colorScheme.primary,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      Text(
                                        '${filtered.length} entries',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Card(
                                  clipBehavior: Clip.antiAlias,
                                  margin: const EdgeInsets.only(bottom: 16),
                                  child: Column(
                                    children:
                                        filtered.asMap().entries.map((entry) {
                                      return _buildTransactionItem(
                                        context,
                                        ref,
                                        entry.value,
                                        entry.key == filtered.length - 1,
                                        currencySymbol,
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ],
                            )
                          : ListView.builder(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 4, 16, 16),
                              itemCount: grouped.length,
                              itemBuilder: (context, index) {
                                final dateKey = grouped.keys.elementAt(index);
                                final items = grouped[dateKey]!;
                                double dailyConsumptionSpend = 0;
                                for (final it in items) {
                                  if (TransactionClassifier
                                      .isConsumptionExpense(
                                    it.transaction,
                                    it.category,
                                  )) {
                                    dailyConsumptionSpend +=
                                        it.transaction.amount;
                                  }
                                }

                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 8),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            _getDateHeader(dateKey),
                                            style: theme.textTheme.labelMedium
                                                ?.copyWith(
                                              color: colorScheme.primary,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          if (dailyConsumptionSpend > 0)
                                            Text(
                                              'Spent -${Formatters.currency(dailyConsumptionSpend, symbol: currencySymbol)}',
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Card(
                                      clipBehavior: Clip.antiAlias,
                                      margin: const EdgeInsets.only(bottom: 16),
                                      child: Column(
                                        children:
                                            items.asMap().entries.map((entry) {
                                          return _buildTransactionItem(
                                            context,
                                            ref,
                                            entry.value,
                                            entry.key == items.length - 1,
                                            currencySymbol,
                                          );
                                        }).toList(),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _verticalMetricDivider(ColorScheme colorScheme) {
    return Container(
      width: 1,
      height: 24,
      color: colorScheme.outlineVariant.withAlpha(65),
    );
  }

  Widget _buildSummaryMetric(
    BuildContext context, {
    required String label,
    required String value,
    required Color valueColor,
  }) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 10.5,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransactionItem(
    BuildContext context,
    WidgetRef ref,
    TransactionWithCategory item,
    bool isLast,
    String currencySymbol,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tx = item.transaction;
    final cat = item.category;
    final isIncome = tx.type == 'income';
    final isTransfer = TransactionClassifier.isTransfer(tx);
    final isCapital = TransactionClassifier.isCapitalAllocation(tx, cat);
    final badgeLabel = TransactionClassifier.nonExpenseBadgeLabel(tx, cat);

    final Color accentColor;
    final Color bgTint;
    if (isIncome) {
      accentColor = AppTheme.success;
      bgTint = AppTheme.success.withAlpha(30);
    } else if (isTransfer) {
      accentColor = colorScheme.primary;
      bgTint = colorScheme.primaryContainer.withAlpha(75);
    } else if (isCapital) {
      accentColor = AppTheme.chakraBlue;
      bgTint = AppTheme.chakraBlue.withAlpha(32);
    } else {
      accentColor = colorScheme.error;
      bgTint = colorScheme.errorContainer.withAlpha(100);
    }

    final rowSurfaceColor = theme.cardTheme.color ?? colorScheme.surface;

    return Column(
      children: [
        SwipeActionRow(
          key: ValueKey('all_tx_${tx.id}'),
          surfaceColor: rowSurfaceColor,
          startAction: SwipeActionConfig(
            icon: Icons.delete_outline_rounded,
            label: 'Delete',
            color: colorScheme.error,
            dismissOnConfirm: true,
            confirmAction: () => _confirmDelete(context, ref, item),
            onTriggered: () => _deleteTransaction(context, ref, item),
          ),
          endAction: SwipeActionConfig(
            icon: Icons.edit_outlined,
            label: 'Edit',
            color: AppTheme.editActionBlue,
            foregroundColor: Colors.white,
            onTriggered: () {
              if (!context.mounted) return;
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => AddTransactionScreen(transactionToEdit: item),
                ),
              );
            },
          ),
          child: InkWell(
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => AddTransactionScreen(transactionToEdit: item),
                ),
              );
            },
            onLongPress: () async {
              final confirmed = await _confirmDelete(context, ref, item);
              if (confirmed == true && context.mounted) {
                _deleteTransaction(context, ref, item);
              }
            },
            child: ListTile(
              leading: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: bgTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  IconHelper.getIcon(cat?.icon),
                  color: accentColor,
                  size: 22,
                ),
              ),
              title: Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    cat?.name ?? 'Unknown',
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (badgeLabel != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: accentColor.withAlpha(28),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: accentColor.withAlpha(75),
                        ),
                      ),
                      child: Text(
                        badgeLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: accentColor,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              subtitle: Row(
                children: [
                  if (tx.receiptImagePath != null) ...[
                    Icon(
                      Icons.receipt,
                      size: 14,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 4),
                  ],
                  if (tx.isRecurring) ...[
                    Icon(
                      Icons.repeat,
                      size: 13,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      tx.note?.isNotEmpty == true
                          ? tx.note!
                          : Formatters.relativeDate(tx.timestamp),
                      style: theme.textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              trailing: Text(
                '${isIncome ? '+' : '-'}${Formatters.currency(tx.amount, symbol: currencySymbol)}',
                style: GoogleFonts.outfit(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: accentColor,
                ),
              ),
            ),
          ),
        ),
        if (!isLast)
          Divider(
            height: 1,
            indent: 72,
            endIndent: 16,
            color: colorScheme.outlineVariant.withAlpha(50),
          ),
      ],
    );
  }

  String _getDateHeader(String dateStr) {
    if (dateStr == Formatters.date(DateTime.now())) {
      return 'Today';
    } else if (dateStr ==
        Formatters.date(DateTime.now().subtract(const Duration(days: 1)))) {
      return 'Yesterday';
    }
    return dateStr;
  }

  Future<bool?> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    TransactionWithCategory item,
  ) async {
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

    // Rollback bank account balance if linked
    if (item.transaction.accountId != null) {
      final acc = await (db.select(db.bankAccounts)
            ..where((a) => a.id.equals(item.transaction.accountId!)))
          .getSingleOrNull();
      if (acc != null) {
        final isExpense = item.transaction.type == 'expense';
        final restoredBal = isExpense
            ? acc.balance + item.transaction.amount
            : acc.balance - item.transaction.amount;
        await (db.update(db.bankAccounts)
              ..where((a) => a.id.equals(acc.id)))
            .write(BankAccountsCompanion(
          balance: Value(restoredBal),
          updatedAt: Value(DateTime.now()),
        ));
      }
    }

    // Rollback goal savedAmount if linked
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

    // Delete locally
    await (db.delete(
      db.transactions,
    )..where((t) => t.id.equals(item.transaction.id))).go();

    // Delete remotely from Cloud Firestore
    if (item.transaction.syncId != null) {
      ref
          .read(syncServiceProvider)
          .deleteRemoteDoc('transactions', item.transaction.syncId);
    }

    // Refresh dashboard and lists
    ref.invalidate(dashboardStatsProvider);
    ref.invalidate(recentTransactionsProvider);
    ref.invalidate(allTransactionsProvider);
    ref.invalidate(budgetStatsProvider);
    ref.invalidate(netWorthProvider);
    ref.invalidate(monthlyNetWorthProvider);
    ref.invalidate(assetsProvider);
    ref.invalidate(bankAccountsStreamProvider);
    ref.invalidate(activeGoalsProvider);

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
