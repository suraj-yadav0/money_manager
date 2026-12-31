import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/database/database.dart';
import '../../../core/providers/app_state_provider.dart';
import '../../../core/providers/auth_providers.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/presentation/glass_widgets.dart';
import '../../../core/theme/app_theme.dart';
import '../../dashboard/providers/dashboard_providers.dart';
import '../../goals/providers/goals_provider.dart';
import '../../accounts/providers/account_providers.dart';
import '../../budget/providers/budget_provider.dart';
import '../../networth/providers/net_worth_providers.dart';
import '../services/categorization_engine.dart';
import '../services/transaction_classifier.dart';

// Re-export GoalsCompanion for goal updates
export '../../../core/database/database.dart' show GoalsCompanion;

class AddTransactionScreen extends ConsumerStatefulWidget {
  final TransactionWithCategory? transactionToEdit;

  const AddTransactionScreen({super.key, this.transactionToEdit});

  @override
  ConsumerState<AddTransactionScreen> createState() =>
      _AddTransactionScreenState();
}

class _AddTransactionScreenState extends ConsumerState<AddTransactionScreen> {
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  TransactionType _type = TransactionType.expense;
  Category? _selectedCategory;
  Goal? _selectedGoal;
  BankAccount? _selectedAccount;
  String? _selectedPaymentMode = 'Cash'; // Default to Cash
  DateTime _selectedDate = DateTime.now();
  bool _isRecurring = false;
  bool _excludeFromExpenses = false;
  bool _hasManuallyToggledExclusion = false;
  bool _isLoading = false;
  bool _isSuggestingCategory = false;
  String? _receiptImagePath;
  final ImagePicker _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    if (widget.transactionToEdit != null) {
      final tx = widget.transactionToEdit!.transaction;
      final cat = widget.transactionToEdit!.category;

      // Use regex to keep only digits and dots
      _amountController.text = Formatters.currency(
        tx.amount,
      ).replaceAll(RegExp(r'[^\d.]'), '');
      _noteController.text = tx.note ?? '';
      _type = TransactionType.values.firstWhere(
        (e) => e.name == tx.type,
        orElse: () => TransactionType.expense,
      );
      _selectedCategory = cat;
      _isRecurring = tx.isRecurring;
      _excludeFromExpenses =
          TransactionClassifier.isExcludedFromExpenses(tx, cat);
      _hasManuallyToggledExclusion = true;
      _selectedPaymentMode =
          widget.transactionToEdit!.transaction.paymentMode ?? 'Cash';
      _selectedDate = tx.timestamp;
      _receiptImagePath = tx.receiptImagePath;

      // Asynchronously resolve the linked account and goal records
      if (tx.accountId != null) {
        Future.microtask(() async {
          final db = ref.read(databaseProvider);
          final acc = await (db.select(db.bankAccounts)
                ..where((a) => a.id.equals(tx.accountId!)))
              .getSingleOrNull();
          if (acc != null && mounted) {
            setState(() => _selectedAccount = acc);
          }
        });
      }
      if (tx.goalId != null) {
        Future.microtask(() async {
          final db = ref.read(databaseProvider);
          final g = await (db.select(db.goals)
                ..where((a) => a.id.equals(tx.goalId!)))
              .getSingleOrNull();
          if (g != null && mounted) {
            setState(() => _selectedGoal = g);
          }
        });
      }
    } else {
      _selectedPaymentMode = 'Cash';
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _suggestCategory(String note) async {
    if (note.length < 3) return;

    setState(() => _isSuggestingCategory = true);

    try {
      final engine = ref.read(categorizationEngineProvider);
      final suggestion = await engine.suggestCategory(note);

      if (suggestion != null && mounted) {
        setState(() {
          _selectedCategory = suggestion;
          if (!_hasManuallyToggledExclusion && _type.isExpense) {
            _excludeFromExpenses =
                _selectedGoal != null ||
                TransactionClassifier.isCapitalCategory(suggestion);
          }
        });
      }
    } finally {
      if (mounted) setState(() => _isSuggestingCategory = false);
    }
  }

  Future<void> _pickImageFromCamera() async {
    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 85,
      );

      if (image != null) {
        final oldPath = _receiptImagePath;
        final savedPath = await _saveImageToAppDirectory(image);
        setState(() => _receiptImagePath = savedPath);
        // Delete old image if replacing
        if (oldPath != null && oldPath != savedPath) {
          await _deleteOldReceipt(oldPath);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error accessing camera: $e')));
      }
    }
  }

