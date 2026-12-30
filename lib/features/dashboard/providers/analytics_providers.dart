import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/database/database.dart';
import '../../../core/providers/app_state_provider.dart';
import '../../transactions/services/transaction_classifier.dart';
import 'dashboard_providers.dart';

/// Monthly cashflow breakdown separating consumption spending from capital
/// allocations (savings, investments, goal contributions).
class MonthlyCashflowPoint {
  final DateTime month;
  final String shortLabel;
  final String fullLabel;
  final double income;
  final double consumptionExpenses;
  final double capitalAllocations;

  const MonthlyCashflowPoint({
    required this.month,
    required this.shortLabel,
    required this.fullLabel,
    required this.income,
    required this.consumptionExpenses,
    required this.capitalAllocations,
  });

  double get netSurplus => income - consumptionExpenses - capitalAllocations;

  double get totalRetained =>
      math.max(0.0, income - consumptionExpenses);

  double get savingsRatePct => income > 0
      ? ((income - consumptionExpenses) / income * 100).clamp(-100.0, 100.0)
      : 0.0;

  bool get hasActivity =>
      income > 0 || consumptionExpenses > 0 || capitalAllocations > 0;
}

class CashflowSeriesSummary {
  final List<MonthlyCashflowPoint> points;
  final double avgIncome;
  final double avgSpend;
  final double avgCapital;
  final double? momSpendDeltaPct;
  final double avgSavingsRatePct;

  const CashflowSeriesSummary({
    required this.points,
    required this.avgIncome,
    required this.avgSpend,
    required this.avgCapital,
    required this.momSpendDeltaPct,
    required this.avgSavingsRatePct,
  });

  bool get hasAnyActivity => points.any((p) => p.hasActivity);
}

/// Pure helper computing a 6-month (or [monthsBack]) cashflow summary.
CashflowSeriesSummary computeCashflowSummary(
  List<Transaction> transactions,
  Map<int, Category> categoryMap, {
  DateTime? anchorMonth,
  int monthsBack = 6,
}) {
  final anchor = anchorMonth ?? DateTime.now();
  final baseMonth = DateTime(anchor.year, anchor.month, 1);

  final Map<DateTime, ({double inc, double spend, double capital})> buckets = {};
  final List<DateTime> orderedMonths = [];
  for (int i = monthsBack - 1; i >= 0; i--) {
    final m = DateTime(baseMonth.year, baseMonth.month - i, 1);
    orderedMonths.add(m);
    buckets[m] = (inc: 0.0, spend: 0.0, capital: 0.0);
  }

  final earliestMonth = orderedMonths.first;
  final nextMonthAfterEnd = DateTime(baseMonth.year, baseMonth.month + 1, 1);

  for (final tx in transactions) {
    if (tx.timestamp.isBefore(earliestMonth) ||
        !tx.timestamp.isBefore(nextMonthAfterEnd)) {
      continue;
    }
    if (TransactionClassifier.isTransfer(tx)) continue;

    final monthKey = DateTime(tx.timestamp.year, tx.timestamp.month, 1);
    final cur = buckets[monthKey];
    if (cur == null) continue;

    if (tx.type == 'income') {
      buckets[monthKey] = (
        inc: cur.inc + tx.amount,
        spend: cur.spend,
        capital: cur.capital,
      );
    } else {
      final cat = categoryMap[tx.categoryId];
      if (TransactionClassifier.isCapitalAllocation(tx, cat)) {
        buckets[monthKey] = (
          inc: cur.inc,
          spend: cur.spend,
          capital: cur.capital + tx.amount,
        );
      } else {
        buckets[monthKey] = (
          inc: cur.inc,
          spend: cur.spend + tx.amount,
          capital: cur.capital,
        );
      }
    }
  }

  final shortFmt = DateFormat('MMM');
  final fullFmt = DateFormat('MMM yyyy');

  final points = orderedMonths.map((m) {
    final b = buckets[m]!;
    return MonthlyCashflowPoint(
      month: m,
      shortLabel: shortFmt.format(m),
      fullLabel: fullFmt.format(m),
      income: b.inc,
      consumptionExpenses: b.spend,
      capitalAllocations: b.capital,
    );
  }).toList();

  final activePoints = points.where((p) => p.hasActivity).toList();
  final divisor = activePoints.isEmpty ? 1 : activePoints.length;
  final avgIncome =
      activePoints.fold<double>(0, (s, p) => s + p.income) / divisor;
  final avgSpend =
      activePoints.fold<double>(0, (s, p) => s + p.consumptionExpenses) /
      divisor;
  final avgCapital =
      activePoints.fold<double>(0, (s, p) => s + p.capitalAllocations) /
      divisor;

  final totalActiveIncome = activePoints.fold<double>(0, (s, p) => s + p.income);
  final totalActiveSpend =
      activePoints.fold<double>(0, (s, p) => s + p.consumptionExpenses);
  final avgSavingsRatePct = totalActiveIncome > 0
      ? ((totalActiveIncome - totalActiveSpend) / totalActiveIncome * 100)
          .clamp(-100.0, 100.0)
      : 0.0;

  double? momSpendDeltaPct;
  if (points.length >= 2) {
    final currentSpend = points.last.consumptionExpenses;
    final prevSpend = points[points.length - 2].consumptionExpenses;
    if (prevSpend > 0) {
      momSpendDeltaPct = ((currentSpend - prevSpend) / prevSpend) * 100;
    }
  }

  return CashflowSeriesSummary(
    points: points,
    avgIncome: avgIncome,
    avgSpend: avgSpend,
    avgCapital: avgCapital,
    momSpendDeltaPct: momSpendDeltaPct,
    avgSavingsRatePct: avgSavingsRatePct,
  );
}

