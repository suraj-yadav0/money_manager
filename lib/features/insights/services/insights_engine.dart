import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database.dart';
import '../../../core/providers/app_state_provider.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/formatters.dart';
import '../../accounts/providers/account_providers.dart';
import '../../transactions/services/transaction_classifier.dart';

/// Types of insights
enum InsightType {
  spendingSpike,
  budgetOverrun,
  categoryDominance,
  monthOverMonth,
  weekendSpending,
  goalProgress,
  forecastWarning,
}

/// Severity of insight
enum InsightSeverity { info, warning, critical }

/// Individual insight
class Insight {
  final InsightType type;
  final InsightSeverity severity;
  final String title;
  final String description;
  final String? actionText;
  final String? tip;
  final DateTime generatedAt;

  Insight({
    required this.type,
    required this.severity,
    required this.title,
    required this.description,
    this.actionText,
    this.tip,
    DateTime? generatedAt,
  }) : generatedAt = generatedAt ?? DateTime.now();
}

/// 50/30/20 Needs vs Wants vs Wealth breakdown for the current month.
class AllocationBreakdown {
  final double incomeBasis;
  final double needsAmount;
  final double wantsAmount;
  final double wealthAmount;
  final double needsPct;
  final double wantsPct;
  final double wealthPct;
  final String verdict;

  const AllocationBreakdown({
    required this.incomeBasis,
    required this.needsAmount,
    required this.wantsAmount,
    required this.wealthAmount,
    required this.needsPct,
    required this.wantsPct,
    required this.wealthPct,
    required this.verdict,
  });

  bool get hasData =>
      needsAmount > 0 || wantsAmount > 0 || wealthAmount > 0 || incomeBasis > 0;
}

/// Sub-scores summing to [overallScore] (0..100).
class HealthSubScores {
  final int wealthVelocity; // 0..35
  final int budgetControl; // 0..25
  final int momentum; // 0..20
  final int runway; // 0..20

  const HealthSubScores({
    required this.wealthVelocity,
    required this.budgetControl,
    required this.momentum,
    required this.runway,
  });

  int get total => (wealthVelocity + budgetControl + momentum + runway).clamp(0, 100);
}

/// Comprehensive monthly financial health report for Insights & Analytics.
class FinancialHealthReport {
  final int overallScore;
  final String tierLabel;
  final String summary;
  final HealthSubScores subScores;
  final AllocationBreakdown allocation;
  final double monthConsumptionSpend;
  final double prevMonthMtdSpend;
  final double? momDeltaPct;
  final double monthIncome;
  final double monthCapitalAllocated;
  final double liquidReserve;
  final List<Insight> insights;

  const FinancialHealthReport({
    required this.overallScore,
    required this.tierLabel,
    required this.summary,
    required this.subScores,
    required this.allocation,
    required this.monthConsumptionSpend,
    required this.prevMonthMtdSpend,
    required this.momDeltaPct,
    required this.monthIncome,
    required this.monthCapitalAllocated,
    required this.liquidReserve,
    required this.insights,
  });
}

/// Insights Engine - generates rule-based insights and financial health scoring
class InsightsEngine {
  final AppDatabase db;

  static const Set<String> _needsCategories = {
    'bills & utilities',
    'utilities',
    'groceries',
    'transport',
    'transportation',
    'health',
    'healthcare',
    'education',
    'family',
    'rent',
    'housing',
    'emi',
  };

  InsightsEngine(this.db);

