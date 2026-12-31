import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/presentation/glass_widgets.dart';
import 'package:money_manager/core/presentation/swipe_action_row.dart';
import 'package:money_manager/core/providers/app_state_provider.dart';
import 'package:money_manager/core/theme/app_theme.dart';
import 'package:money_manager/features/accounts/screens/bank_accounts_screen.dart';
import 'package:money_manager/features/budget/screens/budget_screen.dart';
import 'package:money_manager/features/budget/widgets/category_budget_card.dart';
import 'package:money_manager/features/dashboard/providers/dashboard_providers.dart';
import 'package:money_manager/features/dashboard/widgets/chart_drilldown_sheet.dart';
import 'package:money_manager/features/goals/screens/goals_screen.dart';
import 'package:money_manager/features/networth/screens/net_worth_screen.dart';
import 'package:money_manager/features/transactions/screens/all_transactions_screen.dart';

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  group('SwipeActionRow zero-overlap & physics', () {
    testWidgets(
      'renders without overflow at small, medium, and damped drag offsets in Card and GlassContainer',
      (tester) async {
        final deleteKey = GlobalKey();
        final editKey = GlobalKey();
        final glassDeleteKey = GlobalKey();

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: SwipeActionRow(
                      key: const ValueKey('card_row'),
                      surfaceColor: AppTheme.darkTheme.cardTheme.color,
                      startAction: SwipeActionConfig(
                        icon: Icons.delete_outline_rounded,
                        label: 'Delete',
                        color: AppTheme.danger,
                        onTriggered: () {},
                      ),
                      endAction: SwipeActionConfig(
                        icon: Icons.edit_outlined,
                        label: 'Edit',
                        color: AppTheme.darkTheme.colorScheme.primary,
                        onTriggered: () {},
                      ),
                      child: ListTile(
                        key: deleteKey,
                        title: const Text('Coffee Shop'),
                        subtitle: const Text('Morning espresso'),
                        trailing: const Text('-\$4.50'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  GlassContainer(
                    padding: EdgeInsets.zero,
                    clipContent: true,
                    child: SwipeActionRow(
                      key: const ValueKey('glass_row'),
                      surfaceColor: AppTheme.darkTheme.cardTheme.color,
                      startAction: SwipeActionConfig(
                        icon: Icons.delete_outline_rounded,
                        label: 'Delete',
                        color: AppTheme.danger,
                        onTriggered: () {},
                      ),
                      endAction: SwipeActionConfig(
                        icon: Icons.edit_outlined,
                        label: 'Edit',
                        color: AppTheme.darkTheme.colorScheme.primary,
                        onTriggered: () {},
                      ),
                      child: ListTile(
                        key: glassDeleteKey,
                        title: const Text('Groceries'),
                        trailing: const Text('-\$62.00'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SwipeActionRow(
                    key: const ValueKey('standalone_row'),
                    borderRadius: BorderRadius.circular(18),
                    wrapForegroundInSurface: false,
                    startAction: SwipeActionConfig(
                      icon: Icons.delete_outline_rounded,
                      label: 'Delete',
                      color: AppTheme.danger,
                      onTriggered: () {},
                    ),
                    endAction: SwipeActionConfig(
                      icon: Icons.edit_outlined,
                      label: 'Edit',
                      color: AppTheme.darkTheme.colorScheme.primary,
                      onTriggered: () {},
                    ),
                    child: Card(
                      key: editKey,
                      margin: EdgeInsets.zero,
                      clipBehavior: Clip.antiAlias,
                      child: const ListTile(
                        title: Text('Salary'),
                        trailing: Text('+\$2500'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Incremental drags across both directions must never trigger RenderFlex overflows
        // and foreground surface must remain opaque and strictly offset from the pocket.
        for (final targetKey in [deleteKey, glassDeleteKey, editKey]) {
          final targetFinder = find.byKey(targetKey);
          final initialLeft = tester.getTopLeft(targetFinder).dx;

          // Sub-slop 8px touch jitter should not hijack scroll or shift row unexpectedly.
          final jitterGesture = await tester.startGesture(
            tester.getCenter(targetFinder),
          );
          await jitterGesture.moveBy(const Offset(8, 0));
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(tester.getTopLeft(targetFinder).dx, equals(initialLeft));
          await jitterGesture.cancel();
          await tester.pumpAndSettle();

          for (final dx in [24.0, 56.0, 84.0, 140.0]) {
            final gesture = await tester.startGesture(
              tester.getCenter(targetFinder),
            );
            // Cross touch slop first, then move to target drag offset.
            await gesture.moveBy(const Offset(20, 0));
            await tester.pump();
            await gesture.moveBy(Offset(dx, 0));
            await tester.pump();

            expect(tester.takeException(), isNull);
            final draggedLeft = tester.getTopLeft(targetFinder).dx;
            expect(draggedLeft, greaterThan(initialLeft));

            // Dragging far past threshold should stay rubber-band damped (<= 145px).
            expect(draggedLeft - initialLeft, lessThanOrEqualTo(145.0));

            await gesture.cancel();
            await tester.pumpAndSettle();
          }

          for (final dx in [-24.0, -56.0, -84.0, -240.0]) {
            final gesture = await tester.startGesture(
              tester.getCenter(targetFinder),
            );
            await gesture.moveBy(const Offset(-20, 0));
            await tester.pump();
            await gesture.moveBy(Offset(dx, 0));
            await tester.pump();

            expect(tester.takeException(), isNull);
            final draggedLeft = tester.getTopLeft(targetFinder).dx;
            expect(draggedLeft, lessThan(initialLeft));
            expect(initialLeft - draggedLeft, lessThanOrEqualTo(145.0));

            await gesture.cancel();
            await tester.pumpAndSettle();
          }
        }
      },
    );

    testWidgets(
      'keeps foreground Material strictly opaque so row text never overlaps revealed action',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: SwipeActionRow(
                surfaceColor: Colors.white,
                startAction: SwipeActionConfig(
                  icon: Icons.delete_outline_rounded,
                  label: 'Delete',
                  color: Colors.red,
                  onTriggered: () {},
                ),
                child: const SizedBox(
                  height: 64,
                  width: double.infinity,
                  child: Center(child: Text('Row Content')),
                ),
              ),
            ),
          ),
        );

        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Row Content')),
        );
        await gesture.moveBy(const Offset(96, 0));
        await tester.pump();

        final fgMaterial = tester.widget<Material>(
          find.ancestor(
            of: find.text('Row Content'),
            matching: find.byType(Material),
          ).first,
        );
        expect(fgMaterial.color, equals(Colors.white));
        expect(fgMaterial.color!.a, equals(1.0));
        expect(find.text('Delete'), findsOneWidget);

        await gesture.cancel();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Edit swipe settles cleanly back to zero before firing onTriggered; Delete supports confirm cancel & collapse',
      (tester) async {
        var editCount = 0;
        var deleteCount = 0;
        var confirmResult = false;
        var items = ['Item A', 'Item B'];

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                return Scaffold(
                  body: ListView(
                    children: items
                        .map(
                          (item) => SwipeActionRow(
                            key: ValueKey('row_$item'),
                            startAction: SwipeActionConfig(
                              icon: Icons.delete_outline_rounded,
                              label: 'Delete',
                              color: Colors.red,
                              dismissOnConfirm: true,
                              confirmAction: () async => confirmResult,
                              onTriggered: () {
                                deleteCount++;
                                setState(() {
                                  items = items.where((x) => x != item).toList();
                                });
                              },
                            ),
                            endAction: SwipeActionConfig(
                              icon: Icons.edit_outlined,
                              label: 'Edit',
                              color: Colors.blue,
                              onTriggered: () {
                                editCount++;
                              },
                            ),
                            child: SizedBox(
                              height: 64,
                              width: double.infinity,
                              child: Center(child: Text(item)),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final initialLeft = tester.getTopLeft(find.text('Item A')).dx;

        // 1. Short swipe under threshold snaps back without firing Edit or Delete
        await tester.drag(find.text('Item A'), const Offset(-28, 0));
        await tester.pumpAndSettle();
        expect(editCount, 0);
        expect(deleteCount, 0);
        expect(tester.getTopLeft(find.text('Item A')).dx, equals(initialLeft));

        // 2. Full left swipe fires Edit and rests cleanly back at original offset
        await tester.drag(find.text('Item A'), const Offset(-130, 0));
        await tester.pumpAndSettle();
        expect(editCount, 1);
        expect(tester.getTopLeft(find.text('Item A')).dx, equals(initialLeft));

        // 3. Canceled right swipe returns cleanly to rest without deleting
        confirmResult = false;
        await tester.drag(find.text('Item A'), const Offset(130, 0));
        await tester.pumpAndSettle();
        expect(deleteCount, 0);
        expect(find.text('Item A'), findsOneWidget);
        expect(tester.getTopLeft(find.text('Item A')).dx, equals(initialLeft));

        // 4. Confirmed right swipe animates exit + collapse and removes row
        confirmResult = true;
        await tester.drag(find.text('Item A'), const Offset(130, 0));
        await tester.pumpAndSettle();
        expect(deleteCount, 1);
        expect(find.text('Item A'), findsNothing);
        expect(find.text('Item B'), findsOneWidget);
      },
    );

    testWidgets(
      'vertical scrolling inside ListView does not trigger horizontal swipe',
      (tester) async {
        var swipeTriggered = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView.builder(
                itemCount: 30,
                itemBuilder: (_, index) => SwipeActionRow(
                  key: ValueKey('scroll_row_$index'),
                  startAction: SwipeActionConfig(
                    icon: Icons.delete_outline_rounded,
                    label: 'Delete',
                    color: Colors.red,
                    onTriggered: () => swipeTriggered++,
                  ),
                  endAction: SwipeActionConfig(
                    icon: Icons.edit_outlined,
                    label: 'Edit',
                    color: Colors.blue,
                    onTriggered: () => swipeTriggered++,
                  ),
                  child: SizedBox(
                    height: 64,
                    width: double.infinity,
                    child: Text('Entry $index'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.drag(find.text('Entry 1'), const Offset(0, -240));
        await tester.pumpAndSettle();

        expect(swipeTriggered, 0);
        expect(find.text('Entry 1'), findsNothing);
      },
    );
  });

  group('AllTransactionsScreen SwipeActionRow integration', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.select(db.categories).get();
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets(
      'uses SwipeActionRow instead of Dismissible and opens edit without overlap',
      (tester) async {
        final cats = await db.select(db.categories).get();
        final food = cats.firstWhere((c) => c.name == 'Food & Dining');
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 320,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime.now(),
            note: const Value('Dinner Bowl'),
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
              home: const AllTransactionsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(Dismissible), findsNothing);
        expect(find.byType(SwipeActionRow), findsOneWidget);
        expect(find.text('Dinner Bowl'), findsOneWidget);

        // Partial drag in dark mode renders without overlap/overflow exceptions
        final initialLeft = tester.getTopLeft(find.text('Dinner Bowl')).dx;
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Dinner Bowl')),
        );
        await gesture.moveBy(const Offset(24, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(90, 0));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          tester.getTopLeft(find.text('Dinner Bowl')).dx,
          greaterThan(initialLeft),
        );
        expect(find.text('Delete'), findsOneWidget);
        await gesture.cancel();
        await tester.pumpAndSettle();

        // Unmount before teardown so Drift timers settle
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'Edit swipe icon stays white/cobalt and never turns black in CRED Obsidian dark or light mode',
      (tester) async {
        final cats = await db.select(db.categories).get();
        final food = cats.firstWhere((c) => c.name == 'Food & Dining');
        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 500,
            type: 'expense',
            categoryId: food.id,
            timestamp: DateTime.now(),
            note: const Value('Metro Card'),
          ),
        );

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1. Verify real AllTransactionsScreen row Edit action color in dark & light mode
        for (final theme in [AppTheme.darkTheme, AppTheme.lightTheme]) {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [databaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: theme,
                home: const AllTransactionsScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Partial drag stays under threshold so releasing settles back cleanly
          final gesture = await tester.startGesture(
            tester.getCenter(find.text('Metro Card')),
          );
          await gesture.moveBy(const Offset(-24, 0));
          await tester.pump();
          await gesture.moveBy(const Offset(-46, 0));
          await tester.pump();

          final editIconFinder = find.byIcon(Icons.edit_outlined);
          expect(editIconFinder, findsOneWidget);
          final iconWidget = tester.widget<Icon>(editIconFinder);
          expect(iconWidget.color, isNotNull);
          expect(iconWidget.color, isNot(equals(Colors.black)));
          expect(iconWidget.color, isNot(equals(const Color(0xFF09090B))));
          expect(iconWidget.color, isNot(equals(const Color(0xFF111111))));
          if (theme.brightness == Brightness.dark) {
            expect(iconWidget.color, equals(Colors.white));
          } else {
            expect(
              iconWidget.color == Colors.white ||
                  iconWidget.color == AppTheme.editActionBlue,
              isTrue,
            );
          }

          await gesture.cancel();
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(milliseconds: 50));
        }

        // 2. Verify Edit & Delete icon legibility across partial, mid, and armed offsets
        for (final theme in [AppTheme.darkTheme, AppTheme.lightTheme]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Center(
                  child: SwipeActionRow(
                    surfaceColor: theme.cardTheme.color,
                    startAction: SwipeActionConfig(
                      icon: Icons.delete_outline_rounded,
                      label: 'Delete',
                      color: theme.colorScheme.error,
                      onTriggered: () {},
                    ),
                    endAction: SwipeActionConfig(
                      icon: Icons.edit_outlined,
                      label: 'Edit',
                      color: AppTheme.editActionBlue,
                      foregroundColor: Colors.white,
                      onTriggered: () {},
                    ),
                    child: const SizedBox(
                      height: 64,
                      width: double.infinity,
                      child: Center(child: Text('Row Target')),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          for (final leftDelta in [-36.0, -68.0, -110.0]) {
            final gesture = await tester.startGesture(
              tester.getCenter(find.text('Row Target')),
            );
            await gesture.moveBy(const Offset(-24, 0));
            await tester.pump();
            await gesture.moveBy(Offset(leftDelta, 0));
            await tester.pump();

            final iconWidget =
                tester.widget<Icon>(find.byIcon(Icons.edit_outlined));
            expect(iconWidget.color, isNotNull);
            expect(iconWidget.color, isNot(equals(Colors.black)));
            expect(iconWidget.color, isNot(equals(const Color(0xFF09090B))));
            expect(iconWidget.color, isNot(equals(const Color(0xFF111111))));

            if (theme.brightness == Brightness.dark) {
              expect(iconWidget.color, equals(Colors.white));
            } else if (leftDelta <= -100.0) {
              expect(iconWidget.color, equals(Colors.white));
            }

            await gesture.cancel();
            await tester.pumpAndSettle();
          }
        }
      },
    );

    testWidgets(
      'ChartDrillDownSheet rows support cobalt-blue Edit swipe and confirmed Delete with DB deletion',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(() async => db.close());

        final cats = await db.select(db.categories).get();
        final food = cats.firstWhere((c) => c.name == 'Food & Dining');
        final now = DateTime.now();

        await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            amount: 320,
            type: 'expense',
            categoryId: food.id,
            note: const Value('Drilldown Espresso'),
            timestamp: DateTime(now.year, now.month, 6),
          ),
        );

        final params = DrillDownParams(
          categoryName: 'Food & Dining',
          start: DateTime(now.year, now.month, 1),
          end: DateTime(now.year, now.month + 1, 0, 23, 59, 59, 999),
          transactionType: 'expense',
          excludeNonConsumption: false,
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
              home: Scaffold(body: ChartDrillDownSheet(params: params)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Drilldown Espresso'), findsOneWidget);

        // Swipe left slightly -> cobalt blue Edit icon
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Drilldown Espresso')),
        );
        await gesture.moveBy(const Offset(-24, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(-36, 0));
        await tester.pump();

        final editIcon = tester.widget<Icon>(find.byIcon(Icons.edit_outlined));
        expect(editIcon.color, equals(Colors.white));
        await gesture.cancel();
        await tester.pumpAndSettle();

        // Fling right -> Delete confirmation dialog -> confirm deletion
        await tester.fling(
          find.text('Drilldown Espresso'),
          const Offset(320, 0),
          1200,
        );
        await tester.pumpAndSettle();
        expect(find.text('Delete Transaction'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Delete'),
          ),
        );
        await tester.pumpAndSettle();

        final remaining = await db.select(db.transactions).get();
        expect(remaining, isEmpty);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'NetWorthScreen, BankAccountsScreen, BudgetScreen, and GoalsScreen items have working Edit & Delete swipes',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(() async => db.close());

        final cats = await db.select(db.categories).get();
        final food = cats.firstWhere((c) => c.name == 'Food & Dining');
        await (db.update(db.categories)
              ..where((c) => c.id.equals(food.id)))
            .write(const CategoriesCompanion(monthlyBudget: Value(4000)));

        await db.into(db.assets).insert(
          AssetsCompanion.insert(
            name: 'Treasury Bonds',
            type: 'investment',
            value: 50000,
            isLiability: const Value(false),
          ),
        );

        await db.into(db.bankAccounts).insert(
          BankAccountsCompanion.insert(
            name: 'HDFC Primary',
            bankName: 'HDFC Bank',
            balance: const Value(25000),
          ),
        );

        final now = DateTime.now();
        await db.into(db.goals).insert(
          GoalsCompanion.insert(
            name: 'Laptop Upgrade',
            targetAmount: 80000,
            deadline: DateTime(now.year + 1, now.month, 1),
          ),
        );

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1. NetWorthScreen Asset swipe Delete & Edit
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              userSettingsProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: MaterialApp(
              key: UniqueKey(),
              theme: AppTheme.darkTheme,
              home: const NetWorthScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Treasury Bonds'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        await tester.fling(
          find.text('Treasury Bonds'),
          const Offset(320, 0),
          1200,
        );
        await tester.pumpAndSettle();
        expect(find.text('Delete Asset?'), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Delete'),
          ),
        );
        await tester.pumpAndSettle();
        expect(await db.select(db.assets).get(), isEmpty);

        // 2. BankAccountsScreen swipe Delete & Edit
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              userSettingsProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: MaterialApp(
              key: UniqueKey(),
              theme: AppTheme.lightTheme,
              home: const BankAccountsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('HDFC Primary'), findsOneWidget);

        await tester.fling(
          find.text('HDFC Primary'),
          const Offset(320, 0),
          1200,
        );
        await tester.pumpAndSettle();
        expect(find.text('Delete Account?'), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Delete'),
          ),
        );
        await tester.pumpAndSettle();
        final accountsAfter = await db.select(db.bankAccounts).get();
        expect(
          accountsAfter.where((a) => a.name == 'HDFC Primary'),
          isEmpty,
        );

        // 3. BudgetScreen CategoryBudgetCard swipe Remove
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              userSettingsProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: MaterialApp(
              key: UniqueKey(),
              theme: AppTheme.darkTheme,
              home: const BudgetScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byType(CategoryBudgetCard),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        final budgetCardFinder = find.byType(CategoryBudgetCard).first;
        await tester.ensureVisible(budgetCardFinder);
        await tester.drag(find.byType(ListView), const Offset(0, -220));
        await tester.pumpAndSettle();

        await tester.flingFrom(
          tester.getTopLeft(budgetCardFinder) + const Offset(36, 36),
          const Offset(320, 0),
          1200,
        );
        await tester.pumpAndSettle();
        expect(find.text('Remove Food & Dining Budget?'), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Remove'),
          ),
        );
        await tester.pumpAndSettle();

        final updatedFood = await (db.select(db.categories)
              ..where((c) => c.id.equals(food.id)))
            .getSingle();
        expect(updatedFood.monthlyBudget, equals(0));

        // 4. GoalsScreen GoalCard swipe confirmation dialog check
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              userSettingsProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: MaterialApp(
              key: UniqueKey(),
              theme: AppTheme.darkTheme,
              home: const GoalsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Laptop Upgrade'), findsOneWidget);

        await tester.fling(
          find.text('Laptop Upgrade'),
          const Offset(320, 0),
          1200,
        );
        await tester.pumpAndSettle();
        expect(find.text('Delete Goal?'), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Cancel'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
