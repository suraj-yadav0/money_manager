import 'package:cloud_firestore/cloud_firestore.dart' hide Transaction;
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../config/firebase_config.dart';
import '../database/database.dart';

/// Sync status enum
enum SyncStatus { idle, syncing, success, error, unconfigured }

/// Result details for synchronization
class SyncResult {
  final bool success;
  final String message;
  final int uploadedCount;
  final int downloadedCount;

  SyncResult({
    required this.success,
    required this.message,
    this.uploadedCount = 0,
    this.downloadedCount = 0,
  });
}

/// Service managing full bi-directional synchronization between local Drift DB and remote Cloud Firestore
/// Covers ALL tables: Transactions, Goals, Assets, UserSettings, Categories, GoalContributions, CategorizationRules, BankAccounts
class SyncService {
  final AppDatabase _db;
  final Uuid _uuid = const Uuid();
  Future<SyncResult>? _activeSyncFuture;

  SyncService(this._db);

  /// Deletes a document from Cloud Firestore when deleted locally
  Future<void> deleteRemoteDoc(String collectionName, String? syncId) async {
    if (syncId == null || syncId.isEmpty) return;
    try {
      final db = FirebaseConfig.db;
      final auth = FirebaseConfig.auth;
      final user = auth?.currentUser;
      if (db != null && user != null) {
        await db.collection('users').doc(user.uid).collection(collectionName).doc(syncId).delete();
      }
    } catch (e) {
      debugPrint('Error deleting remote doc $collectionName/$syncId: $e');
    }
  }

  /// Triggers full synchronization (Upload local unsynced records, then Download remote cloud records)
  /// Protected against concurrent executions via single-flight lock.
  Future<SyncResult> syncAll() async {
    if (_activeSyncFuture != null) {
      return await _activeSyncFuture!;
    }

    final future = _performSyncAll();
    _activeSyncFuture = future;
    try {
      return await future;
    } finally {
      _activeSyncFuture = null;
    }
  }

  Future<SyncResult> _performSyncAll() async {
    final db = FirebaseConfig.db;
    final auth = FirebaseConfig.auth;

    if (db == null || auth == null) {
      return SyncResult(
        success: false,
        message: 'Firebase is not configured yet. Operating in Local-Only mode.',
      );
    }

    final user = auth.currentUser;
    if (user == null) {
      return SyncResult(
        success: false,
        message: 'User is not logged in. Operating in Local-Only mode.',
      );
    }

    try {
      // 1. Deduplicate local records before pushing and prune duplicate remote docs
      final txDups = await _db.deduplicateTransactions();
      final goalDups = await _db.deduplicateGoals();
      final assetDups = await _db.deduplicateAssets();
      await _db.deduplicateBankAccounts();
      await _db.deduplicateGoalContributions();
      await _db.deduplicateCategorizationRules();

      for (final syncId in txDups) {
        await deleteRemoteDoc('transactions', syncId);
      }
      for (final syncId in goalDups) {
        await deleteRemoteDoc('goals', syncId);
      }
      for (final syncId in assetDups) {
        await deleteRemoteDoc('assets', syncId);
      }

      // 2. Push unsynced local data
      int uploaded = await _pushLocalData(user.uid);

      // 3. Pull remote data
      int downloaded = await _pullRemoteData(user.uid);

      // 4. Clean any duplicates that may have resolved after pull
      await _db.deduplicateAll();

      return SyncResult(
        success: true,
        message: 'Cloud sync complete ($uploaded uploaded, $downloaded downloaded).',
        uploadedCount: uploaded,
        downloadedCount: downloaded,
      );
    } catch (e, stack) {
      debugPrint('Sync error: $e\n$stack');
      return SyncResult(
        success: false,
        message: 'Sync failed: ${e.toString()}',
      );
    }
  }