  /// Generate all insights for today
  Future<List<Insight>> generateDailyInsights() async {
    final insights = <Insight>[];

    final now = DateTime.now();
    final startOfMonth = DateTime(now.year, now.month, 1);
    final startOfPrevMonth = DateTime(now.year, now.month - 1, 1);
    final prevMonthCutoff = DateTime(
      now.year,
      now.month - 1,
      math.min(now.day, DateTime(now.year, now.month, 0).day),
      23,
      59,
      59,
      999,
    );

    final allTransactions = await db.select(db.transactions).get();
    final transactions = allTransactions
        .where(
          (t) =>
              t.timestamp.isAfter(startOfMonth) ||
              t.timestamp.isAtSameMomentAs(startOfMonth),
        )
        .toList();

    if (transactions.isEmpty) return insights;

    final settings = await (db.select(db.userSettings)..limit(1)).getSingleOrNull();
    final monthlyIncomeSetting = settings?.monthlyIncome ?? 0;

    final categories = await db.select(db.categories).get();
    final categoryMap = {for (var c in categories) c.id: c};

    final loggedIncome = transactions
        .where((t) => t.type == 'income' && !TransactionClassifier.isTransfer(t))
        .fold<double>(0, (sum, t) => sum + t.amount);
    final effectiveIncome =
        loggedIncome > 0 ? loggedIncome : monthlyIncomeSetting;

    final expenses = transactions
        .where(
          (t) => t.type == 'expense' && !TransactionClassifier.isTransfer(t),
        )
        .toList();
    final totalExpenses = expenses.fold<double>(0, (sum, t) => sum + t.amount);
    final consumptionTxList = expenses
        .where(
          (t) => TransactionClassifier.isConsumptionExpense(
            t,
            categoryMap[t.categoryId],
          ),
        )
        .toList();
    final consumptionExpenses = consumptionTxList.fold<double>(
      0,
      (sum, t) => sum + t.amount,
    );
    final capitalAllocated = expenses
        .where(
          (t) => TransactionClassifier.isCapitalAllocation(
            t,
            categoryMap[t.categoryId],
          ),
        )
        .fold<double>(0, (sum, t) => sum + t.amount);

    final prevMonthMtdSpend = allTransactions
        .where(
          (t) =>
              t.type == 'expense' &&
              !TransactionClassifier.isTransfer(t) &&
              !t.timestamp.isBefore(startOfPrevMonth) &&
              !t.timestamp.isAfter(prevMonthCutoff) &&
              TransactionClassifier.isConsumptionExpense(
                t,
                categoryMap[t.categoryId],
              ),
        )
        .fold<double>(0, (sum, t) => sum + t.amount);

    // 1. Spending Spike Detection (consumption only)
    final spikeInsight = _checkSpendingSpike(consumptionTxList);
    if (spikeInsight != null) insights.add(spikeInsight);

    // 2. Category Dominance (consumption only)
    final dominanceInsight = _checkCategoryDominance(
      consumptionTxList,
      categoryMap,
      consumptionExpenses,
    );
    if (dominanceInsight != null) insights.add(dominanceInsight);

    // 3. Budget Progress (consumption only)
    final budgetInsight = _checkBudgetProgress(
      consumptionExpenses,
      monthlyIncomeSetting,
    );
    if (budgetInsight != null) insights.add(budgetInsight);

    // 4. Weekend Spending Pattern (consumption only)
    final weekendInsight = _checkWeekendSpending(consumptionTxList);
    if (weekendInsight != null) insights.add(weekendInsight);

    // 5. Forecast Warning
    final forecastInsight = await _checkForecast(
      totalExpenses,
      consumptionExpenses,
      monthlyIncomeSetting,
    );
    if (forecastInsight != null) insights.add(forecastInsight);

    // 6. Month-over-Month Consumption Delta
    final momInsight = _checkMonthOverMonth(
      consumptionExpenses,
      prevMonthMtdSpend,
    );
    if (momInsight != null) insights.add(momInsight);

    // 7. Capital Allocation / Wealth Velocity
    final wealthInsight = _checkCapitalVelocity(
      effectiveIncome,
      consumptionExpenses,
      capitalAllocated,
    );
    if (wealthInsight != null) insights.add(wealthInsight);

    return insights;
  }