  Future<void> _pickImageFromGallery() async {
    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 85,
      );

      if (image != null) {
        final oldPath = _receiptImagePath;
        final savedPath = await _saveImageToAppDirectory(image);
        setState(() => _receiptImagePath = savedPath);
        // Delete old image if replacing
        if (oldPath != null && oldPath != savedPath) {
          await _deleteOldReceipt(oldPath);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error accessing gallery: $e')));
      }
    }
  }

  Future<String> _saveImageToAppDirectory(XFile image) async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final receiptsDir = Directory(p.join(appDir.path, 'receipts'));

      // Create receipts directory if it doesn't exist
      if (!await receiptsDir.exists()) {
        await receiptsDir.create(recursive: true);
      }

      // Generate unique filename using timestamp
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final extension = p.extension(image.path);
      final fileName = 'receipt_$timestamp$extension';
      final savedPath = p.join(receiptsDir.path, fileName);

      // Copy image to app directory
      await File(image.path).copy(savedPath);

      return savedPath;
    } catch (e) {
      // Clean up any partially created directories or files on failure
      rethrow;
    }
  }

  Future<void> _deleteOldReceipt(String? oldPath) async {
    if (oldPath != null && oldPath.isNotEmpty) {
      try {
        final oldFile = File(oldPath);
        if (await oldFile.exists()) {
          await oldFile.delete();
        }
      } catch (e) {
        // Silently fail - old file deletion is not critical
      }
    }
  }

  void _showImagePickerOptions() {
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('Take Photo'),
              onTap: () {
                Navigator.pop(context);
                _pickImageFromCamera();
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from Gallery'),
              onTap: () {
                Navigator.pop(context);
                _pickImageFromGallery();
              },
            ),
            if (_receiptImagePath != null)
              ListTile(
                leading: const Icon(Icons.delete),
                title: const Text('Remove Photo'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _receiptImagePath = null);
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmAndDeleteTransaction() async {
    if (widget.transactionToEdit == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Delete Transaction'),
        content: const Text(
          'Are you sure you want to delete this transaction? This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppTheme.danger),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => _isLoading = true);

    try {
      final db = ref.read(databaseProvider);
      final item = widget.transactionToEdit!;

      // Rollback bank account balance if linked
      if (item.transaction.accountId != null) {
        final acc = await (db.select(db.bankAccounts)
              ..where((a) => a.id.equals(item.transaction.accountId!)))
            .getSingleOrNull();
        if (acc != null) {
          final isExpense = item.transaction.type == 'expense';
          final isCredit = acc.accountType == 'credit_card';
          final double restoredBal;
          if (isCredit) {
            restoredBal = isExpense
                ? (acc.balance - item.transaction.amount).clamp(0.0, double.infinity)
                : acc.balance + item.transaction.amount;
          } else {
            restoredBal = isExpense
                ? acc.balance + item.transaction.amount
                : acc.balance - item.transaction.amount;
          }
          await (db.update(db.bankAccounts)..where((a) => a.id.equals(acc.id)))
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

      // Delete receipt file if present
      if (item.transaction.receiptImagePath != null) {
        await _deleteOldReceipt(item.transaction.receiptImagePath);
      }

      // Delete from local database
      await (db.delete(db.transactions)
            ..where((t) => t.id.equals(item.transaction.id)))
          .go();

      // Delete remotely from Firestore if cloud user
      if (item.transaction.syncId != null) {
        ref
            .read(syncServiceProvider)
            .deleteRemoteDoc('transactions', item.transaction.syncId);
      }

      // Refresh providers
      ref.invalidate(dashboardStatsProvider);
      ref.invalidate(recentTransactionsProvider);
      ref.invalidate(allTransactionsProvider);
      ref.invalidate(budgetStatsProvider);
      ref.invalidate(netWorthProvider);
      ref.invalidate(monthlyNetWorthProvider);
      ref.invalidate(assetsProvider);
      ref.invalidate(activeGoalsProvider);
      ref.invalidate(activeGoalProvider);
      ref.invalidate(bankAccountsStreamProvider);

      final currentUser = ref.read(currentUserProvider);
      if (currentUser != null) {
        ref.read(syncNotifierProvider.notifier).triggerSync();
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Transaction deleted'),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
          ),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error deleting transaction: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _saveTransaction() async {
    if (!_formKey.currentState!.validate()) return;
    // Category is optional if a goal is selected (goal acts as the category)
    if (_selectedCategory == null && _selectedGoal == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a category or goal')),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final db = ref.read(databaseProvider);
      final amount = double.parse(_amountController.text.replaceAll(',', ''));

      // If goal is selected but no category, use 'Savings' category
      int categoryId;
      if (_selectedCategory != null) {
        categoryId = _selectedCategory!.id;
      } else {
        // Find the Savings category
        final savingsCategory = await (db.select(
          db.categories,
        )..where((c) => c.name.equals('Savings'))).getSingleOrNull();
        if (savingsCategory != null) {
          categoryId = savingsCategory.id;
        } else {
          // Fallback: use first expense category
          final firstCategory =
              await (db.select(db.categories)
                    ..where((c) => c.type.equals('expense'))
                    ..limit(1))
                  .getSingle();
          categoryId = firstCategory.id;
        }
      }

      if (widget.transactionToEdit != null) {
        final oldTx = widget.transactionToEdit!.transaction;

        // Revert old bank account balance impact
        if (oldTx.accountId != null) {
          final oldAcc = await (db.select(db.bankAccounts)
                ..where((a) => a.id.equals(oldTx.accountId!)))
              .getSingleOrNull();
          if (oldAcc != null) {
            final wasExpense = oldTx.type == 'expense';
            final isCredit = oldAcc.accountType == 'credit_card';
            final double revertedBal;
            if (isCredit) {
              revertedBal = wasExpense
                  ? (oldAcc.balance - oldTx.amount).clamp(0.0, double.infinity)
                  : oldAcc.balance + oldTx.amount;
            } else {
              revertedBal = wasExpense
                  ? oldAcc.balance + oldTx.amount
                  : oldAcc.balance - oldTx.amount;
            }
            await (db.update(db.bankAccounts)
                  ..where((a) => a.id.equals(oldAcc.id)))
                .write(BankAccountsCompanion(
              balance: Value(revertedBal),
              updatedAt: Value(DateTime.now()),
            ));
          }
        }

        // Revert old goal savedAmount impact
        if (oldTx.goalId != null) {
          final oldGoal = await (db.select(db.goals)
                ..where((g) => g.id.equals(oldTx.goalId!)))
              .getSingleOrNull();
          if (oldGoal != null) {
            final revertedSaved = (oldGoal.savedAmount - oldTx.amount)
                .clamp(0.0, double.infinity);
            await (db.update(db.goals)..where((g) => g.id.equals(oldGoal.id)))
                .write(GoalsCompanion(
              savedAmount: Value(revertedSaved),
              isCompleted: Value(revertedSaved >= oldGoal.targetAmount),
            ));
          }
        }

        // Delete old receipt if it's being replaced
        final oldReceiptPath = oldTx.receiptImagePath;
        if (oldReceiptPath != _receiptImagePath) {
          await _deleteOldReceipt(oldReceiptPath);
        }

        // Update existing transaction
        await (db.update(db.transactions)
              ..where((t) => t.id.equals(oldTx.id)))
            .write(
          TransactionsCompanion(
            amount: Value(amount),
            type: Value(_type.name),
            categoryId: Value(categoryId),
            goalId: Value(_selectedGoal?.id),
            accountId: Value(_selectedAccount?.id),
            timestamp: Value(_selectedDate),
            note: Value(
              _noteController.text.isNotEmpty ? _noteController.text : null,
            ),
            paymentMode: Value(_selectedPaymentMode),
            isRecurring: Value(_isRecurring),
            excludeFromExpenses: Value(_type.isExpense ? _excludeFromExpenses : false),
            receiptImagePath: Value(_receiptImagePath),
            isSynced: const Value(false),
          ),
        );
      } else {
        // Insert new
        await db.into(db.transactions).insert(
              TransactionsCompanion.insert(
                syncId: Value(const Uuid().v4()),
                amount: amount,
                type: _type.name,
                categoryId: categoryId,
                goalId: Value(_selectedGoal?.id),
                accountId: Value(_selectedAccount?.id),
                timestamp: _selectedDate,
                note: Value(
                  _noteController.text.isNotEmpty ? _noteController.text : null,
                ),
                paymentMode: Value(_selectedPaymentMode),
                isRecurring: Value(_isRecurring),
                excludeFromExpenses: Value(
                  _type.isExpense ? _excludeFromExpenses : false,
                ),
                receiptImagePath: Value(_receiptImagePath),
              ),
            );
      }

      // Apply new bank account balance if account selected
      if (_selectedAccount != null) {
        final currentAcc = await (db.select(db.bankAccounts)
              ..where((a) => a.id.equals(_selectedAccount!.id)))
            .getSingleOrNull() ?? _selectedAccount!;
        final isCredit = currentAcc.accountType == 'credit_card';
        final double newBal;
        if (isCredit) {
          // Credit card: expense accumulates debt; income/refund clears debt
          newBal = _type.isExpense
              ? currentAcc.balance + amount
              : (currentAcc.balance - amount).clamp(0.0, double.infinity);
        } else {
          newBal = _type.isExpense
              ? currentAcc.balance - amount
              : currentAcc.balance + amount;
        }
        await (db.update(db.bankAccounts)
              ..where((a) => a.id.equals(currentAcc.id)))
            .write(
          BankAccountsCompanion(
            balance: Value(newBal),
            updatedAt: Value(DateTime.now()),
          ),
        );
      }

      // Update goal's savedAmount if linked to a goal
      if (_selectedGoal != null) {
        final goal = await (db.select(
          db.goals,
        )..where((g) => g.id.equals(_selectedGoal!.id))).getSingleOrNull();

        if (goal != null) {
          final newSavedAmount = goal.savedAmount + amount;
          final isCompleted = newSavedAmount >= goal.targetAmount;

          await (db.update(
            db.goals,
          )..where((g) => g.id.equals(_selectedGoal!.id))).write(
            GoalsCompanion(
              savedAmount: Value(newSavedAmount),
              isCompleted: Value(isCompleted),
            ),
          );
        }
        ref.invalidate(activeGoalsProvider);
        ref.invalidate(activeGoalProvider);
      }

      // Update investment asset in Net Worth if category is Investment
      if (_type == TransactionType.expense && _selectedCategory != null) {
        final catName = _selectedCategory!.name.toLowerCase();
        if (catName == 'investments' || catName == 'investment') {
          final allAssets = await db.select(db.assets).get();
          final existingAsset = allAssets
              .where((a) =>
                  !a.isLiability &&
                  (a.type == 'investment' ||
                      a.name.toLowerCase().contains('investment')))
              .firstOrNull;
          if (existingAsset != null) {
            await (db.update(db.assets)..where((a) => a.id.equals(existingAsset.id)))
                .write(AssetsCompanion(
              value: Value(existingAsset.value + amount),
              updatedAt: Value(DateTime.now()),
              isSynced: const Value(false),
            ));
          } else {
            await db.into(db.assets).insert(
                  AssetsCompanion.insert(
                    name: 'Investments Portfolio',
                    type: 'investment',
                    value: amount,
                    isLiability: const Value(false),
                    isSynced: const Value(false),
                  ),
                );
          }
        }
      }

      // Learn from this transaction if note is provided
      if (_noteController.text.isNotEmpty) {
        final engine = ref.read(categorizationEngineProvider);
        await engine.learnFromCorrection(
          _noteController.text,
          _selectedCategory!.id,
        );
      }

      // Refresh dashboard & accounts
      ref.invalidate(dashboardStatsProvider);
      ref.invalidate(recentTransactionsProvider);
      ref.invalidate(allTransactionsProvider);
      ref.invalidate(budgetStatsProvider);
      ref.invalidate(netWorthProvider);
      ref.invalidate(monthlyNetWorthProvider);
      ref.invalidate(assetsProvider);
      ref.invalidate(bankAccountsStreamProvider);

      // Trigger background cloud sync if user is logged in
      final currentUser = ref.read(currentUserProvider);
      if (currentUser != null) {
        ref.read(syncNotifierProvider.notifier).triggerSync();
      }

      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final categoriesAsync = _type.isExpense
        ? ref.watch(expenseCategoriesProvider)
        : ref.watch(incomeCategoriesProvider);

    final currencySymbol = ref.watch(currencyProvider);

    return GlassScaffold(
      appBar: GlassAppBar(
        title: widget.transactionToEdit != null
            ? 'Edit Transaction'
            : (_type.isExpense ? 'Add Expense' : 'Add Income'),
        actions: [
          if (widget.transactionToEdit != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: AppTheme.danger),
              tooltip: 'Delete Transaction',
              onPressed: _isLoading ? null : _confirmAndDeleteTransaction,
            ),
          TextButton(
            onPressed: _isLoading ? null : _saveTransaction,
            child: _isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    'Save',
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: ElevatedButton(
            onPressed: _isLoading ? null : _saveTransaction,
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
              minimumSize: const Size(double.infinity, 52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              elevation: 2,
            ),
            child: _isLoading
                ? SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Theme.of(context).colorScheme.onPrimary,
                    ),
                  )
                : Text(
                    widget.transactionToEdit != null
                        ? 'Update Transaction'
                        : (_type.isExpense ? 'Save Expense' : 'Save Income'),
                    style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ),
      ),
      body: Form(
        key: _formKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Type Toggle
              Container(
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildTypeToggle(
                        'Expense',
                        TransactionType.expense,
                        colorScheme.error,
                      ),
                    ),
                    Expanded(
                      child: _buildTypeToggle(
                        'Income',
                        TransactionType.income,
                        Colors.green,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Amount Input
              Text('Amount', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[\d,.]')),
                ],
                style: GoogleFonts.outfit(
                  fontSize: 40,
                  fontWeight: FontWeight.bold,
                ),
                decoration: InputDecoration(
                  prefixText: '$currencySymbol ',
                  prefixStyle: GoogleFonts.outfit(
                    fontSize: 40,
                    fontWeight: FontWeight.bold,
                    color: colorScheme.primary,
                  ),
                  hintText: '0',
                  hintStyle: GoogleFonts.outfit(
                    fontSize: 40,
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurfaceVariant.withAlpha(100),
                  ),
                  border: InputBorder.none,
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Enter amount';
                  }
                  final parsed = double.tryParse(value.replaceAll(',', ''));
                  if (parsed == null || parsed <= 0) {
                    return 'Invalid amount';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 8),

              // Quick Amount Preset Chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [100, 500, 1000, 2000, 5000].map((preset) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        label: Text('+$currencySymbol$preset'),
                        onPressed: () {
                          final current = double.tryParse(_amountController.text.replaceAll(',', '')) ?? 0;
                          final updated = current + preset;
                          _amountController.text = updated % 1 == 0 ? updated.toInt().toString() : updated.toStringAsFixed(2);
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 20),

              // Note Input (triggers auto-categorization)
              Text('Note (optional)', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              TextFormField(
                controller: _noteController,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: 'e.g., Swiggy order, Uber ride',
                  suffixIcon: _isSuggestingCategory
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : null,
                ),
                onChanged: (value) {
                  // Debounce auto-categorization
                  Future.delayed(const Duration(milliseconds: 500), () {
                    if (_noteController.text == value) {
                      _suggestCategory(value);
                    }
                  });
                },
              ),
              const SizedBox(height: 24),

              // Category Selection
              Row(
                children: [
                  Text('Category', style: theme.textTheme.labelLarge),
                  if (_selectedCategory != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Auto-suggested',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              categoriesAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Text('Error: $e'),
                data: (categories) => Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: categories.map((category) {
                    final isSelected = _selectedCategory?.id == category.id;
                    return FilterChip(
                      selected: isSelected,
                      label: Text(category.name),
                      avatar: Icon(_getCategoryIcon(category.icon), size: 18),
                      onSelected: (_) {
                        setState(() {
                          _selectedCategory = category;
                          if (_type.isExpense &&
                              !_hasManuallyToggledExclusion) {
                            _excludeFromExpenses =
                                TransactionClassifier.isCapitalCategory(
                                  category,
                                ) ||
                                _selectedGoal != null;
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 24),

              // Goal Selection (only for expenses)
              if (_type.isExpense) ...[
                Row(
                  children: [
                    Text(
                      'Link to Goal (optional)',
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.savings_outlined,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ref
                    .watch(activeGoalsProvider)
                    .when(
                      loading: () => const SizedBox(
                        height: 40,
                        child: Center(
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                      error: (e, _) => Text('Error loading goals: $e'),
                      data: (goals) {
                        if (goals.isEmpty) {
                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest
                                  .withAlpha(100),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.info_outline,
                                  size: 18,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'No active goals. Create one to link expenses.',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: goals.map((goal) {
                            final isSelected = _selectedGoal?.id == goal.id;
                            final progress =
                                (goal.savedAmount / goal.targetAmount).clamp(
                                  0.0,
                                  1.0,
                                );
                            return FilterChip(
                              selected: isSelected,
                              label: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(goal.name),
                                  Text(
                                    '${Formatters.compactCurrency(goal.savedAmount)} / ${Formatters.compactCurrency(goal.targetAmount)}',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: isSelected
                                          ? colorScheme.onSecondaryContainer
                                          : colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                              avatar: Stack(
                                alignment: Alignment.center,
                                children: [
                                  CircularProgressIndicator(
                                    value: progress,
                                    strokeWidth: 2,
                                    backgroundColor:
                                        colorScheme.surfaceContainerHighest,
                                    color: colorScheme.primary,
                                  ),
                                  Icon(
                                    Icons.flag,
                                    size: 12,
                                    color: colorScheme.primary,
                                  ),
                                ],
                              ),
                              onSelected: (_) {
                                setState(() {
                                  if (isSelected) {
                                    _selectedGoal = null;
                                  } else {
                                    _selectedGoal = goal;
                                  }
                                  if (_type.isExpense &&
                                      !_hasManuallyToggledExclusion) {
                                    _excludeFromExpenses =
                                        _selectedGoal != null ||
                                        TransactionClassifier.isCapitalCategory(
                                          _selectedCategory,
                                        );
                                  }
                                });
                              },
                            );
                          }).toList(),
                        );
                      },
                    ),
                const SizedBox(height: 24),
              ],

              // Payment Mode Selection
              if (_type.isExpense) ...[
                Text('Payment Mode', style: theme.textTheme.labelLarge),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children:
                      [
                        'Cash',
                        'UPI',
                        'Debit Card',
                        'Credit Card',
                        'Net Banking',
                      ].map((mode) {
                        final isSelected = _selectedPaymentMode == mode;
                        return ChoiceChip(
                          label: Text(mode),
                          selected: isSelected,
                          onSelected: (selected) {
                            setState(() {
                              _selectedPaymentMode = selected ? mode : null;
                            });
                          },
                          avatar: isSelected
                              ? Icon(
                                  Icons.check,
                                  size: 18,
                                  color: colorScheme.onSecondaryContainer,
                                )
                              : null,
                        );
                      }).toList(),
                ),
                const SizedBox(height: 24),
              ],

              // Bank Account Selection
              Row(
                children: [
                  Text('Bank Account / Card', style: theme.textTheme.labelLarge),
                  const SizedBox(width: 8),
                  Icon(Icons.account_balance_outlined, size: 16, color: colorScheme.primary),
                ],
              ),
              const SizedBox(height: 12),
              ref.watch(bankAccountsStreamProvider).when(
                    loading: () => const SizedBox(
                      height: 36,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    error: (err, stack) => const SizedBox.shrink(),
                    data: (accounts) => Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: accounts.map((acc) {
                        final isSelected = _selectedAccount?.id == acc.id;
                        return ChoiceChip(
                          avatar: Icon(
                            acc.accountType == 'credit_card'
                                ? Icons.credit_card
                                : Icons.account_balance,
                            size: 16,
                          ),
                          label: Text(
                            acc.accountNumberLast4 != null
                                ? '${acc.name} (••${acc.accountNumberLast4})'
                                : acc.name,
                          ),
                          selected: isSelected,
                          onSelected: (selected) {
                            setState(() {
                              _selectedAccount = selected ? acc : null;
                            });
                          },
                        );
                      }).toList(),
                    ),
                  ),
              const SizedBox(height: 24),

              // Date Selection
              Text('Date', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              InkWell(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _selectedDate,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now(),
                  );
                  if (picked != null) {
                    setState(() => _selectedDate = picked);
                  }
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colorScheme.outline.withAlpha(50),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.calendar_today, color: colorScheme.primary),
                      const SizedBox(width: 12),
                      Text(
                        Formatters.date(_selectedDate),
                        style: theme.textTheme.bodyLarge,
                      ),
                      const Spacer(),
                      Text(
                        Formatters.relativeDate(_selectedDate),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Recurring Monthly Transaction Switch
              GlassContainer(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(
                    Icons.repeat,
                    color: _isRecurring ? colorScheme.primary : colorScheme.onSurfaceVariant,
                  ),
                  title: Text(
                    'Recurring Transaction',
                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Repeats monthly on this day',
                    style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                  value: _isRecurring,
                  onChanged: (val) => setState(() => _isRecurring = val),
                ),
              ),
              if (_type.isExpense) ...[
                const SizedBox(height: 12),
                GlassContainer(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: Icon(
                      Icons.savings_outlined,
                      color: _excludeFromExpenses
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    title: Text(
                      'Exclude from Expense List',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      'Counts in cash balance & savings rate, hidden from spending charts',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    value: _excludeFromExpenses,
                    onChanged: (val) => setState(() {
                      _excludeFromExpenses = val;
                      _hasManuallyToggledExclusion = true;
                    }),
                  ),
                ),
              ],
              const SizedBox(height: 24),

              // Receipt/Photo Section
              Text(
                'Receipt / Photo (optional)',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 12),
              if (_receiptImagePath != null) ...[
                Stack(
                  alignment: Alignment.topRight,
                  children: [
                    GestureDetector(
                      onTap: () {
                        // Show full-screen image
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => Scaffold(
                              appBar: AppBar(
                                title: const Text('Receipt'),
                                backgroundColor: Colors.black,
                              ),
                              body: Center(
                                child: InteractiveViewer(
                                  child: Image.file(
                                    File(_receiptImagePath!),
                                    fit: BoxFit.contain,
                                    errorBuilder: (context, error, stackTrace) {
                                      return Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.broken_image,
                                            size: 64,
                                            color: Colors.white54,
                                          ),
                                          const SizedBox(height: 16),
                                          Text(
                                            'Image not found',
                                            style: TextStyle(
                                              color: Colors.white54,
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                              backgroundColor: Colors.black,
                            ),
                          ),
                        );
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(
                          File(_receiptImagePath!),
                          height: 200,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) {
                            return Container(
                              height: 200,
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.broken_image,
                                    size: 48,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Image not found',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: CircleAvatar(
                        backgroundColor: colorScheme.surface,
                        child: IconButton(
                          icon: Icon(Icons.close, color: colorScheme.error),
                          onPressed: () {
                            setState(() => _receiptImagePath = null);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              OutlinedButton.icon(
                onPressed: _showImagePickerOptions,
                icon: Icon(
                  _receiptImagePath != null ? Icons.edit : Icons.camera_alt,
                ),
                label: Text(
                  _receiptImagePath != null ? 'Change Photo' : 'Add Photo',
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                ),
              ),
              if (widget.transactionToEdit != null) ...[
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _isLoading ? null : _confirmAndDeleteTransaction,
                  icon: const Icon(Icons.delete_outline, color: AppTheme.danger),
                  label: const Text(
                    'Delete Transaction',
                    style: TextStyle(
                      color: AppTheme.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                    side: const BorderSide(color: AppTheme.danger),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTypeToggle(
    String label,
    TransactionType type,
    Color activeColor,
  ) {
    final isSelected = _type == type;
    final colorScheme = Theme.of(context).colorScheme;

    return GestureDetector(
      onTap: () => setState(() {
        _type = type;
        _selectedCategory = null; // Reset category on type change
        _selectedGoal = null; // Reset goal on type change
        _excludeFromExpenses = false;
        _hasManuallyToggledExclusion = false;
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: isSelected ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w600,
              color: isSelected ? Colors.white : colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  IconData _getCategoryIcon(String iconName) {
    final iconMap = {
      'restaurant': Icons.restaurant,
      'directions_car': Icons.directions_car,
      'shopping_bag': Icons.shopping_bag,
      'movie': Icons.movie,
      'receipt_long': Icons.receipt_long,
      'local_hospital': Icons.local_hospital,
      'school': Icons.school,
      'spa': Icons.spa,
      'local_grocery_store': Icons.local_grocery_store,
      'more_horiz': Icons.more_horiz,
      'work': Icons.work,
      'laptop': Icons.laptop,
      'trending_up': Icons.trending_up,
      'attach_money': Icons.attach_money,
      'card_giftcard': Icons.card_giftcard,
      'savings': Icons.savings,
      'show_chart': Icons.show_chart,
      'family_restroom': Icons.family_restroom,
    };
    return iconMap[iconName] ?? Icons.category;
  }
}
