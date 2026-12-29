import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/providers/app_state_provider.dart';
import 'package:money_manager/features/budget/providers/budget_provider.dart';
import 'package:money_manager/features/dashboard/providers/dashboard_providers.dart';
import 'package:money_manager/features/insights/services/insights_engine.dart';
import 'package:money_manager/features/transactions/screens/all_transactions_screen.dart';
import 'package:money_manager/features/transactions/services/transaction_classifier.dart';

Future<T> waitForStreamProvider<T>(
  ProviderContainer container,
  StreamProvider<T> provider,
) {
  final current = container.read(provider);
  if (current.hasValue) return Future.value(current.requireValue);
  final completer = Completer<T>();
  final sub = container.listen<AsyncValue<T>>(provider, (_, next) {
    if (next.hasValue && !completer.isCompleted) {
      completer.complete(next.requireValue);
    } else if (next.hasError && !completer.isCompleted) {
      completer.completeError(next.error!, next.stackTrace);
    }
  }, fireImmediately: true);
  return completer.future.whenComplete(sub.close);
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    // Ensure seed initialization has finished
    await db.select(db.categories).get();
  });

  tearDown(() async {
    container.dispose();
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

  Future<void> setMonthlyIncome(double income) async {
    final existing = await db.select(db.userSettings).getSingleOrNull();
    if (existing != null) {
      await (db.update(db.userSettings)..where((s) => s.id.equals(existing.id)))
          .write(UserSettingsCompanion(monthlyIncome: Value(income)));
    } else {
      await db.into(db.userSettings).insert(
        UserSettingsCompanion.insert(monthlyIncome: Value(income)),
      );
    }
  }

  group('TransactionClassifier & Schema v13 Defaults', () {
    test('seeds Savings and Investments expense categories as excluded while keeping income Investment unexcluded', () async {
      final savings = await categoryByName('Savings', type: 'expense');
      final investments = await categoryByName('Investments', type: 'expense');
      final incomeInvestment = await categoryByName('Investment', type: 'income');
      final food = await categoryByName('Food & Dining', type: 'expense');

      expect(db.schemaVersion, 13);
      expect(savings.excludeFromExpenses, isTrue);
      expect(investments.excludeFromExpenses, isTrue);
      expect(incomeInvestment.excludeFromExpenses, isFalse);
      expect(food.excludeFromExpenses, isFalse);

      expect(TransactionClassifier.isCapitalCategory(savings), isTrue);
      expect(TransactionClassifier.isCapitalCategory(investments), isTrue);
      expect(TransactionClassifier.isCapitalCategory(incomeInvestment), isFalse);
      expect(TransactionClassifier.isCapitalCategory(food), isFalse);
    });

    test('classifies consumption, savings, investments, goals, transfers, and manual exclusions accurately', () async {
      final food = await categoryByName('Food & Dining', type: 'expense');
      final savings = await categoryByName('Savings', type: 'expense');
      final investments = await categoryByName('Investments', type: 'expense');
      final now = DateTime.now();

      final regularId = await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          amount: 450,
          type: 'expense',
          categoryId: food.id,
          timestamp: now,
          note: const Value('Lunch'),
        ),
      );
      final flaggedId = await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          amount: 5000,
          type: 'expense',
          categoryId: food.id,
          timestamp: now,
          note: const Value('FD Deposit'),
          excludeFromExpenses: const Value(true),
        ),
      );
      final sipId = await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          amount: 10000,
          type: 'expense',
          categoryId: investments.id,
          timestamp: now,
          note: const Value('Nifty SIP'),
          excludeFromExpenses: const Value(true),
        ),
      );
      final goalId = await db.into(db.goals).insert(
        GoalsCompanion.insert(
          name: 'Emergency Fund',
          targetAmount: 100000,
          deadline: now.add(const Duration(days: 180)),
        ),
      );
      final goalDepositId = await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          amount: 3000,
          type: 'expense',
          categoryId: savings.id,
          goalId: Value(goalId),
          timestamp: now,
          note: const Value('Monthly Goal Deposit'),
        ),
      );
      final transferId = await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          amount: 8000,
          type: 'transfer',
          categoryId: food.id,
          timestamp: now,
          note: const Value('Credit Card Bill Payment'),
        ),
      );

      final all = await db.select(db.transactions).get();
      Transaction byId(int id) => all.firstWhere((t) => t.id == id);

      expect(TransactionClassifier.isConsumptionExpense(byId(regularId), food), isTrue);
      expect(TransactionClassifier.nonExpenseBadgeLabel(byId(regularId), food), isNull);

      expect(TransactionClassifier.isConsumptionExpense(byId(flaggedId), food), isFalse);
      expect(TransactionClassifier.isExcludedFromExpenses(byId(flaggedId), food), isTrue);
      expect(TransactionClassifier.nonExpenseBadgeLabel(byId(flaggedId), food), 'Excluded');

      expect(TransactionClassifier.isConsumptionExpense(byId(sipId), investments), isFalse);
      expect(TransactionClassifier.isCapitalAllocation(byId(sipId), investments), isTrue);
      expect(TransactionClassifier.nonExpenseBadgeLabel(byId(sipId), investments), 'Investment');

      expect(TransactionClassifier.isCapitalAllocation(byId(goalDepositId), savings), isTrue);
      expect(TransactionClassifier.nonExpenseBadgeLabel(byId(goalDepositId), savings), 'Goal Deposit');

      expect(TransactionClassifier.isTransfer(byId(transferId)), isTrue);
      expect(TransactionClassifier.isCapitalAllocation(byId(transferId), food), isFalse);
      expect(TransactionClassifier.isExcludedFromExpenses(byId(transferId), food), isTrue);
      expect(TransactionClassifier.nonExpenseBadgeLabel(byId(transferId), food), 'Transfer');
    });
  });

  group('Dashboard, Insights & Budget Exclusions', () {
    test('dashboardStatsProvider separates consumptionExpenses, excludes transfers, fixes savingsRate, and cleans categoryBreakdown', () async {
      final now = DateTime.now();
      final midMonth = DateTime(now.year, now.month, now.day, 12);

      final salary = await categoryByName('Salary', type: 'income');
      final food = await categoryByName('Food & Dining', type: 'expense');
      final shopping = await categoryByName('Shopping', type: 'expense');
      final investments = await categoryByName('Investments', type: 'expense');
      final savings = await categoryByName('Savings', type: 'expense');

      final goalId = await db.into(db.goals).insert(
        GoalsCompanion.insert(
          name: 'Travel Fund',
          targetAmount: 50000,
          deadline: now.add(const Duration(days: 90)),
        ),
      );

      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 100000,
        type: 'income',
        categoryId: salary.id,
        timestamp: midMonth,
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 20000,
        type: 'expense',
        categoryId: food.id,
        timestamp: midMonth,
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 30000,
        type: 'expense',
        categoryId: investments.id,
        timestamp: midMonth,
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 10000,
        type: 'expense',
        categoryId: savings.id,
        timestamp: midMonth,
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 5000,
        type: 'expense',
        categoryId: savings.id,
        goalId: Value(goalId),
        timestamp: midMonth,
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 5000,
        type: 'expense',
        categoryId: shopping.id,
        excludeFromExpenses: const Value(true),
        timestamp: midMonth,
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 8000,
        type: 'transfer',
        categoryId: food.id,
        timestamp: midMonth,
      ));

      container.read(dashboardDateFilterProvider.notifier).state = DashboardDateFilter.thisMonth;
      final stats = await waitForStreamProvider(container, dashboardStatsProvider);

      expect(stats.totalIncome, 100000);
      expect(stats.consumptionExpenses, 20000);
      expect(stats.capitalAllocations, 50000);
      expect(stats.totalExpenses, 70000); // transfers skipped
      expect(stats.balance, 30000); // liquid cash remaining
      expect(stats.savingsRate, 80); // (100000 - 20000) / 100000
      expect(stats.categoryBreakdown.keys.toList(), ['Food & Dining']);
      expect(stats.categoryBreakdown['Food & Dining'], 20000);

      final range = container.read(dateRangeProvider);
      final drillDown = await container.read(
        drillDownTransactionsProvider(
          DrillDownParams(
            start: range.start,
            end: range.end,
            transactionType: 'expense',
          ),
        ).future,
      );
      expect(drillDown.length, 1);
      expect(drillDown.first.category?.name, 'Food & Dining');
    });

    test('InsightsEngine ignores Investments/Savings and flagged transactions for spending alerts', () async {
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));
      final monthDay1 = DateTime(now.year, now.month, 1, 9);

      await setMonthlyIncome(100000);

      final food = await categoryByName('Food & Dining', type: 'expense');
      final transport = await categoryByName('Transport', type: 'expense');
      final shopping = await categoryByName('Shopping', type: 'expense');
      final investments = await categoryByName('Investments', type: 'expense');
      final consumptionTs = yesterday.month == now.month ? yesterday : monthDay1;

      await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          amount: 1000,
          type: 'expense',
          categoryId: food.id,
          timestamp: consumptionTs,
          note: const Value('Groceries'),
        ),
      );
      await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          amount: 1000,
          type: 'expense',
          categoryId: transport.id,
          timestamp: consumptionTs,
          note: const Value('Metro'),
        ),
      );
      await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          amount: 1000,
          type: 'expense',
          categoryId: shopping.id,
          timestamp: consumptionTs,
          note: const Value('Books'),
        ),
      );
      await db.into(db.transactions).insert(
        TransactionsCompanion.insert(
          amount: 70000,
          type: 'expense',
          categoryId: investments.id,
          excludeFromExpenses: const Value(true),
          timestamp: now,
          note: const Value('Zerodha SIP'),
        ),
      );

      final insights = await InsightsEngine(db).generateDailyInsights();
      expect(
        insights.where((i) =>
            i.type == InsightType.spendingSpike ||
            i.type == InsightType.categoryDominance ||
            i.type == InsightType.budgetOverrun),
        isEmpty,
      );
    });

    test('budgetStatsProvider excludes capital categories and excluded consumption entries', () async {
      final now = DateTime.now();
      final midMonth = DateTime(now.year, now.month, now.day, 10);
      final food = await categoryByName('Food & Dining', type: 'expense');
      final investments = await categoryByName('Investments', type: 'expense');

      await (db.update(db.categories)..where((c) => c.id.equals(food.id)))
          .write(const CategoriesCompanion(monthlyBudget: Value(10000)));
      await (db.update(db.categories)..where((c) => c.id.equals(investments.id)))
          .write(const CategoriesCompanion(monthlyBudget: Value(25000)));

      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 2500,
        type: 'expense',
        categoryId: food.id,
        timestamp: midMonth,
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 4000,
        type: 'expense',
        categoryId: food.id,
        excludeFromExpenses: const Value(true),
        timestamp: midMonth,
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 20000,
        type: 'expense',
        categoryId: investments.id,
        timestamp: midMonth,
      ));

      final stats = await waitForStreamProvider(container, budgetStatsProvider);
      expect(stats.categoryStats.length, 1);
      expect(stats.categoryStats.first.name, 'Food & Dining');
      expect(stats.categoryStats.first.spent, 2500);
      expect(stats.totalBudget, 10000);
    });
  });

  group('AllTransactionsScreen Month-Wise & Exclusion Filter UI', () {
    Future<void> tapChip(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('supports Expenses vs Savings & Inv. tabs, Hide toggle, and Month switching without overflow', (tester) async {
      final now = DateTime.now();
      final prevMonth = DateTime(now.year, now.month - 1, 15, 11);
      final currTime = DateTime(now.year, now.month, now.day, 11);

      final food = await categoryByName('Food & Dining', type: 'expense');
      final shopping = await categoryByName('Shopping', type: 'expense');
      final investments = await categoryByName('Investments', type: 'expense');
      final salary = await categoryByName('Salary', type: 'income');

      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 600,
        type: 'expense',
        categoryId: food.id,
        timestamp: currTime,
        note: const Value('CurrLunch'),
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 15000,
        type: 'expense',
        categoryId: investments.id,
        excludeFromExpenses: const Value(true),
        timestamp: currTime,
        note: const Value('CurrSIP'),
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 250,
        type: 'expense',
        categoryId: shopping.id,
        excludeFromExpenses: const Value(true),
        timestamp: currTime,
        note: const Value('CurrFlaggedItem'),
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 50000,
        type: 'income',
        categoryId: salary.id,
        timestamp: currTime,
        note: const Value('CurrSalary'),
      ));
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
        amount: 1200,
        type: 'expense',
        categoryId: food.id,
        timestamp: prevMonth,
        note: const Value('PrevMonthGroceries'),
      ));

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: AllTransactionsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Defaults to Current Month: current month items visible, previous month hidden
      expect(find.text('CurrLunch'), findsOneWidget);
      expect(find.text('CurrSIP'), findsOneWidget);
      expect(find.text('CurrSalary'), findsOneWidget);
      expect(find.text('PrevMonthGroceries'), findsNothing);

      // Tap Expenses tab -> strictly consumption only
      await tapChip(tester, find.widgetWithText(ChoiceChip, 'Expenses'));
      expect(find.text('CurrLunch'), findsOneWidget);
      expect(find.text('CurrSIP'), findsNothing);
      expect(find.text('CurrFlaggedItem'), findsNothing);
      expect(find.text('CurrSalary'), findsNothing);

      // Tap Savings & Inv. tab -> capital allocations and flagged rows only
      await tapChip(tester, find.widgetWithText(ChoiceChip, 'Savings & Inv.'));
      expect(find.text('CurrSIP'), findsOneWidget);
      expect(find.text('CurrFlaggedItem'), findsOneWidget);
      expect(find.text('CurrLunch'), findsNothing);

      // Tap All tab, then enable Hide Savings & Inv.
      await tapChip(tester, find.widgetWithText(ChoiceChip, 'All'));
      await tapChip(tester, find.widgetWithText(FilterChip, 'Hide Savings & Inv.'));
      expect(find.text('CurrLunch'), findsOneWidget);
      expect(find.text('CurrSalary'), findsOneWidget);
      expect(find.text('CurrSIP'), findsNothing);
      expect(find.text('CurrFlaggedItem'), findsNothing);

      // Un-hide then step to previous month
      await tapChip(tester, find.widgetWithText(FilterChip, 'Hide Savings & Inv.'));
      await tapChip(tester, find.byTooltip('Previous month'));
      expect(find.text('PrevMonthGroceries'), findsOneWidget);
      expect(find.text('CurrLunch'), findsNothing);

      // Toggle All Months to see both
      await tapChip(tester, find.widgetWithText(ChoiceChip, 'All Months'));
      expect(find.text('PrevMonthGroceries'), findsOneWidget);
      expect(find.text('CurrLunch'), findsOneWidget);

      // Unmount widget tree and advance clock so Drift stream cleanup timer settles cleanly
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
    });
  });
}