  /// Generate full analytical report with Financial Health Score and 50/30/20 breakdown.
  Future<FinancialHealthReport> generateHealthReport({
    double liquidReserve = 0,
  }) async {
    final now = DateTime.now();
    final startOfMonth = DateTime(now.year, now.month, 1);
    final startOfPrevMonth = DateTime(now.year, now.month - 1, 1);
    final prevMonthCutoff = DateTime(
      now.year,
      now.month - 1,
      math.min(now.day, DateTime(now.year, now.month, 0).day),
      23,
      59,
      59,
      999,
    );

    final allTransactions = await db.select(db.transactions).get();
    final monthTx = allTransactions
        .where((t) => !t.timestamp.isBefore(startOfMonth))
        .toList();
    final settings = await (db.select(db.userSettings)..limit(1)).getSingleOrNull();
    final categories = await db.select(db.categories).get();
    final categoryMap = {for (final c in categories) c.id: c};

    final monthlyIncomeSetting = settings?.monthlyIncome ?? 0.0;
    final loggedIncome = monthTx
        .where((t) => t.type == 'income' && !TransactionClassifier.isTransfer(t))
        .fold<double>(0, (sum, t) => sum + t.amount);
    final monthIncome = loggedIncome > 0 ? loggedIncome : monthlyIncomeSetting;

    double needsAmount = 0;
    double wantsAmount = 0;
    double capitalAllocated = 0;
    double consumptionSpend = 0;

    for (final tx in monthTx) {
      if (tx.type != 'expense' || TransactionClassifier.isTransfer(tx)) {
        continue;
      }
      final cat = categoryMap[tx.categoryId];
      if (TransactionClassifier.isCapitalAllocation(tx, cat)) {
        capitalAllocated += tx.amount;
      } else {
        consumptionSpend += tx.amount;
        final catName = (cat?.name ?? '').trim().toLowerCase();
        if (_needsCategories.contains(catName)) {
          needsAmount += tx.amount;
        } else {
          wantsAmount += tx.amount;
        }
      }
    }

    final prevMonthMtdSpend = allTransactions
        .where(
          (t) =>
              t.type == 'expense' &&
              !TransactionClassifier.isTransfer(t) &&
              !t.timestamp.isBefore(startOfPrevMonth) &&
              !t.timestamp.isAfter(prevMonthCutoff) &&
              TransactionClassifier.isConsumptionExpense(
                t,
                categoryMap[t.categoryId],
              ),
        )
        .fold<double>(0, (sum, t) => sum + t.amount);

    final unallocatedSurplus = math.max(
      0.0,
      monthIncome - consumptionSpend - capitalAllocated,
    );
    final wealthAmount = capitalAllocated + unallocatedSurplus;
    final totalOutflow = needsAmount + wantsAmount + capitalAllocated;
    final basis = monthIncome > 0 ? math.max(monthIncome, totalOutflow) : totalOutflow;

    final double needsPct =
        basis > 0 ? (needsAmount / basis * 100).clamp(0.0, 100.0) : 0.0;
    final double wantsPct =
        basis > 0 ? (wantsAmount / basis * 100).clamp(0.0, 100.0) : 0.0;
    final double wealthPct =
        basis > 0 ? (wealthAmount / basis * 100).clamp(0.0, 100.0) : 0.0;

    final String verdict;
    if (basis <= 0) {
      verdict = 'Log transactions and monthly income to unlock your 50/30/20 allocation matrix.';
    } else if (wealthPct >= 20 && wantsPct <= 32) {
      verdict = 'Balanced capital engine: ${wealthPct.round()}% directed to wealth & reserves while keeping wants controlled.';
    } else if (wantsPct > 35) {
      verdict = 'Discretionary wants are at ${wantsPct.round()}% (target 30%). Trimming variable spend unlocks more savings.';
    } else if (needsPct > 55) {
      verdict = 'Fixed essentials absorb ${needsPct.round()}% of inflow (target 50%). Focus on high-margin recurring bills.';
    } else {
      verdict = 'Aim to route at least 20% toward savings & investments (currently ${wealthPct.round()}%).';
    }

    // Score Pillar 1: Wealth Velocity (0..35)
    final double effectiveSavingsRate = basis > 0
        ? ((basis - consumptionSpend) / basis * 100).clamp(0.0, 100.0)
        : 0.0;
    final int wealthVelocityScore = basis > 0
        ? ((effectiveSavingsRate / 30.0).clamp(0.0, 1.0) * 35.0).round()
        : 0;

    // Score Pillar 2: Budget Control (0..25)
    final daysElapsed = math.max(1, Formatters.daysElapsedInMonth());
    final totalDays = math.max(1, Formatters.daysInCurrentMonth());
    final budgetedCats = categories
        .where(
          (c) =>
              (c.monthlyBudget ?? 0) > 0 &&
              c.type == 'expense' &&
              !TransactionClassifier.isCapitalCategory(c),
        )
        .toList();
    final totalBudget = budgetedCats.fold<double>(
      0,
      (s, c) => s + (c.monthlyBudget ?? 0),
    );
    int budgetControlScore;
    if (totalBudget > 0) {
      final usedRatio = consumptionSpend / totalBudget;
      final expectedRatio = daysElapsed / totalDays;
      final overshot = math.max(0.0, usedRatio - expectedRatio);
      budgetControlScore = (25.0 * (1.0 - (overshot / 0.5).clamp(0.0, 1.0))).round();
    } else if (monthIncome > 0) {
      final ratio = consumptionSpend / monthIncome;
      budgetControlScore = (25.0 * (1.0 - math.max(0.0, ratio - 0.7) / 0.4).clamp(0.0, 1.0)).round();
    } else {
      budgetControlScore = consumptionSpend == 0 ? 0 : 12;
    }

    // Score Pillar 3: Momentum vs Prior Month (0..20)
    double? momDeltaPct;
    int momentumScore;
    if (prevMonthMtdSpend > 0) {
      momDeltaPct =
          ((consumptionSpend - prevMonthMtdSpend) / prevMonthMtdSpend) * 100;
      if (momDeltaPct <= 0) {
        momentumScore = 20;
      } else {
        momentumScore =
            (20.0 * (1.0 - (momDeltaPct / 60.0).clamp(0.0, 1.0))).round();
      }
    } else {
      momentumScore = monthTx.isNotEmpty ? 15 : 0;
    }

    // Score Pillar 4: Runway Cushion (0..20)
    final monthlyBurnEstimate = daysElapsed > 0
        ? (consumptionSpend / daysElapsed) * totalDays
        : consumptionSpend;
    int runwayScore;
    if (liquidReserve > 0 && monthlyBurnEstimate > 0) {
      final coverageMonths = liquidReserve / monthlyBurnEstimate;
      runwayScore = ((coverageMonths / 3.0).clamp(0.0, 1.0) * 20.0).round();
    } else if (monthIncome > consumptionSpend) {
      runwayScore = 14;
    } else {
      runwayScore = monthTx.isNotEmpty ? 6 : 0;
    }

    final subScores = HealthSubScores(
      wealthVelocity: wealthVelocityScore,
      budgetControl: budgetControlScore,
      momentum: momentumScore,
      runway: runwayScore,
    );
    final overall = subScores.total;

    final String tierLabel;
    final String summary;
    if (monthTx.isEmpty) {
      tierLabel = 'No Data Yet';
      summary = 'Add expenses and income this month to compute your Financial Health Score.';
    } else if (overall >= 82) {
      tierLabel = 'Wealth Architect';
      summary = 'Strong savings velocity, disciplined burn pace, and solid reserves.';
    } else if (overall >= 65) {
      tierLabel = 'Balanced';
      summary = 'Healthy overall cashflow with selective opportunities to tighten variable spend.';
    } else if (overall >= 45) {
      tierLabel = 'Developing';
      summary = 'Spending pace or discretionary wants are squeezing your monthly savings margin.';
    } else {
      tierLabel = 'Needs Attention';
      summary = 'Outflows are outpacing your target runway. Review dominant categories and budgets.';
    }

    final insights = await generateDailyInsights();

    return FinancialHealthReport(
      overallScore: overall,
      tierLabel: tierLabel,
      summary: summary,
      subScores: subScores,
      allocation: AllocationBreakdown(
        incomeBasis: basis,
        needsAmount: needsAmount,
        wantsAmount: wantsAmount,
        wealthAmount: wealthAmount,
        needsPct: needsPct,
        wantsPct: wantsPct,
        wealthPct: wealthPct,
        verdict: verdict,
      ),
      monthConsumptionSpend: consumptionSpend,
      prevMonthMtdSpend: prevMonthMtdSpend,
      momDeltaPct: momDeltaPct,
      monthIncome: monthIncome,
      monthCapitalAllocated: capitalAllocated,
      liquidReserve: liquidReserve,
      insights: insights,
    );
  }

