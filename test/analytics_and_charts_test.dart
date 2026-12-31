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
import 'package:money_manager/features/budget/widgets/budget_analytics_card.dart';
import 'package:money_manager/features/budget/widgets/budget_summary_card.dart';
import 'package:money_manager/features/dashboard/providers/analytics_providers.dart';
import 'package:money_manager/features/dashboard/providers/dashboard_providers.dart';
import 'package:money_manager/features/dashboard/widgets/analytics_card.dart';
import 'package:money_manager/features/dashboard/widgets/cashflow_comparison_chart.dart';
import 'package:money_manager/features/dashboard/widgets/chart_drilldown_sheet.dart';
import 'package:money_manager/features/dashboard/widgets/weekday_velocity_chart.dart';
import 'package:money_manager/features/insights/screens/insights_screen.dart';
import 'package:money_manager/features/insights/services/insights_engine.dart';
import 'package:money_manager/features/networth/screens/net_worth_screen.dart';
import 'package:money_manager/features/networth/widgets/net_worth_analytics_card.dart';
import 'package:money_manager/features/transactions/screens/add_transaction_screen.dart';
import 'package:money_manager/features/transactions/screens/all_transactions_screen.dart';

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
            timestamp: DateTime(now.year, now.month, now.day, 1),
            note: const Value('Lunch'),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 4200,
            type: 'expense',
            categoryId: shopping.id,
            timestamp: DateTime(now.year, now.month, now.day, 2),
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

    testWidgets(
      'BudgetAnalyticsCard switches cleanly between vs Actual (All & At Risk) and Pool Allocation donut',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final budgetStats = BudgetStats(
          totalBudget: 25000,
          totalSpent: 21500,
          daysRemaining: 8,
          categoryStats: [
            CategoryBudgetStats(
              id: 1,
              name: 'Food & Dining',
              icon: 'restaurant',
              budget: 8000,
              spent: 9200, // over budget
            ),
            CategoryBudgetStats(
              id: 2,
              name: 'Shopping',
              icon: 'shopping_bag',
              budget: 7000,
              spent: 6000, // near limit (85%)
            ),
            CategoryBudgetStats(
              id: 3,
              name: 'Transport',
              icon: 'directions_car',
              budget: 5000,
              spent: 3300, // safe
            ),
            CategoryBudgetStats(
              id: 4,
              name: 'Utilities',
              icon: 'bolt',
              budget: 5000,
              spent: 3000, // safe
            ),
          ],
          periodLabel: 'This Month',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              userSettingsProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: BudgetAnalyticsCard(stats: budgetStats),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Budget Analytics'), findsOneWidget);
        expect(find.text('All (4)'), findsOneWidget);
        expect(find.text('At Risk (2)'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('At Risk (2)'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Pool'));
        await tester.pumpAndSettle();
        expect(find.text('Budget Pool'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'NetWorthScreen renders NetWorthAnalyticsCard Trajectory, Asset Mix, Solvency, and Cashflow charts cleanly',
      (tester) async {
        final salary = await categoryByName('Salary', type: 'income');
        final food = await categoryByName('Food & Dining', type: 'expense');
        final now = DateTime.now();

        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 90000,
            type: 'income',
            categoryId: salary.id,
            timestamp: DateTime(now.year, now.month - 1, 5),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 35000,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime(now.year, now.month - 1, 14),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 95000,
            type: 'income',
            categoryId: salary.id,
            timestamp: DateTime(now.year, now.month, 5),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 28000,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime(now.year, now.month, 10),
          ),
        );

        await db.into(db.assets).insert(
          AssetsCompanion.insert(
            name: 'Index Portfolio',
            type: 'investment',
            value: 350000,
            isLiability: const Value(false),
          ),
        );
        await db.into(db.assets).insert(
          AssetsCompanion.insert(
            name: 'Emergency Savings',
            type: 'savings',
            value: 150000,
            isLiability: const Value(false),
          ),
        );
        await db.into(db.assets).insert(
          AssetsCompanion.insert(
            name: 'Auto Loan',
            type: 'loan',
            value: 80000,
            isLiability: const Value(true),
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
              home: const NetWorthScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(NetWorthAnalyticsCard), findsOneWidget);
        expect(find.text('Wealth & Cashflow Analytics'), findsOneWidget);
        expect(find.text('1Y'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('1Y'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Switch to Asset Mix -> Asset Classes & Solvency Ratio
        await tester.tap(find.text('Asset Mix'));
        await tester.pumpAndSettle();
        expect(find.text('Asset Classes'), findsOneWidget);
        expect(find.text('Solvency Ratio'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Solvency Ratio'));
        await tester.pumpAndSettle();
        expect(find.text('Debt Ratio'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Switch to Cashflow
        await tester.tap(find.text('Cashflow'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Surplus Months'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    test(
      'drillDownTransactionsProvider supports onlyCapitalAllocations for savings/investment bars',
      () async {
        final salary = await categoryByName('Salary', type: 'income');
        final food = await categoryByName('Food & Dining', type: 'expense');
        final invest = await categoryByName('Investments', type: 'expense');
        final now = DateTime.now();

        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 80000,
            type: 'income',
            categoryId: salary.id,
            note: const Value('Monthly Salary'),
            timestamp: DateTime(now.year, now.month, 2),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 1200,
            type: 'expense',
            categoryId: food.id,
            note: const Value('Lunch'),
            timestamp: DateTime(now.year, now.month, 4),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 15000,
            type: 'expense',
            categoryId: invest.id,
            note: const Value('Index SIP'),
            timestamp: DateTime(now.year, now.month, 6),
          ),
        );

        final container = ProviderContainer(
          overrides: [databaseProvider.overrideWithValue(db)],
        );
        addTearDown(container.dispose);

        final monthStart = DateTime(now.year, now.month, 1);
        final monthEnd =
            DateTime(now.year, now.month + 1, 0, 23, 59, 59, 999);

        final consumption = await container.read(
          drillDownTransactionsProvider(
            DrillDownParams(
              start: monthStart,
              end: monthEnd,
              transactionType: 'expense',
              excludeNonConsumption: true,
            ),
          ).future,
        );
        expect(consumption.map((e) => e.transaction.note), ['Lunch']);

        final capitalOnly = await container.read(
          drillDownTransactionsProvider(
            DrillDownParams(
              start: monthStart,
              end: monthEnd,
              transactionType: 'expense',
              excludeNonConsumption: false,
              onlyCapitalAllocations: true,
            ),
          ).future,
        );
        expect(capitalOnly.map((e) => e.transaction.note), ['Index SIP']);
      },
    );

    testWidgets(
      'ChartDrillDownSheet shows mini-insights and deep-links to filtered AllTransactionsScreen, InsightsScreen, and AddTransactionScreen',
      (tester) async {
        final food = await categoryByName('Food & Dining', type: 'expense');
        final transport = await categoryByName('Transport', type: 'expense');
        final now = DateTime.now();

        await (db.update(db.categories)
              ..where((c) => c.id.equals(food.id)))
            .write(const CategoriesCompanion(monthlyBudget: Value(5000)));

        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 1800,
            type: 'expense',
            categoryId: food.id,
            note: const Value('Team Dinner'),
            timestamp: DateTime(now.year, now.month, 5, 19, 30),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 600,
            type: 'expense',
            categoryId: food.id,
            note: const Value('Bakery Run'),
            timestamp: DateTime(now.year, now.month, 7, 11, 0),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 950,
            type: 'expense',
            categoryId: transport.id,
            note: const Value('Metro Pass'),
            timestamp: DateTime(now.year, now.month, 8, 9, 0),
          ),
        );

        final monthStart = DateTime(now.year, now.month, 1);
        final monthEnd =
            DateTime(now.year, now.month + 1, 0, 23, 59, 59, 999);
        final params = DrillDownParams(
          categoryName: 'Food & Dining',
          start: monthStart,
          end: monthEnd,
          transactionType: 'expense',
          excludeNonConsumption: false,
        );

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1. Test View Category deep link to AllTransactionsScreen
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              userSettingsProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: Scaffold(
                body: ChartDrillDownSheet(
                  params: params,
                  budgetCeiling: 5000,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Avg/Tx: '), findsOneWidget);
        expect(find.text('Peak: '), findsOneWidget);
        expect(find.text('Budget: '), findsOneWidget);
        expect(find.text('View Category'), findsOneWidget);
        expect(find.text('Get Insights'), findsOneWidget);
        expect(find.text('Team Dinner'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('View Category'));
        await tester.pumpAndSettle();

        expect(find.byType(AllTransactionsScreen), findsOneWidget);
        expect(find.text('Team Dinner'), findsOneWidget);
        expect(find.text('Metro Pass'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pageBack();
        await tester.pumpAndSettle();

        // 2. Test Get Insights deep link to InsightsScreen
        await tester.tap(find.text('Get Insights'));
        await tester.pumpAndSettle();

        expect(find.byType(InsightsScreen), findsOneWidget);
        expect(find.text('Food & Dining Deep Dive'), findsOneWidget);
        expect(find.text('View Category Transactions'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pageBack();
        await tester.pumpAndSettle();

        // 3. Test tapping a row inside ChartDrillDownSheet opens AddTransactionScreen
        await tester.tap(find.text('Team Dinner'));
        await tester.pumpAndSettle();
        expect(find.byType(AddTransactionScreen), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'AllTransactionsScreen deep-links cleanly into Savings Goals pseudo-category',
      (tester) async {
        final invest = await categoryByName('Investments', type: 'expense');
        final food = await categoryByName('Food & Dining', type: 'expense');
        final now = DateTime.now();

        final goalId = await db.into(db.goals).insert(
          GoalsCompanion.insert(
            name: 'Emergency Reserve',
            targetAmount: 100000,
            deadline: DateTime(now.year + 1, now.month, 1),
          ),
        );

        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 5000,
            type: 'expense',
            categoryId: invest.id,
            goalId: Value(goalId),
            note: const Value('Goal Deposit'),
            timestamp: DateTime(now.year, now.month, 4),
          ),
        );
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 450,
            type: 'expense',
            categoryId: food.id,
            note: const Value('Street Taco'),
            timestamp: DateTime(now.year, now.month, 4),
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
              home: AllTransactionsScreen(
                initialMonth: DateTime(now.year, now.month),
                initialType: 'capital',
                initialCategoryName: 'Savings Goals',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Goal Deposit'), findsOneWidget);
        expect(find.text('Street Taco'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'BudgetAnalyticsCard Pool slice tap exposes deep links to drill-down and InsightsScreen',
      (tester) async {
        final stats = BudgetStats(
          totalBudget: 12000,
          totalSpent: 7500,
          daysRemaining: 8,
          categoryStats: [
            CategoryBudgetStats(
              id: 1,
              name: 'Food & Dining',
              icon: 'restaurant',
              budget: 5000,
              spent: 4200,
            ),
            CategoryBudgetStats(
              id: 2,
              name: 'Shopping',
              icon: 'shopping_bag',
              budget: 7000,
              spent: 3300,
            ),
          ],
          periodLabel: 'This Month',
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
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: BudgetAnalyticsCard(stats: stats),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Pool'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Food & Dining').last);
        await tester.pumpAndSettle();

        expect(find.text('Inspect Food & Dining'), findsOneWidget);
        expect(find.text('Ledger'), findsOneWidget);
        expect(find.text('Insights'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Insights'));
        await tester.pumpAndSettle();
        expect(find.byType(InsightsScreen), findsOneWidget);
        expect(find.text('Food & Dining Deep Dive'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'NetWorthAnalyticsCard Asset Mix slice filters My Assets & Liabilities list below',
      (tester) async {
        await db.into(db.assets).insert(
          AssetsCompanion.insert(
            name: 'Index Portfolio',
            type: 'investment',
            value: 350000,
            isLiability: const Value(false),
          ),
        );
        await db.into(db.assets).insert(
          AssetsCompanion.insert(
            name: 'Emergency Savings',
            type: 'savings',
            value: 150000,
            isLiability: const Value(false),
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
              home: const NetWorthScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Index Portfolio'), findsOneWidget);
        expect(find.text('Emergency Savings'), findsOneWidget);

        await tester.tap(find.text('Asset Mix'));
        await tester.pumpAndSettle();

        final assetMixLegend = find.descendant(
          of: find.byType(NetWorthAnalyticsCard),
          matching: find.text('Investments'),
        );
        await tester.ensureVisible(assetMixLegend);
        await tester.pumpAndSettle();
        await tester.tap(assetMixLegend);
        await tester.pumpAndSettle();
        expect(find.text('Filter Investments Below'), findsOneWidget);

        await tester.ensureVisible(find.text('Filter Investments Below'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Filter Investments Below'));
        await tester.pumpAndSettle();
        expect(find.text('Clear Investments Filter'), findsOneWidget);
        expect(find.text('Index Portfolio'), findsOneWidget);
        expect(find.text('Emergency Savings'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
