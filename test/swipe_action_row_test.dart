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
  });
}