  /// Check if today's spending is a spike
  Insight? _checkSpendingSpike(List<Transaction> expenses) {
    if (expenses.isEmpty) return null;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final todayExpenses = expenses.where((t) {
      final txDate = DateTime(
        t.timestamp.year,
        t.timestamp.month,
        t.timestamp.day,
      );
      return txDate == today;
    }).toList();

    if (todayExpenses.isEmpty) return null;

    final todayTotal = todayExpenses.fold<double>(
      0,
      (sum, t) => sum + t.amount,
    );

    final otherExpenses = expenses.where((t) {
      final txDate = DateTime(
        t.timestamp.year,
        t.timestamp.month,
        t.timestamp.day,
      );
      return txDate != today;
    }).toList();

    if (otherExpenses.isEmpty) return null;

    final daysWithExpenses = otherExpenses
        .map(
          (t) => DateTime(t.timestamp.year, t.timestamp.month, t.timestamp.day),
        )
        .toSet()
        .length;

    if (daysWithExpenses == 0) return null;

    final otherTotal = otherExpenses.fold<double>(
      0,
      (sum, t) => sum + t.amount,
    );
    final dailyAverage = otherTotal / daysWithExpenses;

    if (todayTotal > dailyAverage * AppConstants.spendingSpikeFactor) {
      return Insight(
        type: InsightType.spendingSpike,
        severity: InsightSeverity.warning,
        title: 'Spending Spike Detected',
        description:
            "Today's spending (${Formatters.currency(todayTotal)}) is ${(todayTotal / dailyAverage).toStringAsFixed(1)}x your daily average (${Formatters.currency(dailyAverage)}).",
        actionText: 'View details',
        tip: 'Try a "no-spend day" tomorrow to balance this out.',
      );
    }

    return null;
  }