/// Live 6-month Cashflow & Capital Allocation stream provider.
final monthlyCashflowProvider = StreamProvider<CashflowSeriesSummary>((
  ref,
) async* {
  final db = ref.watch(databaseProvider);
  ref.watch(categoriesProvider);

  final now = DateTime.now();
  final start = DateTime(now.year, now.month - 5, 1);
  final end = DateTime(now.year, now.month + 1, 0, 23, 59, 59, 999);

  final query = db.select(db.transactions)
    ..where((t) => t.timestamp.isBetweenValues(start, end));

  await for (final transactions in query.watch()) {
    final categories = await db.select(db.categories).get();
    final categoryMap = {for (final c in categories) c.id: c};
    yield computeCashflowSummary(transactions, categoryMap, anchorMonth: now);
  }
});

/// Weekday behavioral velocity bucket (ISO weekday 1 = Mon .. 7 = Sun).
class WeekdayBucket {
  final int weekday;
  final String shortLabel;
  final String fullLabel;
  final double totalAmount;
  final double avgAmount;
  final int transactionCount;
  final int calendarDayOccurrences;

  const WeekdayBucket({
    required this.weekday,
    required this.shortLabel,
    required this.fullLabel,
    required this.totalAmount,
    required this.avgAmount,
    required this.transactionCount,
    required this.calendarDayOccurrences,
  });

  bool get isWeekend => weekday == DateTime.saturday || weekday == DateTime.sunday;
}

class WeekdayVelocityStats {
  final List<WeekdayBucket> buckets;
  final String transactionType;
  final double totalAmount;
  final double weekdayAvg;
  final double weekendAvg;
  final WeekdayBucket? peakBucket;
  final double? weekendToWeekdayRatio;

  const WeekdayVelocityStats({
    required this.buckets,
    required this.transactionType,
    required this.totalAmount,
    required this.weekdayAvg,
    required this.weekendAvg,
    required this.peakBucket,
    required this.weekendToWeekdayRatio,
  });

  bool get hasData => totalAmount > 0;
}

const _weekdayShortLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _weekdayFullLabels = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