  /// Pushes unsynced local Drift records to Cloud Firestore
  Future<int> _pushLocalData(String userId) async {
    final db = FirebaseConfig.db;
    if (db == null) return 0;
    int totalUploaded = 0;

    final userDocRef = db.collection('users').doc(userId);

    // 1. Bank Accounts
    final unsyncedAccounts = await (_db.select(_db.bankAccounts)
          ..where((a) => a.isSynced.equals(false)))
        .get();

    for (final acc in unsyncedAccounts) {
      final syncId = acc.syncId ?? _uuid.v4();
      if (acc.syncId == null) {
        await (_db.update(_db.bankAccounts)..where((a) => a.id.equals(acc.id)))
            .write(BankAccountsCompanion(syncId: Value(syncId)));
      }

      final payload = {
        'sync_id': syncId,
        'user_id': userId,
        'name': acc.name,
        'bank_name': acc.bankName,
        'account_number_last4': acc.accountNumberLast4,
        'account_type': acc.accountType,
        'balance': acc.balance,
        'color_hex': acc.colorHex,
        'is_default': acc.isDefault,
        'created_at': acc.createdAt.toIso8601String(),
        'updated_at': (acc.updatedAt ?? DateTime.now()).toIso8601String(),
      };

      await userDocRef
          .collection('bank_accounts')
          .doc(syncId)
          .set(payload, SetOptions(merge: true));

      await (_db.update(_db.bankAccounts)..where((a) => a.id.equals(acc.id)))
          .write(const BankAccountsCompanion(isSynced: Value(true)));
      totalUploaded++;
    }

    // 2. Transactions
    final unsyncedTx = await (_db.select(_db.transactions)
          ..where((t) => t.isSynced.equals(false)))
        .get();

    for (final tx in unsyncedTx) {
      final syncId = tx.syncId ?? _uuid.v4();
      if (tx.syncId == null) {
        await (_db.update(_db.transactions)..where((t) => t.id.equals(tx.id)))
            .write(TransactionsCompanion(syncId: Value(syncId)));
      }

      // Fetch category name and syncId for web compatibility
      final cat = await (_db.select(_db.categories)..where((c) => c.id.equals(tx.categoryId))).getSingleOrNull();

      final payload = {
        'sync_id': syncId,
        'user_id': userId,
        'amount': tx.amount,
        'type': tx.type,
        'category_id': tx.categoryId,
        'category_name': cat?.name,
        'goal_id': tx.goalId,
        'account_id': tx.accountId,
        'timestamp': tx.timestamp.toIso8601String(),
        'note': tx.note,
        'payment_mode': tx.paymentMode,
        'receipt_image_path': tx.receiptImagePath,
        'is_recurring': tx.isRecurring,
        'exclude_from_expenses': tx.excludeFromExpenses,
        'created_at': tx.createdAt.toIso8601String(),
        'updated_at': (tx.updatedAt ?? DateTime.now()).toIso8601String(),
      };

      await userDocRef
          .collection('transactions')
          .doc(syncId)
          .set(payload, SetOptions(merge: true));

      await (_db.update(_db.transactions)..where((t) => t.id.equals(tx.id)))
          .write(const TransactionsCompanion(isSynced: Value(true)));
      totalUploaded++;
    }

    // 3. Goals
    final unsyncedGoals = await (_db.select(_db.goals)
          ..where((t) => t.isSynced.equals(false)))
        .get();

    for (final g in unsyncedGoals) {
      final syncId = g.syncId ?? _uuid.v4();
      if (g.syncId == null) {
        await (_db.update(_db.goals)..where((t) => t.id.equals(g.id)))
            .write(GoalsCompanion(syncId: Value(syncId)));
      }

      final payload = {
        'sync_id': syncId,
        'user_id': userId,
        'name': g.name,
        'target_amount': g.targetAmount,
        'saved_amount': g.savedAmount,
        'deadline': g.deadline.toIso8601String(),
        'is_active': g.isActive,
        'is_completed': g.isCompleted,
        'created_at': g.createdAt.toIso8601String(),
        'updated_at': (g.updatedAt ?? DateTime.now()).toIso8601String(),
      };

      await userDocRef
          .collection('goals')
          .doc(syncId)
          .set(payload, SetOptions(merge: true));

      await (_db.update(_db.goals)..where((t) => t.id.equals(g.id)))
          .write(const GoalsCompanion(isSynced: Value(true)));
      totalUploaded++;
    }

    // 4. Assets
    final unsyncedAssets = await (_db.select(_db.assets)
          ..where((t) => t.isSynced.equals(false)))
        .get();

    for (final a in unsyncedAssets) {
      final syncId = a.syncId ?? _uuid.v4();
      if (a.syncId == null) {
        await (_db.update(_db.assets)..where((t) => t.id.equals(a.id)))
            .write(AssetsCompanion(syncId: Value(syncId)));
      }

      final payload = {
        'sync_id': syncId,
        'user_id': userId,
        'name': a.name,
        'type': a.type,
        'value': a.value,
        'is_liability': a.isLiability,
        'note': a.note,
        'created_at': a.createdAt.toIso8601String(),
        'updated_at': (a.updatedAt ?? DateTime.now()).toIso8601String(),
      };

      await userDocRef
          .collection('assets')
          .doc(syncId)
          .set(payload, SetOptions(merge: true));

      await (_db.update(_db.assets)..where((t) => t.id.equals(a.id)))
          .write(const AssetsCompanion(isSynced: Value(true)));
      totalUploaded++;
    }

    // 5. User Settings
    final unsyncedSettings = await (_db.select(_db.userSettings)
          ..where((s) => s.isSynced.equals(false)))
        .get();

    for (final s in unsyncedSettings) {
      final syncId = s.syncId ?? _uuid.v4();
      if (s.syncId == null) {
        await (_db.update(_db.userSettings)..where((u) => u.id.equals(s.id)))
            .write(UserSettingsCompanion(syncId: Value(syncId)));
      }

      final payload = {
        'sync_id': syncId,
        'user_id': userId,
        'monthly_income': s.monthlyIncome,
        'currency': s.currency,
        'is_onboarded': s.isOnboarded,
        'biometric_enabled': s.biometricEnabled,
        'show_income_chart': s.showIncomeChart,
        'carry_forward_enabled': s.carryForwardEnabled,
        'created_at': s.createdAt.toIso8601String(),
        'updated_at': (s.updatedAt ?? DateTime.now()).toIso8601String(),
      };

      await userDocRef
          .collection('user_settings')
          .doc(syncId)
          .set(payload, SetOptions(merge: true));

      await (_db.update(_db.userSettings)..where((u) => u.id.equals(s.id)))
          .write(const UserSettingsCompanion(isSynced: Value(true)));
      totalUploaded++;
    }

    // 6. Categories
    final unsyncedCat = await (_db.select(_db.categories)
          ..where((c) => c.isSynced.equals(false)))
        .get();

    for (final c in unsyncedCat) {
      final syncId = c.syncId ?? _uuid.v4();
      if (c.syncId == null) {
        await (_db.update(_db.categories)..where((cat) => cat.id.equals(c.id)))
            .write(CategoriesCompanion(syncId: Value(syncId)));
      }

      final payload = {
        'sync_id': syncId,
        'user_id': userId,
        'name': c.name,
        'icon': c.icon,
        'monthly_budget': c.monthlyBudget,
        'type': c.type,
        'is_default': c.isDefault,
        'exclude_from_expenses': c.excludeFromExpenses,
        'updated_at': (c.updatedAt ?? DateTime.now()).toIso8601String(),
      };

      await userDocRef
          .collection('categories')
          .doc(syncId)
          .set(payload, SetOptions(merge: true));

      await (_db.update(_db.categories)..where((cat) => cat.id.equals(c.id)))
          .write(const CategoriesCompanion(isSynced: Value(true)));
      totalUploaded++;
    }

    // 7. Goal Contributions
    final unsyncedGc = await (_db.select(_db.goalContributions)
          ..where((gc) => gc.isSynced.equals(false)))
        .get();

    for (final gc in unsyncedGc) {
      final syncId = gc.syncId ?? _uuid.v4();
      if (gc.syncId == null) {
        await (_db.update(_db.goalContributions)..where((g) => g.id.equals(gc.id)))
            .write(GoalContributionsCompanion(syncId: Value(syncId)));
      }

      final payload = {
        'sync_id': syncId,
        'user_id': userId,
        'goal_id': gc.goalId,
        'amount': gc.amount,
        'note': gc.note,
        'created_at': gc.createdAt.toIso8601String(),
        'updated_at': (gc.updatedAt ?? DateTime.now()).toIso8601String(),
      };

      await userDocRef
          .collection('goal_contributions')
          .doc(syncId)
          .set(payload, SetOptions(merge: true));

      await (_db.update(_db.goalContributions)..where((g) => g.id.equals(gc.id)))
          .write(const GoalContributionsCompanion(isSynced: Value(true)));
      totalUploaded++;
    }

    // 8. Categorization Rules
    final unsyncedRules = await (_db.select(_db.categorizationRules)
          ..where((r) => r.isSynced.equals(false)))
        .get();

    for (final r in unsyncedRules) {
      final syncId = r.syncId ?? _uuid.v4();
      if (r.syncId == null) {
        await (_db.update(_db.categorizationRules)..where((rule) => rule.id.equals(r.id)))
            .write(CategorizationRulesCompanion(syncId: Value(syncId)));
      }

      final payload = {
        'sync_id': syncId,
        'user_id': userId,
        'keyword': r.keyword,
        'category_id': r.categoryId,
        'weight': r.weight,
        'updated_at': (r.updatedAt ?? DateTime.now()).toIso8601String(),
      };

      await userDocRef
          .collection('categorization_rules')
          .doc(syncId)
          .set(payload, SetOptions(merge: true));

      await (_db.update(_db.categorizationRules)..where((rule) => rule.id.equals(r.id)))
          .write(const CategorizationRulesCompanion(isSynced: Value(true)));
      totalUploaded++;
    }

    return totalUploaded;
  }