  /// Check if one category dominates spending
  Insight? _checkCategoryDominance(
    List<Transaction> expenses,
    Map<int, Category> categoryMap,
    double totalExpenses,
  ) {
    if (expenses.isEmpty || totalExpenses == 0) return null;

    final categoryTotals = <int, double>{};
    for (final tx in expenses) {
      categoryTotals[tx.categoryId] =
          (categoryTotals[tx.categoryId] ?? 0) + tx.amount;
    }

    for (final entry in categoryTotals.entries) {
      final ratio = entry.value / totalExpenses;
      if (ratio > AppConstants.categoryDominanceThreshold) {
        final category = categoryMap[entry.key];
        final catName = (category?.name ?? '').toLowerCase();
        if (catName == 'investments' ||
            catName == 'investment' ||
            catName == 'savings') {
          continue;
        }
        return Insight(
          type: InsightType.categoryDominance,
          severity: InsightSeverity.info,
          title: '${category?.name ?? "Category"} Leads Spending',
          description:
              '${(ratio * 100).toStringAsFixed(0)}% of your expenses '
              '(${Formatters.currency(entry.value)}) went to ${category?.name ?? "this category"}.',
          actionText: 'View details',
          tip:
              'Check if there are cheaper alternatives for your major expenses in ${category?.name ?? "this category"}.',
        );
      }
    }

    return null;
  }

