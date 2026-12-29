import '../../../core/database/database.dart';

/// Centralized classification rules for distinguishing true lifestyle
/// consumption expenses from capital allocations (savings, investments, goals)
/// and internal account transfers (such as credit card bill payments).
class TransactionClassifier {
  TransactionClassifier._();

  static const Set<String> _legacyCapitalCategoryNames = {
    'savings',
    'investments',
    'investment',
  };

  static const Set<String> _legacyCapitalIcons = {
    'savings',
    'show_chart',
    'trending_up',
  };

  /// Returns true if a category name matches legacy savings/investment names.
  static bool isLegacyCapitalCategoryName(String? name) {
    if (name == null) return false;
    return _legacyCapitalCategoryNames.contains(name.trim().toLowerCase());
  }

  /// Returns true if [category] represents a non-consumption capital category
  /// (Savings, Investments, or any category flagged with [excludeFromExpenses]).
  static bool isCapitalCategory(Category? category) {
    if (category == null) return false;
    if (category.type == 'income') return false;
    if (category.excludeFromExpenses) return true;
    final name = category.name.trim().toLowerCase();
    final icon = category.icon.trim().toLowerCase();
    return _legacyCapitalCategoryNames.contains(name) ||
        _legacyCapitalIcons.contains(icon);
  }

  /// Returns true for internal/settlement transfers (e.g. credit card bill payments).
  static bool isTransfer(Transaction tx) => tx.type == 'transfer';

  /// Returns true if [tx] is an investment category transaction (type == 'expense').
  static bool isInvestment(Transaction tx, Category? category) {
    if (tx.type != 'expense' || category == null) return false;
    final name = category.name.trim().toLowerCase();
    final icon = category.icon.trim().toLowerCase();
    return name == 'investments' ||
        name == 'investment' ||
        icon == 'show_chart' ||
        icon == 'trending_up';
  }

  /// Returns true if [tx] is a capital allocation (savings, investment,
  /// goal contribution, or explicitly excluded non-consumption outflow).
  static bool isCapitalAllocation(Transaction tx, Category? category) {
    if (tx.type != 'expense') return false;
    return tx.excludeFromExpenses ||
        tx.goalId != null ||
        isCapitalCategory(category);
  }

  /// Returns true if [tx] should be excluded from expense lists,
  /// spending charts, daily burn velocity, and consumption insights.
  static bool isExcludedFromExpenses(Transaction tx, Category? category) {
    if (tx.type == 'income') return false;
    if (tx.type == 'transfer') return true;
    return isCapitalAllocation(tx, category);
  }

  /// Returns true only for true lifestyle / consumption expenses.
  static bool isConsumptionExpense(Transaction tx, Category? category) {
    return tx.type == 'expense' && !isExcludedFromExpenses(tx, category);
  }

  /// User-facing badge label for non-consumption outflows.
  static String? nonExpenseBadgeLabel(Transaction tx, Category? category) {
    if (tx.type == 'transfer') return 'Transfer';
    if (tx.type != 'expense') return null;
    if (isInvestment(tx, category)) return 'Investment';
    if (tx.goalId != null) return 'Goal Deposit';
    final catName = category?.name.trim().toLowerCase() ?? '';
    if (catName == 'savings' || category?.icon == 'savings') return 'Savings';
    if (tx.excludeFromExpenses || (category?.excludeFromExpenses ?? false)) {
      return 'Excluded';
    }
    return null;
  }
}