  /// Pulls remote Cloud Firestore records and merges into local Drift DB with bi-directional deletion reconciliation
  Future<int> _pullRemoteData(String userId) async {
    final db = FirebaseConfig.db;
    if (db == null) return 0;
    int totalDownloaded = 0;

    final userDocRef = db.collection('users').doc(userId);

    // Helpers
    DateTime parseDate(dynamic value) {
      if (value is Timestamp) return value.toDate();
      if (value is String) {
        final d = DateTime.tryParse(value);
        if (d != null) return d;
      }
      return DateTime.now();
    }

    int parseInt(dynamic value, [int defaultValue = 0]) {
      if (value is int) return value;
      if (value is num) return value.toInt();
      if (value is String) return int.tryParse(value) ?? defaultValue;
      return defaultValue;
    }

    // Resolve Category ID robustly from int, string id, or name
    Future<int> resolveCategoryId(dynamic rawCatId, dynamic rawCatName) async {
      if (rawCatId != null) {
        final numId = parseInt(rawCatId, -1);
        if (numId > 0) {
          final existing = await (_db.select(_db.categories)..where((c) => c.id.equals(numId))).getSingleOrNull();
          if (existing != null) return existing.id;
        }

        if (rawCatId is String) {
          final bySyncId = await (_db.select(_db.categories)..where((c) => c.syncId.equals(rawCatId))).getSingleOrNull();
          if (bySyncId != null) return bySyncId.id;
        }
      }

      if (rawCatName is String && rawCatName.trim().isNotEmpty) {
        final byName = await (_db.select(_db.categories)..where((c) => c.name.equals(rawCatName.trim()))).getSingleOrNull();
        if (byName != null) return byName.id;
      }

      final defaultCat = await (_db.select(_db.categories)..limit(1)).getSingleOrNull();
      return defaultCat?.id ?? 1;
    }

    // Resolve Goal ID robustly
    Future<int?> resolveGoalId(dynamic rawGoalId) async {
      if (rawGoalId == null) return null;
      final numId = parseInt(rawGoalId, -1);
      if (numId > 0) {
        final g = await (_db.select(_db.goals)..where((g) => g.id.equals(numId))).getSingleOrNull();
        if (g != null) return g.id;
      }
      if (rawGoalId is String) {
        final g = await (_db.select(_db.goals)..where((g) => g.syncId.equals(rawGoalId))).getSingleOrNull();
        if (g != null) return g.id;
      }
      return null;
    }

    // 1. Pull Categories First
    try {
      final snapshot = await userDocRef.collection('categories').get();
      for (final doc in snapshot.docs) {
        final raw = doc.data();
        final syncId = (raw['sync_id'] as String?) ?? doc.id;
        final catName = (raw['name'] as String?)?.trim() ?? 'Category';

        final existingBySyncId = await (_db.select(_db.categories)..where((c) => c.syncId.equals(syncId))).getSingleOrNull();
        final existingByName = existingBySyncId != null
            ? null
            : await (_db.select(_db.categories)..where((c) => c.name.equals(catName))).getSingleOrNull();

        final catType = raw['type'] as String? ?? 'expense';
        final defaultExclude = catType == 'expense' &&
            (catName.toLowerCase() == 'savings' ||
                catName.toLowerCase() == 'investments' ||
                catName.toLowerCase() == 'investment');
        final excludeFromExpenses =
            raw['exclude_from_expenses'] as bool? ?? defaultExclude;

        if (existingBySyncId != null) {
          await (_db.update(_db.categories)..where((c) => c.id.equals(existingBySyncId.id))).write(
            CategoriesCompanion(
              icon: Value(raw['icon'] as String? ?? 'category'),
              monthlyBudget: Value((raw['monthly_budget'] as num?)?.toDouble()),
              type: Value(catType),
              isDefault: Value(raw['is_default'] as bool? ?? false),
              excludeFromExpenses: Value(
                raw['exclude_from_expenses'] as bool? ??
                    existingBySyncId.excludeFromExpenses ||
                    defaultExclude,
              ),
              isSynced: const Value(true),
            ),
          );
        } else if (existingByName != null) {
          await (_db.update(_db.categories)..where((c) => c.id.equals(existingByName.id))).write(
            CategoriesCompanion(
              syncId: Value(syncId),
              icon: Value(raw['icon'] as String? ?? 'category'),
              monthlyBudget: Value((raw['monthly_budget'] as num?)?.toDouble()),
              type: Value(catType),
              isDefault: Value(raw['is_default'] as bool? ?? false),
              excludeFromExpenses: Value(
                raw['exclude_from_expenses'] as bool? ??
                    existingByName.excludeFromExpenses ||
                    defaultExclude,
              ),
              isSynced: const Value(true),
            ),
          );
        } else {
          await _db.into(_db.categories).insert(
                CategoriesCompanion.insert(
                  syncId: Value(syncId),
                  name: catName,
                  icon: raw['icon'] as String? ?? 'category',
                  monthlyBudget: Value((raw['monthly_budget'] as num?)?.toDouble()),
                  type: Value(catType),
                  isDefault: Value(raw['is_default'] as bool? ?? false),
                  excludeFromExpenses: Value(excludeFromExpenses),
                  isSynced: const Value(true),
                ),
              );
          totalDownloaded++;
        }
      }
    } catch (e) {
      debugPrint('Error pulling categories: $e');
    }

    // 2. Pull Remote Bank Accounts
    try {
      final snapshot = await userDocRef.collection('bank_accounts').get();
      final remoteSyncIds = snapshot.docs.map((d) => (d.data()['sync_id'] as String?) ?? d.id).toSet();

      // Deletion reconciliation for accounts (safeguarded against empty remote)
      if (remoteSyncIds.isNotEmpty) {
        final localSyncedAccs = await (_db.select(_db.bankAccounts)
              ..where((a) => a.isSynced.equals(true) & a.syncId.isNotNull()))
            .get();
        for (final localAcc in localSyncedAccs) {
          if (!remoteSyncIds.contains(localAcc.syncId)) {
            await (_db.delete(_db.bankAccounts)..where((a) => a.id.equals(localAcc.id))).go();
          }
        }
      } else {
        await (_db.update(_db.bankAccounts)..where((a) => a.isSynced.equals(true)))
            .write(const BankAccountsCompanion(isSynced: Value(false)));
      }

      for (final doc in snapshot.docs) {
        final raw = doc.data();
        final syncId = (raw['sync_id'] as String?) ?? doc.id;
        final updatedAt = raw['updated_at'] != null ? parseDate(raw['updated_at']) : DateTime.now();
        final accName = (raw['name'] as String?)?.trim() ?? 'Account';
        final accLast4 = raw['account_number_last4'] as String?;

        final existingBySyncId = await (_db.select(_db.bankAccounts)..where((a) => a.syncId.equals(syncId))).getSingleOrNull();
        final existingByNameAndLast4 = existingBySyncId != null
            ? null
            : await (_db.select(_db.bankAccounts)
                ..where((a) => a.name.equals(accName) & (accLast4 != null ? a.accountNumberLast4.equals(accLast4) : a.accountNumberLast4.isNull())))
                .getSingleOrNull();

        final existing = existingBySyncId ?? existingByNameAndLast4;

        if (existing == null) {
          await _db.into(_db.bankAccounts).insert(
                BankAccountsCompanion.insert(
                  syncId: Value(syncId),
                  name: accName,
                  bankName: raw['bank_name'] as String? ?? 'Bank',
                  accountNumberLast4: Value(accLast4),
                  accountType: Value(raw['account_type'] as String? ?? 'savings'),
                  balance: Value((raw['balance'] as num? ?? 0).toDouble()),
                  colorHex: Value(raw['color_hex'] as String?),
                  isDefault: Value(raw['is_default'] as bool? ?? false),
                  isSynced: const Value(true),
                  createdAt: Value(parseDate(raw['created_at'])),
                  updatedAt: Value(updatedAt),
                ),
              );
          totalDownloaded++;
        } else {
          await (_db.update(_db.bankAccounts)..where((a) => a.id.equals(existing.id))).write(
            BankAccountsCompanion(
              syncId: Value(syncId),
              name: Value(accName),
              bankName: Value(raw['bank_name'] as String? ?? existing.bankName),
              accountNumberLast4: Value(accLast4 ?? existing.accountNumberLast4),
              accountType: Value(raw['account_type'] as String? ?? existing.accountType),
              balance: Value((raw['balance'] as num? ?? existing.balance).toDouble()),
              colorHex: Value(raw['color_hex'] as String? ?? existing.colorHex),
              isDefault: Value(raw['is_default'] as bool? ?? existing.isDefault),
              isSynced: const Value(true),
              updatedAt: Value(updatedAt),
            ),
          );
        }
      }
      await _db.deduplicateBankAccounts();
    } catch (e) {
      debugPrint('Error pulling bank_accounts: $e');
    }

    // 3. Pull Remote Transactions with bi-directional deletion reconciliation
    try {
      final snapshot = await userDocRef.collection('transactions').get();
      final remoteSyncIds = snapshot.docs.map((d) => (d.data()['sync_id'] as String?) ?? d.id).toSet();

      // Deletion reconciliation for transactions (safeguarded against empty remote)
      if (remoteSyncIds.isNotEmpty) {
        final localSyncedTx = await (_db.select(_db.transactions)
              ..where((t) => t.isSynced.equals(true) & t.syncId.isNotNull()))
            .get();
        for (final localTx in localSyncedTx) {
          if (!remoteSyncIds.contains(localTx.syncId)) {
            await (_db.delete(_db.transactions)..where((t) => t.id.equals(localTx.id))).go();
          }
        }
      } else {
        await (_db.update(_db.transactions)..where((t) => t.isSynced.equals(true)))
            .write(const TransactionsCompanion(isSynced: Value(false)));
      }

      for (final doc in snapshot.docs) {
        final raw = doc.data();
        final syncId = (raw['sync_id'] as String?) ?? doc.id;
        final timestamp = parseDate(raw['timestamp']);
        final createdAt = parseDate(raw['created_at']);
        final updatedAt = raw['updated_at'] != null ? parseDate(raw['updated_at']) : DateTime.now();

        final catId = await resolveCategoryId(raw['category_id'], raw['category_name']);
        final goalId = await resolveGoalId(raw['goal_id']);

        final existingBySyncId = await (_db.select(_db.transactions)
              ..where((t) => t.syncId.equals(syncId))
              ..limit(1))
            .getSingleOrNull();

        final tsSec = timestamp.millisecondsSinceEpoch ~/ 1000;
        final rawNote = (raw['note'] as String? ?? '').trim().toLowerCase();
        final rawAmount = (raw['amount'] as num).toDouble();
        final rawType = raw['type'] as String;

        Transaction? existing = existingBySyncId;
        if (existing == null) {
          final candidateMatches = await (_db.select(_db.transactions)
                ..where((t) =>
                    t.amount.equals(rawAmount) &
                    t.type.equals(rawType) &
                    t.categoryId.equals(catId)))
              .get();

          for (final cand in candidateMatches) {
            final candTsSec = cand.timestamp.millisecondsSinceEpoch ~/ 1000;
            final candNote = (cand.note ?? '').trim().toLowerCase();
            if ((candTsSec - tsSec).abs() <= 2 && candNote == rawNote) {
              existing = cand;
              break;
            }
          }
        }

        final matchTx = existing;
        if (matchTx == null) {
          await _db.into(_db.transactions).insert(
                TransactionsCompanion.insert(
                  syncId: Value(syncId),
                  amount: rawAmount,
                  type: rawType,
                  categoryId: catId,
                  goalId: Value(goalId),
                  accountId: raw['account_id'] != null ? Value(parseInt(raw['account_id'])) : const Value.absent(),
                  timestamp: timestamp,
                  note: Value(raw['note'] as String?),
                  paymentMode: Value(raw['payment_mode'] as String?),
                  receiptImagePath: Value(raw['receipt_image_path'] as String?),
                  isRecurring: Value(raw['is_recurring'] as bool? ?? false),
                  excludeFromExpenses: Value(
                    raw['exclude_from_expenses'] as bool? ?? false,
                  ),
                  isSynced: const Value(true),
                  createdAt: Value(createdAt),
                  updatedAt: Value(updatedAt),
                ),
              );
          totalDownloaded++;
        } else if (matchTx.syncId != syncId || updatedAt.isAfter(matchTx.updatedAt ?? DateTime(2000))) {
          await (_db.update(_db.transactions)..where((t) => t.id.equals(matchTx.id))).write(
            TransactionsCompanion(
              syncId: Value(syncId),
              amount: Value(rawAmount),
              type: Value(rawType),
              categoryId: Value(catId),
              goalId: Value(goalId),
              timestamp: Value(timestamp),
              note: Value(raw['note'] as String?),
              paymentMode: Value(raw['payment_mode'] as String?),
              receiptImagePath: Value(raw['receipt_image_path'] as String?),
              isRecurring: Value(raw['is_recurring'] as bool? ?? false),
              excludeFromExpenses: Value(
                raw['exclude_from_expenses'] as bool? ??
                    matchTx.excludeFromExpenses,
              ),
              isSynced: const Value(true),
              updatedAt: Value(updatedAt),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Error pulling transactions: $e');
    }

    // 4. Pull Remote Goals with deletion reconciliation
    try {
      final snapshot = await userDocRef.collection('goals').get();
      final remoteSyncIds = snapshot.docs.map((d) => (d.data()['sync_id'] as String?) ?? d.id).toSet();

      // Deletion reconciliation for goals (safeguarded against empty remote)
      if (remoteSyncIds.isNotEmpty) {
        final localSyncedGoals = await (_db.select(_db.goals)
              ..where((g) => g.isSynced.equals(true) & g.syncId.isNotNull()))
            .get();
        for (final localGoal in localSyncedGoals) {
          if (!remoteSyncIds.contains(localGoal.syncId)) {
            await (_db.delete(_db.goals)..where((g) => g.id.equals(localGoal.id))).go();
          }
        }
      } else {
        await (_db.update(_db.goals)..where((g) => g.isSynced.equals(true)))
            .write(const GoalsCompanion(isSynced: Value(false)));
      }

      for (final doc in snapshot.docs) {
        final raw = doc.data();
        final syncId = (raw['sync_id'] as String?) ?? doc.id;
        final deadline = parseDate(raw['deadline']);
        final updatedAt = raw['updated_at'] != null ? parseDate(raw['updated_at']) : DateTime.now();

        final goalName = (raw['name'] as String? ?? 'Savings Goal').trim();
        final existingBySyncId = await (_db.select(_db.goals)
              ..where((g) => g.syncId.equals(syncId))
              ..limit(1))
            .getSingleOrNull();

        final existing = existingBySyncId ??
            await (_db.select(_db.goals)
                  ..where((g) => g.name.equals(goalName))
                  ..limit(1))
                .getSingleOrNull();

        if (existing == null) {
          await _db.into(_db.goals).insert(
                GoalsCompanion.insert(
                  syncId: Value(syncId),
                  name: goalName,
                  targetAmount: (raw['target_amount'] as num).toDouble(),
                  deadline: deadline,
                  savedAmount: Value((raw['saved_amount'] as num? ?? 0).toDouble()),
                  isActive: Value(raw['is_active'] as bool? ?? true),
                  isCompleted: Value(raw['is_completed'] as bool? ?? false),
                  isSynced: const Value(true),
                  createdAt: Value(parseDate(raw['created_at'])),
                  updatedAt: Value(updatedAt),
                ),
              );
          totalDownloaded++;
        } else if (existing.syncId != syncId || updatedAt.isAfter(existing.updatedAt ?? DateTime(2000))) {
          await (_db.update(_db.goals)..where((g) => g.id.equals(existing.id))).write(
            GoalsCompanion(
              syncId: Value(syncId),
              name: Value(goalName),
              targetAmount: Value((raw['target_amount'] as num).toDouble()),
              deadline: Value(deadline),
              savedAmount: Value((raw['saved_amount'] as num? ?? existing.savedAmount).toDouble()),
              isActive: Value(raw['is_active'] as bool? ?? existing.isActive),
              isCompleted: Value(raw['is_completed'] as bool? ?? existing.isCompleted),
              isSynced: const Value(true),
              updatedAt: Value(updatedAt),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Error pulling goals: $e');
    }

    // 5. Pull Remote Assets with deletion reconciliation
    try {
      final snapshot = await userDocRef.collection('assets').get();
      final remoteSyncIds = snapshot.docs.map((d) => (d.data()['sync_id'] as String?) ?? d.id).toSet();

      // Deletion reconciliation for assets (safeguarded against empty remote)
      if (remoteSyncIds.isNotEmpty) {
        final localSyncedAssets = await (_db.select(_db.assets)
              ..where((a) => a.isSynced.equals(true) & a.syncId.isNotNull()))
            .get();
        for (final localAsset in localSyncedAssets) {
          if (!remoteSyncIds.contains(localAsset.syncId)) {
            await (_db.delete(_db.assets)..where((a) => a.id.equals(localAsset.id))).go();
          }
        }
      } else {
        await (_db.update(_db.assets)..where((a) => a.isSynced.equals(true)))
            .write(const AssetsCompanion(isSynced: Value(false)));
      }

      for (final doc in snapshot.docs) {
        final raw = doc.data();
        final syncId = (raw['sync_id'] as String?) ?? doc.id;
        final updatedAt = raw['updated_at'] != null ? parseDate(raw['updated_at']) : DateTime.now();

        final assetName = (raw['name'] as String? ?? 'Asset').trim();
        final assetType = raw['type'] as String? ?? 'savings';
        final existingBySyncId = await (_db.select(_db.assets)
              ..where((a) => a.syncId.equals(syncId))
              ..limit(1))
            .getSingleOrNull();

        final existing = existingBySyncId ??
            await (_db.select(_db.assets)
                  ..where((a) => a.name.equals(assetName) & a.type.equals(assetType))
                  ..limit(1))
                .getSingleOrNull();

        if (existing == null) {
          await _db.into(_db.assets).insert(
                AssetsCompanion.insert(
                  syncId: Value(syncId),
                  name: assetName,
                  type: assetType,
                  value: (raw['value'] as num).toDouble(),
                  isLiability: Value(raw['is_liability'] as bool? ?? false),
                  note: Value(raw['note'] as String?),
                  isSynced: const Value(true),
                  createdAt: Value(parseDate(raw['created_at'])),
                  updatedAt: Value(updatedAt),
                ),
              );
          totalDownloaded++;
        } else if (existing.syncId != syncId || updatedAt.isAfter(existing.updatedAt ?? DateTime(2000))) {
          await (_db.update(_db.assets)..where((a) => a.id.equals(existing.id))).write(
            AssetsCompanion(
              syncId: Value(syncId),
              name: Value(assetName),
              type: Value(assetType),
              value: Value((raw['value'] as num).toDouble()),
              isLiability: Value(raw['is_liability'] as bool? ?? existing.isLiability),
              note: Value(raw['note'] as String?),
              isSynced: const Value(true),
              updatedAt: Value(updatedAt),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Error pulling assets: $e');
    }

    // 6. Pull Remote User Settings
    try {
      final snapshot = await userDocRef.collection('user_settings').get();
      for (final doc in snapshot.docs) {
        final raw = doc.data();
        final syncId = (raw['sync_id'] as String?) ?? doc.id;

        await _db.into(_db.userSettings).insertOnConflictUpdate(
              UserSettingsCompanion.insert(
                id: const Value(1),
                syncId: Value(syncId),
                monthlyIncome: Value((raw['monthly_income'] as num? ?? 0).toDouble()),
                currency: Value(raw['currency'] as String? ?? 'INR'),
                isOnboarded: Value(raw['is_onboarded'] as bool? ?? false),
                biometricEnabled: Value(raw['biometric_enabled'] as bool? ?? false),
                showIncomeChart: Value(raw['show_income_chart'] as bool? ?? false),
                carryForwardEnabled: Value(raw['carry_forward_enabled'] as bool? ?? true),
                isSynced: const Value(true),
              ),
            );
        totalDownloaded++;
      }
    } catch (e) {
      debugPrint('Error pulling user_settings: $e');
    }

    // 7. Pull Remote Goal Contributions
    try {
      final snapshot = await userDocRef.collection('goal_contributions').get();
      for (final doc in snapshot.docs) {
        final raw = doc.data();
        final syncId = (raw['sync_id'] as String?) ?? doc.id;
        final goalId = await resolveGoalId(raw['goal_id']) ?? 1;

        final existing = await (_db.select(_db.goalContributions)
              ..where((gc) => gc.syncId.equals(syncId))
              ..limit(1))
            .getSingleOrNull();

        if (existing == null) {
          await _db.into(_db.goalContributions).insert(
                GoalContributionsCompanion.insert(
                  syncId: Value(syncId),
                  goalId: goalId,
                  amount: (raw['amount'] as num).toDouble(),
                  note: Value(raw['note'] as String?),
                  isSynced: const Value(true),
                ),
              );
          totalDownloaded++;
        }
      }
    } catch (e) {
      debugPrint('Error pulling goal_contributions: $e');
    }

    // 8. Pull Remote Categorization Rules
    try {
      final snapshot = await userDocRef.collection('categorization_rules').get();
      for (final doc in snapshot.docs) {
        final raw = doc.data();
        final syncId = (raw['sync_id'] as String?) ?? doc.id;
        final catId = await resolveCategoryId(raw['category_id'], null);

        final existing = await (_db.select(_db.categorizationRules)
              ..where((r) => r.syncId.equals(syncId))
              ..limit(1))
            .getSingleOrNull();

        if (existing == null) {
          await _db.into(_db.categorizationRules).insert(
                CategorizationRulesCompanion.insert(
                  syncId: Value(syncId),
                  keyword: raw['keyword'] as String? ?? '',
                  categoryId: catId,
                  weight: Value(parseInt(raw['weight'], 1)),
                  isSynced: const Value(true),
                ),
              );
          totalDownloaded++;
        }
      }
    } catch (e) {
      debugPrint('Error pulling categorization_rules: $e');
    }

    return totalDownloaded;
  }
}