  /// Check budget progress
  Insight? _checkBudgetProgress(double totalExpenses, double monthlyIncome) {
    if (monthlyIncome == 0) return null;

    final ratio = totalExpenses / monthlyIncome;
    final daysElapsed = Formatters.daysElapsedInMonth();
    final totalDays = Formatters.daysInCurrentMonth();
    final expectedRatio = daysElapsed / totalDays;

    if (ratio > expectedRatio + 0.15) {
      return Insight(
        type: InsightType.budgetOverrun,
        severity: InsightSeverity.warning,
        title: 'Spending Ahead of Schedule',
        description:
            "You've spent ${Formatters.percentage(ratio)} of your income "
            "with ${Formatters.percentage(1 - expectedRatio)} of the month remaining.",
        actionText: 'Review expenses',
        tip: 'Consider pausing non-essential subscriptions until next month.',
      );
    }

    return null;
  }

  /// Check weekend spending pattern
  Insight? _checkWeekendSpending(List<Transaction> expenses) {
    if (expenses.length < 7) return null;

    double weekendTotal = 0;
    double weekdayTotal = 0;
    int weekendDays = 0;
    int weekdayDays = 0;

    final daysSeen = <String>{};

    for (final tx in expenses) {
      final isWeekend = tx.timestamp.weekday == 6 || tx.timestamp.weekday == 7;
      final dayKey =
          '${tx.timestamp.year}-${tx.timestamp.month}-${tx.timestamp.day}';

      if (isWeekend) {
        weekendTotal += tx.amount;
        if (!daysSeen.contains('w$dayKey')) {
          weekendDays++;
          daysSeen.add('w$dayKey');
        }
      } else {
        weekdayTotal += tx.amount;
        if (!daysSeen.contains('d$dayKey')) {
          weekdayDays++;
          daysSeen.add('d$dayKey');
        }
      }
    }

    if (weekendDays == 0 || weekdayDays == 0) return null;

    final weekendAvg = weekendTotal / weekendDays;
    final weekdayAvg = weekdayTotal / weekdayDays;

    if (weekendAvg > weekdayAvg * 1.8) {
      return Insight(
        type: InsightType.weekendSpending,
        severity: InsightSeverity.info,
        title: 'Weekend Spending Pattern',
        description:
            'You spend ${(weekendAvg / weekdayAvg).toStringAsFixed(1)}x more '
            'on weekends (${Formatters.currency(weekendAvg)}/day) than weekdays.',
        actionText: 'View details',
        tip:
            'Planning weekend activities in advance can help avoid impulse spending.',
      );
    }

    return null;
  }

  /// Check forecast for warnings
  Future<Insight?> _checkForecast(
    double totalExpenses,
    double consumptionExpenses,
    double monthlyIncome,
  ) async {
    if (monthlyIncome == 0) return null;

    final daysElapsed = Formatters.daysElapsedInMonth();
    final daysRemaining = Formatters.daysRemainingInMonth();

    if (daysElapsed == 0) return null;

    final dailyBurn = consumptionExpenses / daysElapsed;
    final projectedTotal = totalExpenses + (dailyBurn * daysRemaining);
    final projectedBalance = monthlyIncome - projectedTotal;

    if (projectedBalance < 0) {
      return Insight(
        type: InsightType.forecastWarning,
        severity: InsightSeverity.critical,
        title: 'Deficit Warning',
        description:
            'At this rate, you\'ll overspend by ${Formatters.currency(-projectedBalance)} this month.',
        actionText: 'Reduce spending',
        tip:
            'Look for one variable expense you can cut this week (e.g., dining out).',
      );
    } else if (projectedBalance < monthlyIncome * 0.1) {
      return Insight(
        type: InsightType.forecastWarning,
        severity: InsightSeverity.warning,
        title: 'Tight Month Ahead',
        description:
            'You\'ll have only ${Formatters.currency(projectedBalance)} left at month-end.',
        actionText: 'View forecast',
        tip: daysRemaining > 0
            ? 'Try to limit daily spending to ${Formatters.currency(projectedBalance / daysRemaining)} for the rest of the month.'
            : 'Watch variable outflows closely over the final hours of this month.',
      );
    }

    return null;
  }

