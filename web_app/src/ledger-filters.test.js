import test from 'node:test';
import assert from 'node:assert/strict';

import {
  DEFAULT_CATEGORIES,
  isCapitalCategory,
  isTransferTransaction,
  isCapitalAllocation,
  isExcludedFromExpenses,
  isConsumptionExpense,
  getNonExpenseBadgeLabel,
} from './utils/icons.js';
import { AllTransactionsPage } from './pages/all-transactions.js';
import { DashboardPage } from './pages/dashboard.js';
import { BudgetPage } from './pages/budget.js';

function createFixtureState() {
  const now = new Date();
  const currMonthDate = (day) =>
    new Date(now.getFullYear(), now.getMonth(), Math.min(day, 28), 12, 0, 0).toISOString();
  const prevMonthDate = (day) =>
    new Date(now.getFullYear(), now.getMonth() - 1, Math.min(day, 28), 12, 0, 0).toISOString();

  const categories = [
    { id: 'c_salary', name: 'Salary', icon: 'work', type: 'income', exclude_from_expenses: false },
    { id: 'c_invest_inc', name: 'Investment', icon: 'payments', type: 'income', exclude_from_expenses: false },
    { id: 'c_food', name: 'Food & Dining', icon: 'restaurant', type: 'expense', monthly_budget: 15000, exclude_from_expenses: false },
    { id: 'c_shop', name: 'Shopping', icon: 'shopping_bag', type: 'expense', monthly_budget: 10000, exclude_from_expenses: false },
    { id: 'c_save', name: 'Savings', icon: 'savings', type: 'expense', exclude_from_expenses: true },
    { id: 'c_inv', name: 'Investments', icon: 'trending_up', type: 'expense', monthly_budget: 30000, exclude_from_expenses: true },
  ];

  const accounts = [
    { id: 'acc-1', name: 'HDFC Savings', account_type: 'savings' },
  ];

  const transactions = [
    {
      id: 't_sal',
      amount: 100000,
      type: 'income',
      category_id: 'c_salary',
      account_id: 'acc-1',
      payment_mode: 'Bank',
      note: 'Salary Credit',
      timestamp: currMonthDate(1),
    },
    {
      id: 't_food',
      amount: 12000,
      type: 'expense',
      category_id: 'c_food',
      account_id: 'acc-1',
      payment_mode: 'UPI',
      note: 'Groceries & Dining',
      timestamp: currMonthDate(3),
    },
    {
      id: 't_shop_flagged',
      amount: 5000,
      type: 'expense',
      category_id: 'c_shop',
      account_id: 'acc-1',
      payment_mode: 'UPI',
      note: 'Recurring Deposit Transfer',
      exclude_from_expenses: true,
      timestamp: currMonthDate(4),
    },
    {
      id: 't_sip',
      amount: 25000,
      type: 'expense',
      category_id: 'c_inv',
      account_id: 'acc-1',
      payment_mode: 'Bank',
      note: 'Nifty 50 Index SIP',
      exclude_from_expenses: true,
      is_recurring: true,
      timestamp: currMonthDate(5),
    },
    {
      id: 't_save_goal',
      amount: 8000,
      type: 'expense',
      category_id: 'c_save',
      goal_id: 'g-1',
      account_id: 'acc-1',
      payment_mode: 'Bank',
      note: 'Emergency Corpus',
      timestamp: currMonthDate(6),
    },
    {
      id: 't_cc_transfer',
      amount: 6000,
      type: 'transfer',
      category_id: 'c_food',
      account_id: 'acc-1',
      payment_mode: 'Bank',
      note: 'Credit Card Bill Payment',
      timestamp: currMonthDate(7),
    },
    {
      id: 't_prev_food',
      amount: 4000,
      type: 'expense',
      category_id: 'c_food',
      account_id: 'acc-1',
      payment_mode: 'Cash',
      note: 'Last Month Food',
      timestamp: prevMonthDate(12),
    },
  ];

  return {
    categories,
    accounts,
    transactions,
    dateFilter: 'thisMonth',
    userSettings: { carryForwardEnabled: false, monthlyIncome: 100000 },
  };
}

