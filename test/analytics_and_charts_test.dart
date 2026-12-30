import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/providers/app_state_provider.dart';
import 'package:money_manager/core/theme/app_theme.dart';
import 'package:money_manager/features/budget/providers/budget_provider.dart';
import 'package:money_manager/features/budget/widgets/budget_summary_card.dart';
import 'package:money_manager/features/dashboard/providers/analytics_providers.dart';
import 'package:money_manager/features/dashboard/widgets/analytics_card.dart';
import 'package:money_manager/features/dashboard/widgets/cashflow_comparison_chart.dart';
import 'package:money_manager/features/dashboard/widgets/weekday_velocity_chart.dart';
import 'package:money_manager/features/insights/screens/insights_screen.dart';
import 'package:money_manager/features/insights/services/insights_engine.dart';

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.select(db.categories).get();
  });

  tearDown(() async {
    await db.close();
  });

  Future<Category> categoryByName(String name, {String? type}) async {
    final cats = await db.select(db.categories).get();
    return cats.firstWhere(
      (c) =>
          c.name.toLowerCase() == name.toLowerCase() &&
          (type == null || c.type == type),
    );
  }

  group('Analytics Computation & Insights Engine', () {
    test(
      'computeCashflowSummary separates income, living spend, capital allocations, and transfers across months',
      () async {
        final salary = await categoryByName('Salary', type: 'income');
        final food = await categoryByName('Food & Dining', type: 'expense');
        final invest = await categoryByName('Investments', type: 'expense');
        final anchor = DateTime(2026, 12, 15);

        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 100000,
            type: 'income',
            categoryId: salary.id,
            timestamp: DateTime(2026, 11, 5),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 40000,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime(2026, 11, 10),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 100000,
            type: 'income',
            categoryId: salary.id,
            timestamp: DateTime(2026, 12, 5),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 30000,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime(2026, 12, 8),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 25000,
            type: 'expense',
            categoryId: invest.id,
            timestamp: DateTime(2026, 12, 9),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 15000,
            type: 'transfer',
            categoryId: food.id,
            timestamp: DateTime(2026, 12, 12),
          ),
        );

        final txs = await db.select(db.transactions).get();
        final cats = await db.select(db.categories).get();
        final catMap = {for (final c in cats) c.id: c};

        final summary = computeCashflowSummary(
          txs,
          catMap,
          anchorMonth: anchor,
          monthsBack: 6,
        );

        expect(summary.points.length, 6);
        final nov = summary.points[4];
        final dec = summary.points[5];
        expect(nov.income, 100000);
        expect(nov.consumptionExpenses, 40000);
        expect(dec.income, 100000);
        expect(dec.consumptionExpenses, 30000);
        expect(dec.capitalAllocations, 25000);
        // MoM spend dropped from 40k -> 30k = -25%
        expect(summary.momSpendDeltaPct, closeTo(-25.0, 0.01));
        expect(summary.avgSavingsRatePct, closeTo(65.0, 0.01));
      },
    );

    test(
      'computeWeekdayVelocity highlights peak weekend spend and excludes capital allocations',
      () async {
        final food = await categoryByName('Food & Dining', type: 'expense');
        final savings = await categoryByName('Savings', type: 'expense');
        // Dec 14..20, 2026 (Mon Dec 14 -> Sun Dec 20)
        final start = DateTime(2026, 12, 14);
        final end = DateTime(2026, 12, 20, 23, 59, 59);

        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 500,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime(2026, 12, 15, 13), // Tue
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 3000,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime(2026, 12, 19, 20), // Sat
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 50000,
            type: 'expense',
            categoryId: savings.id,
            timestamp: DateTime(2026, 12, 14, 9), // Mon (excluded capital)
          ),
        );

        final txs = await db.select(db.transactions).get();
        final cats = await db.select(db.categories).get();
        final catMap = {for (final c in cats) c.id: c};

        final velocity = computeWeekdayVelocity(
          txs,
          catMap,
          start: start,
          end: end,
          transactionType: 'expense',
          referenceNow: DateTime(2026, 12, 20, 23),
        );

        expect(velocity.totalAmount, 3500);
        expect(velocity.peakBucket?.shortLabel, 'Sat');
        expect(velocity.peakBucket?.totalAmount, 3000);
        expect(velocity.weekendAvg, greaterThan(velocity.weekdayAvg));
        expect(velocity.weekendToWeekdayRatio, greaterThan(5.0));
      },
    );

    test(
      'InsightsEngine generateHealthReport computes 50/30/20 allocation, Health Score, and MoM + Wealth insights',
      () async {
        final salary = await categoryByName('Salary', type: 'income');
        final groceries = await categoryByName('Groceries', type: 'expense');
        final dining = await categoryByName('Food & Dining', type: 'expense');
        final invest = await categoryByName('Investments', type: 'expense');
        final now = DateTime.now();

        final existingSettings = await (db.select(db.userSettings)..limit(1)).getSingleOrNull();
        if (existingSettings != null) {
          await (db.update(db.userSettings)..where((s) => s.id.equals(existingSettings.id)))
              .write(const UserSettingsCompanion(monthlyIncome: Value(100000)));
        } else {
          await db.into(db.userSettings).insert(
            UserSettingsCompanion.insert(monthlyIncome: const Value(100000)),
          );
        }

        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 100000,
            type: 'income',
            categoryId: salary.id,
            timestamp: DateTime(now.year, now.month, 1, 10),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 40000,
            type: 'expense',
            categoryId: groceries.id,
            timestamp: DateTime(now.year, now.month, 2, 11),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 20000,
            type: 'expense',
            categoryId: dining.id,
            timestamp: DateTime(now.year, now.month, 3, 19),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 25000,
            type: 'expense',
            categoryId: invest.id,
            timestamp: DateTime(now.year, now.month, 4, 9),
          ),
        );

        final engine = InsightsEngine(db);
        final report = await engine.generateHealthReport(liquidReserve: 250000);

        expect(report.overallScore, inInclusiveRange(60, 100));
        expect(report.allocation.needsAmount, 40000);
        expect(report.allocation.wantsAmount, 20000);
        expect(report.allocation.wealthAmount, 40000); // 25k invest + 15k unallocated surplus
        expect(report.allocation.needsPct, closeTo(40.0, 0.5));
        expect(report.allocation.wantsPct, closeTo(20.0, 0.5));
        expect(report.allocation.wealthPct, closeTo(40.0, 0.5));
        expect(
          report.insights.any((i) => i.type == InsightType.goalProgress),
          isTrue,
        );
      },
    );
  });

  group('New Analytics & Insights Widgets', () {
    testWidgets(
      'AnalyticsCard renders all 5 chart views (Pie, Bar, Trend, Cashflow, Weekday) cleanly in dark mode',
      (tester) async {
        final salary = await categoryByName('Salary', type: 'income');
        final food = await categoryByName('Food & Dining', type: 'expense');
        final shopping = await categoryByName('Shopping', type: 'expense');
        final invest = await categoryByName('Investments', type: 'expense');
        final now = DateTime.now();

        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 50000,
            type: 'income',
            categoryId: salary.id,
            timestamp: DateTime(now.year, now.month, 1, 9),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 2500,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime(now.year, now.month, now.day, 12),
            note: const Value('Lunch'),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 4200,
            type: 'expense',
            categoryId: shopping.id,
            timestamp: DateTime(now.year, now.month, now.day, 18),
            note: const Value('Shoes'),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 10000,
            type: 'expense',
            categoryId: invest.id,
            timestamp: DateTime(now.year, now.month, 2, 10),
            note: const Value('Index ETF'),
          ),
        );

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const Scaffold(
                body: SingleChildScrollView(
                  padding: EdgeInsets.all(16),
                  child: AnalyticsCard(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Pie mode with donut center telemetry & leader pill
        expect(find.text('Spent'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Bar mode with benchmark pills
        await tester.tap(find.byIcon(Icons.bar_chart_rounded));
        await tester.pumpAndSettle();
        expect(find.textContaining('Top Category'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 3. Trend mode + switch Daily -> Cumulative
        await tester.tap(find.byIcon(Icons.show_chart_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Cumulative'), findsOneWidget);
        await tester.tap(find.text('Cumulative'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 4. Cashflow 6-Month Comparison mode
        await tester.tap(find.byIcon(Icons.stacked_bar_chart_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(CashflowComparisonChart), findsOneWidget);
        expect(find.text('Living Spend'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 5. Weekday Velocity mode + Avg/Day vs Total switch
        await tester.tap(find.byIcon(Icons.calendar_view_week_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(WeekdayVelocityChart), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        await tester.tap(find.text('Total'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'InsightsScreen and BudgetSummaryCard render visual score gauge, 50/30/20 chart, and pace marker without overflow',
      (tester) async {
        final salary = await categoryByName('Salary', type: 'income');
        final food = await categoryByName('Food & Dining', type: 'expense');
        final now = DateTime.now();

        final existing = await (db.select(db.userSettings)..limit(1)).getSingleOrNull();
        if (existing != null) {
          await (db.update(db.userSettings)..where((s) => s.id.equals(existing.id)))
              .write(const UserSettingsCompanion(monthlyIncome: Value(80000)));
        } else {
          await db.into(db.userSettings).insert(
            UserSettingsCompanion.insert(monthlyIncome: const Value(80000)),
          );
        }
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 80000,
            type: 'income',
            categoryId: salary.id,
            timestamp: DateTime(now.year, now.month, 1, 9),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 12000,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime(now.year, now.month, 2, 13),
          ),
        );

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              userSettingsProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const InsightsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Financial Health Score'), findsOneWidget);
        expect(find.text('50 / 30 / 20 Allocation Benchmark'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.scrollUntilVisible(
          find.text('6-Month Cashflow & Retention'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('6-Month Cashflow & Retention'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'BudgetSummaryCard renders pace indicator and remaining metrics cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              userSettingsProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: BudgetSummaryCard(
                    stats: BudgetStats(
                      totalBudget: 25000,
                      totalSpent: 12000,
                      daysRemaining: 10,
                      categoryStats: const [],
                      periodLabel: 'This Month',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('budget used'), findsOneWidget);
        expect(find.textContaining('Month elapsed:'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