  /// Compare month-to-date consumption against same span in prior month.
  Insight? _checkMonthOverMonth(
    double currentMtdSpend,
    double prevMonthMtdSpend,
  ) {
    if (prevMonthMtdSpend <= 0 || currentMtdSpend <= 0) return null;
    final deltaPct = ((currentMtdSpend - prevMonthMtdSpend) / prevMonthMtdSpend) * 100;
    if (deltaPct.abs() < 12) return null;

    if (deltaPct > 0) {
      return Insight(
        type: InsightType.monthOverMonth,
        severity: deltaPct >= 30 ? InsightSeverity.warning : InsightSeverity.info,
        title: 'Spending Up ${deltaPct.round()}% vs Last Month',
        description:
            'Month-to-date living spend (${Formatters.currency(currentMtdSpend)}) is '
            '${Formatters.currency(currentMtdSpend - prevMonthMtdSpend)} higher than this point last month (${Formatters.currency(prevMonthMtdSpend)}).',
        actionText: 'View details',
        tip: 'Compare your top 2 categories against last month in the ledger to spot where lifestyle inflation crept in.',
      );
    } else {
      return Insight(
        type: InsightType.monthOverMonth,
        severity: InsightSeverity.info,
        title: 'Spending Down ${deltaPct.abs().round()}% vs Last Month',
        description:
            'You\'ve reduced living spend by ${Formatters.currency(prevMonthMtdSpend - currentMtdSpend)} '
            'compared to the same point last month.',
        actionText: 'View details',
        tip: 'Consider sweeping this saved surplus directly into an investment or savings goal.',
      );
    }
  }

  /// Evaluate wealth allocation (investments, savings, and goals).
  Insight? _checkCapitalVelocity(
    double effectiveIncome,
    double consumptionSpend,
    double capitalAllocated,
  ) {
    if (capitalAllocated <= 0 && effectiveIncome <= 0) return null;

    if (capitalAllocated > 0) {
      final shareText = effectiveIncome > 0
          ? ' (${(capitalAllocated / effectiveIncome * 100).clamp(0, 100).round()}% of inflow)'
          : '';
      return Insight(
        type: InsightType.goalProgress,
        severity: InsightSeverity.info,
        title: 'Wealth Building Active',
        description:
            'You allocated ${Formatters.currency(capitalAllocated)}$shareText to savings, investments, or goals this month without distorting your living spend.',
        tip: 'Automating transfers on salary day locks in consistency before variable spending kicks in.',
      );
    }

    if (effectiveIncome > 0 && consumptionSpend > 0) {
      final retainedRatio = (effectiveIncome - consumptionSpend) / effectiveIncome;
      if (retainedRatio < 0.15) {
        return Insight(
          type: InsightType.goalProgress,
          severity: InsightSeverity.warning,
          title: 'Low Capital Retention',
          description:
              'Your retained buffer is currently ${(retainedRatio * 100).clamp(-100, 100).round()}% of income with no logged savings or investments this month.',
          tip: 'Target channeling at least 20% of inflow toward an emergency buffer or SIP.',
        );
      }
    }

    return null;
  }
}

/// Provider for insights engine
final insightsEngineProvider = Provider<InsightsEngine>((ref) {
  final db = ref.watch(databaseProvider);
  return InsightsEngine(db);
});

/// Provider for current insights
final insightsProvider = FutureProvider<List<Insight>>((ref) async {
  final engine = ref.watch(insightsEngineProvider);
  return engine.generateDailyInsights();
});

/// Provider for the comprehensive Financial Health & 50/30/20 report
final financialHealthProvider = FutureProvider<FinancialHealthReport>((ref) async {
  final engine = ref.watch(insightsEngineProvider);
  final accountSummary = ref.watch(accountBalanceSummaryProvider);
  return engine.generateHealthReport(liquidReserve: accountSummary.totalLiquid);
});