function resetLedgerState() {
  const now = new Date();
  AllTransactionsPage.selectedMonth = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`;
  AllTransactionsPage.activeTypeFilter = 'all';
  AllTransactionsPage.hideExcludedInAll = false;
  AllTransactionsPage.activeCategoryFilter = [];
  AllTransactionsPage.activePaymentFilter = null;
  AllTransactionsPage.activeAccountFilter = null;
  AllTransactionsPage.activeDateFilter = null;
  AllTransactionsPage.sortBy = 'newest';
  AllTransactionsPage.searchQuery = '';
}

test('Transaction classifier distinguishes capital categories, transfers, and manual exclusions', () => {
  const { categories, transactions } = createFixtureState();

  const invDefault = DEFAULT_CATEGORIES.find(c => c.name === 'Investments');
  const saveDefault = DEFAULT_CATEGORIES.find(c => c.name === 'Savings');
  assert.equal(invDefault.exclude_from_expenses, true);
  assert.equal(saveDefault.exclude_from_expenses, true);

  assert.equal(isCapitalCategory(categories.find(c => c.id === 'c_invest_inc')), false);
  assert.equal(isCapitalCategory(categories.find(c => c.id === 'c_inv')), true);

  const byId = id => transactions.find(t => t.id === id);
  assert.equal(isConsumptionExpense(categories, byId('t_food')), true);
  assert.equal(isConsumptionExpense(categories, byId('t_sip')), false);
  assert.equal(isConsumptionExpense(categories, byId('t_save_goal')), false);
  assert.equal(isConsumptionExpense(categories, byId('t_shop_flagged')), false);
  assert.equal(isConsumptionExpense(categories, byId('t_cc_transfer')), false);

  assert.equal(isCapitalAllocation(categories, byId('t_cc_transfer')), false);
  assert.equal(isTransferTransaction(byId('t_cc_transfer')), true);
  assert.equal(isExcludedFromExpenses(categories, byId('t_cc_transfer')), true);

  assert.equal(getNonExpenseBadgeLabel(categories, byId('t_sip')), 'Investment');
  assert.equal(getNonExpenseBadgeLabel(categories, byId('t_save_goal')), 'Goal Deposit');
  assert.equal(getNonExpenseBadgeLabel(categories, byId('t_shop_flagged')), 'Excluded');
  assert.equal(getNonExpenseBadgeLabel(categories, byId('t_cc_transfer')), 'Transfer');
  assert.equal(getNonExpenseBadgeLabel(categories, byId('t_food')), null);
});

test('AllTransactionsPage filters by month, excludes savings/inv/transfers from Expenses tab, and syncs charts', () => {
  resetLedgerState();
  const state = createFixtureState();

  // Default current month excludes previous month row
  let list = AllTransactionsPage.getFilteredTransactions(state);
  assert.equal(list.some(t => t.id === 't_prev_food'), false);
  assert.equal(list.length, 6);

  // Expenses tab strictly shows pure consumption spend
  AllTransactionsPage.activeTypeFilter = 'expense';
  list = AllTransactionsPage.getFilteredTransactions(state);
  assert.deepEqual(list.map(t => t.id), ['t_food']);

  // Savings & Inv. tab isolates SIPs, goals, transfers, and flagged rows
  AllTransactionsPage.activeTypeFilter = 'capital';
  list = AllTransactionsPage.getFilteredTransactions(state);
  assert.deepEqual(
    list.map(t => t.id).sort(),
    ['t_cc_transfer', 't_save_goal', 't_shop_flagged', 't_sip']
  );

  // All tab with Hide Savings & Inv. keeps consumption + income only
  AllTransactionsPage.activeTypeFilter = 'all';
  AllTransactionsPage.hideExcludedInAll = true;
  list = AllTransactionsPage.getFilteredTransactions(state);
  assert.deepEqual(list.map(t => t.id).sort(), ['t_food', 't_sal']);

  // Reset exclusion toggle & check Donut category breakdown reflects consumption only
  AllTransactionsPage.hideExcludedInAll = false;
  const chartEligible = AllTransactionsPage.getChartEligibleTransactions(state);
  const breakdown = AllTransactionsPage.getCategoryBreakdown(chartEligible, state.categories, 'all');
  assert.equal(breakdown.total, 12000);
  assert.deepEqual(breakdown.items.map(i => i.name), ['Food & Dining']);

  // Timeline tracks full month without slicing and records consumption vs capital separately
  const timeline = AllTransactionsPage.getTimelineData(chartEligible, state.categories, AllTransactionsPage.selectedMonth);
  assert.equal(timeline.labels.length, 6);
  assert.equal(timeline.expenseData.reduce((a, b) => a + b, 0), 12000);
  assert.equal(timeline.capitalData.reduce((a, b) => a + b, 0), 38000);

  // Month shift shows previous month entry
  AllTransactionsPage.selectedMonth = AllTransactionsPage.shiftMonthKey(AllTransactionsPage.selectedMonth, -1);
  list = AllTransactionsPage.getFilteredTransactions(state);
  assert.deepEqual(list.map(t => t.id), ['t_prev_food']);

  // All Months shows everything across months & highest sort orders properly
  AllTransactionsPage.selectedMonth = null;
  AllTransactionsPage.sortBy = 'highest';
  list = AllTransactionsPage.getFilteredTransactions(state);
  assert.equal(list.length, 7);
  assert.equal(list[0].id, 't_sal');
});

test('DashboardPage stats and top categories exclude capital/transfers and compute consumption savingsRate', () => {
  const state = createFixtureState();
  const stats = DashboardPage.calculateStats(state);

  assert.equal(stats.totalIncome, 100000);
  assert.equal(stats.consumptionExpenses, 12000);
  assert.equal(stats.capitalAllocations, 38000); // 25k + 8k + 5k
  assert.equal(stats.totalExpenses, 50000); // transfers excluded
  assert.equal(stats.balance, 50000);
  assert.equal(stats.savingsRate, 88); // (100000 - 12000) / 100000

  const topCats = DashboardPage.getTopCategories(state, stats.consumptionExpenses, 'dark', 'expense');
  assert.deepEqual(topCats.map(c => c.name), ['Food & Dining']);
  assert.equal(topCats[0].amount, 12000);
});

test('BudgetPage excludes capital categories and flagged consumption entries from budgets and averages', () => {
  const state = createFixtureState();
  const now = new Date();
  BudgetPage.currentDate = new Date(now.getFullYear(), now.getMonth(), 1);

  const budgetStats = BudgetPage.calculateBudgetStats(state);
  assert.equal(
    budgetStats.categoryStats.some(c => c.name === 'Investments' || c.name === 'Savings'),
    false
  );
  const shopBudget = budgetStats.categoryStats.find(c => c.name === 'Shopping');
  const foodBudget = budgetStats.categoryStats.find(c => c.name === 'Food & Dining');
  assert.equal(shopBudget.spent, 0); // t_shop_flagged was excluded
  assert.equal(foodBudget.spent, 12000); // t_cc_transfer excluded
});