WeekdayVelocityStats computeWeekdayVelocity(
  List<Transaction> transactions,
  Map<int, Category> categoryMap, {
  required DateTime start,
  required DateTime end,
  required String transactionType,
  DateTime? referenceNow,
}) {
  final now = referenceNow ?? DateTime.now();
  final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
  final effectiveEnd = end.isAfter(todayEnd) ? todayEnd : end;

  // Count how many calendar instances of each weekday occur in the period
  // (capped at today for ongoing periods, or derived from transaction span for allTime).
  final Map<int, int> occurrences = {for (int d = 1; d <= 7; d++) d: 0};
  final spanStart = start.year < 2010 && transactions.isNotEmpty
      ? transactions
          .map((t) => t.timestamp)
          .reduce((a, b) => a.isBefore(b) ? a : b)
      : start;
  var cursor = DateTime(spanStart.year, spanStart.month, spanStart.day);
  final endDay = DateTime(
    effectiveEnd.year,
    effectiveEnd.month,
    effectiveEnd.day,
  );
  if (!cursor.isAfter(endDay)) {
    final totalDays = endDay.difference(cursor).inDays.clamp(0, 3660);
    for (int i = 0; i <= totalDays; i++) {
      final wd = cursor.weekday;
      occurrences[wd] = (occurrences[wd] ?? 0) + 1;
      cursor = cursor.add(const Duration(days: 1));
    }
  }

  final Map<int, double> totals = {for (int d = 1; d <= 7; d++) d: 0.0};
  final Map<int, int> counts = {for (int d = 1; d <= 7; d++) d: 0};

  for (final tx in transactions) {
    if (tx.type != transactionType) continue;
    if (TransactionClassifier.isTransfer(tx)) continue;
    if (tx.timestamp.isBefore(start) || tx.timestamp.isAfter(end)) continue;

    final cat = categoryMap[tx.categoryId];
    if (transactionType == 'expense' &&
        TransactionClassifier.isExcludedFromExpenses(tx, cat)) {
      continue;
    }

    final wd = tx.timestamp.weekday;
    totals[wd] = (totals[wd] ?? 0) + tx.amount;
    counts[wd] = (counts[wd] ?? 0) + 1;
  }

  final buckets = List.generate(7, (idx) {
    final wd = idx + 1;
    final total = totals[wd] ?? 0.0;
    final occ = math.max(1, occurrences[wd] ?? 1);
    return WeekdayBucket(
      weekday: wd,
      shortLabel: _weekdayShortLabels[idx],
      fullLabel: _weekdayFullLabels[idx],
      totalAmount: total,
      avgAmount: total / occ,
      transactionCount: counts[wd] ?? 0,
      calendarDayOccurrences: occurrences[wd] ?? 0,
    );
  });

  final grandTotal = buckets.fold<double>(0, (s, b) => s + b.totalAmount);

  final weekdayTotal = buckets
      .where((b) => !b.isWeekend)
      .fold<double>(0, (s, b) => s + b.totalAmount);
  final weekdayOcc = buckets
      .where((b) => !b.isWeekend)
      .fold<int>(0, (s, b) => s + b.calendarDayOccurrences);
  final weekdayAvg = weekdayOcc > 0 ? weekdayTotal / weekdayOcc : 0.0;

  final weekendTotal = buckets
      .where((b) => b.isWeekend)
      .fold<double>(0, (s, b) => s + b.totalAmount);
  final weekendOcc = buckets
      .where((b) => b.isWeekend)
      .fold<int>(0, (s, b) => s + b.calendarDayOccurrences);
  final weekendAvg = weekendOcc > 0 ? weekendTotal / weekendOcc : 0.0;

  WeekdayBucket? peakBucket;
  for (final b in buckets) {
    if (b.avgAmount > 0 &&
        (peakBucket == null || b.avgAmount > peakBucket.avgAmount)) {
      peakBucket = b;
    }
  }

  final ratio = (weekdayAvg > 0 && weekendAvg > 0)
      ? weekendAvg / weekdayAvg
      : null;

  return WeekdayVelocityStats(
    buckets: buckets,
    transactionType: transactionType,
    totalAmount: grandTotal,
    weekdayAvg: weekdayAvg,
    weekendAvg: weekendAvg,
    peakBucket: peakBucket,
    weekendToWeekdayRatio: ratio,
  );
}

/// Live Weekday Velocity stream reactive to dashboard date range & tx type.
final weekdayVelocityProvider = StreamProvider<WeekdayVelocityStats>((
  ref,
) async* {
  final db = ref.watch(databaseProvider);
  final range = ref.watch(dateRangeProvider);
  final transactionType = ref.watch(dashboardTransactionTypeProvider);
  ref.watch(categoriesProvider);

  final query = db.select(db.transactions)
    ..where(
      (t) =>
          t.type.equals(transactionType) &
          t.timestamp.isBetweenValues(range.start, range.end),
    );

  await for (final transactions in query.watch()) {
    final categories = await db.select(db.categories).get();
    final categoryMap = {for (final c in categories) c.id: c};
    yield computeWeekdayVelocity(
      transactions,
      categoryMap,
      start: range.start,
      end: range.end,
      transactionType: transactionType,
    );
  }
});
