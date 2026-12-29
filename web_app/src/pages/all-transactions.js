/* Modern Financial Transactions Ledger Module */
import { Chart, registerables } from 'chart.js';
import { Formatters } from '../utils/formatters.js';
import {
  IconHelper,
  findCategory,
  isTransferTransaction,
  isCapitalAllocation,
  isExcludedFromExpenses,
  isConsumptionExpense,
  getTransactionFlowKind,
  getNonExpenseBadgeLabel,
} from '../utils/icons.js';
import { DbService } from '../db.js';
import { getTheme, isLightTheme, getThemePalette } from '../utils/theme.js';

Chart.register(...registerables);

let ledgerCategoryChartInstance = null;
let ledgerTimelineChartInstance = null;

function defaultCurrentMonthKey() {
  const now = new Date();
  return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`;
}

export const AllTransactionsPage = {
  selectedMonth: defaultCurrentMonthKey(), // 'YYYY-MM' or null for All Months
  activeTypeFilter: 'all', // 'all', 'expense', 'capital', 'income', 'recurring'
  hideExcludedInAll: false,
  activeCategoryFilter: [], // array of category names (empty = all)
  activePaymentFilter: null, // payment mode string or null
  activeAccountFilter: null, // account id/sync_id string or null
  activeDateFilter: null, // 'YYYY-MM-DD' or null
  sortBy: 'newest', // 'newest', 'oldest', 'highest', 'lowest'
  searchQuery: '',

  getMonthKey(timestamp) {
    const d = new Date(timestamp);
    if (Number.isNaN(d.getTime())) return null;
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
  },

  getDateKey(timestamp) {
    const d = new Date(timestamp);
    if (Number.isNaN(d.getTime())) return '';
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  },

  formatMonthLabel(monthKey) {
    if (!monthKey) return 'All Months';
    const [y, m] = monthKey.split('-').map(Number);
    if (!y || !m) return monthKey;
    return new Date(y, m - 1, 1).toLocaleDateString('en-US', {
      month: 'long',
      year: 'numeric',
    });
  },

  formatShortMonth(monthKey) {
    if (!monthKey) return 'All';
    const [y, m] = monthKey.split('-').map(Number);
    if (!y || !m) return monthKey;
    return new Date(y, m - 1, 1).toLocaleDateString('en-US', {
      month: 'short',
      year: '2-digit',
    });
  },

  shiftMonthKey(monthKey, delta) {
    const baseKey = monthKey || defaultCurrentMonthKey();
    const [y, m] = baseKey.split('-').map(Number);
    const d = new Date(y, m - 1 + delta, 1);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
  },

  getSelectedCategorySet() {
    if (Array.isArray(this.activeCategoryFilter)) {
      return new Set(this.activeCategoryFilter.map(c => String(c).toLowerCase()));
    }
    if (typeof this.activeCategoryFilter === 'string' && this.activeCategoryFilter.trim()) {
      return new Set([this.activeCategoryFilter.trim().toLowerCase()]);
    }
    return new Set();
  },

  getSelectedCategoryList() {
    if (Array.isArray(this.activeCategoryFilter)) {
      return this.activeCategoryFilter;
    }
    if (typeof this.activeCategoryFilter === 'string' && this.activeCategoryFilter.trim()) {
      return [this.activeCategoryFilter.trim()];
    }
    return [];
  },

  resolveAccountName(accounts = [], tx) {
    const accId = tx.accountId || tx.account_id;
    if (!accId || !Array.isArray(accounts)) return '';
    const match = accounts.find(
      a => String(a.id) === String(accId) || (a.sync_id && String(a.sync_id) === String(accId))
    );
    return match ? (match.name || match.bankName || match.bank_name || '') : '';
  },

  isRecurringTx(tx, recurringKeys = new Set()) {
    const isTemplate = Boolean(tx.isRecurring || tx.is_recurring);
    const isInstance = Boolean(
      tx.is_recurring_instance ||
      tx.isRecurringInstance ||
      tx.recurring_parent_id ||
      tx.recurringParentId
    );
    const key = `${String(tx.categoryId || tx.category_id)}_${(tx.note || '').trim().toLowerCase()}_${Number(tx.amount || 0)}`;
    const isLinkedRecurring = tx.type === 'expense' && recurringKeys.has(key);
    return isTemplate || isInstance || isLinkedRecurring;
  },

  getMonthScopedTransactions(state) {
    const txs = state.transactions || [];
    if (!this.selectedMonth) return [...txs];
    return txs.filter(t => this.getMonthKey(t.timestamp) === this.selectedMonth);
  },

  getQuickMonthOptions(transactions = []) {
    const countMap = {};
    transactions.forEach(t => {
      const k = this.getMonthKey(t.timestamp);
      if (k) countMap[k] = (countMap[k] || 0) + 1;
    });
    const currentKey = defaultCurrentMonthKey();
    const prevKey = this.shiftMonthKey(currentKey, -1);
    if (!countMap[currentKey]) countMap[currentKey] = 0;
    if (this.selectedMonth && !(this.selectedMonth in countMap)) {
      countMap[this.selectedMonth] = 0;
    }

    const keys = Object.keys(countMap).sort((a, b) => b.localeCompare(a));
    // Prioritize selectedMonth, currentKey, prevKey, and recent active months (up to 6)
    const ordered = [];
    const pushUnique = (k) => {
      if (k && !ordered.includes(k)) ordered.push(k);
    };
    pushUnique(currentKey);
    pushUnique(prevKey);
    if (this.selectedMonth) pushUnique(this.selectedMonth);
    keys.forEach(k => pushUnique(k));

    return ordered.slice(0, 6).map(k => ({
      key: k,
      label: this.formatShortMonth(k),
      count: countMap[k] || 0,
    }));
  },

  // Base filtered transactions before category filter (used to sync Donut/Category strip cleanly)
  getChartEligibleTransactions(state) {
    const categories = state.categories || [];
    const accounts = state.accounts || [];
    const allTxs = state.transactions || [];
    const monthScoped = this.getMonthScopedTransactions(state);

    const recurringKeys = new Set(
      allTxs
        .filter(t => t.type === 'expense' && (t.isRecurring || t.is_recurring))
        .map(t => `${String(t.categoryId || t.category_id)}_${(t.note || '').trim().toLowerCase()}_${Number(t.amount || 0)}`)
    );

    return monthScoped.filter(t => {
      const isIncome = t.type === 'income';
      const isConsumption = isConsumptionExpense(categories, t);
      const isCapitalOrTransfer =
        isCapitalAllocation(categories, t) || isTransferTransaction(t);

      if (this.activeTypeFilter === 'income' && !isIncome) return false;
      if (this.activeTypeFilter === 'expense' && !isConsumption) return false;
      if (this.activeTypeFilter === 'capital' && !isCapitalOrTransfer) return false;
      if (this.activeTypeFilter === 'recurring' && !this.isRecurringTx(t, recurringKeys)) return false;
      if (
        this.activeTypeFilter === 'all' &&
        this.hideExcludedInAll &&
        isExcludedFromExpenses(categories, t)
      ) {
        return false;
      }

      if (this.activePaymentFilter) {
        const mode = (t.paymentMode || t.payment_mode || 'Cash').trim().toLowerCase();
        if (mode !== this.activePaymentFilter.toLowerCase()) return false;
      }

      if (this.activeAccountFilter) {
        const accId = String(t.accountId || t.account_id || '');
        if (accId !== String(this.activeAccountFilter)) return false;
      }

      if (this.searchQuery && this.searchQuery.trim() !== '') {
        const query = this.searchQuery.trim().toLowerCase();
        const cat = findCategory(categories, t.categoryId || t.category_id);
        const accName = this.resolveAccountName(accounts, t).toLowerCase();
        const badge = (getNonExpenseBadgeLabel(categories, t) || '').toLowerCase();
        const noteMatch = (t.note || '').toLowerCase().includes(query);
        const catMatch = (cat?.name || '').toLowerCase().includes(query);
        const modeMatch = (t.paymentMode || t.payment_mode || '').toLowerCase().includes(query);
        const amtStr = String(t.amount || '');
        const amtFormatted = Formatters.currency(t.amount || 0).toLowerCase();
        const amtMatch = amtStr.includes(query) || amtFormatted.includes(query);
        const accMatch = accName.includes(query);
        const badgeMatch = badge.includes(query);
        if (!noteMatch && !catMatch && !modeMatch && !amtMatch && !accMatch && !badgeMatch) {
          return false;
        }
      }

      return true;
    });
  },

  getCategoryBreakdown(transactions, categories, activeType = 'all', themeId = 'dark') {
    const categoryMap = {};
    let totalTarget = 0;

    transactions.forEach(t => {
      let include = false;
      if (activeType === 'income') {
        include = t.type === 'income';
      } else if (activeType === 'capital') {
        include = isCapitalAllocation(categories, t) || isTransferTransaction(t);
      } else if (activeType === 'recurring') {
        include = isConsumptionExpense(categories, t);
      } else {
        // Both 'expense' and 'all' chart consumption spending cleanly (excluding Savings/Inv/Transfers)
        include = isConsumptionExpense(categories, t);
      }

      if (include) {
        const cat = findCategory(categories, t.categoryId || t.category_id);
        const name = cat ? cat.name : 'Other';
        const icon = cat ? cat.icon : 'category';

        if (!categoryMap[name]) {
          categoryMap[name] = { name, icon, amount: 0, count: 0 };
        }
        categoryMap[name].amount += Number(t.amount || 0);
        categoryMap[name].count += 1;
        totalTarget += Number(t.amount || 0);
      }
    });

    const palette = getThemePalette(themeId);
    const sorted = Object.values(categoryMap).sort((a, b) => b.amount - a.amount);
    const items = sorted.map((c, idx) => ({
      ...c,
      color: palette[idx % palette.length],
      percent: totalTarget > 0 ? Math.round((c.amount / totalTarget) * 100) : 0,
    }));

    return { items, total: totalTarget, activeType };
  },

  getTimelineData(transactions, categories = [], selectedMonth = undefined) {
    const daysMap = {};
    const sortedTx = [...transactions].sort((a, b) => new Date(a.timestamp) - new Date(b.timestamp));

    sortedTx.forEach(t => {
      const d = new Date(t.timestamp);
      if (Number.isNaN(d.getTime())) return;
      const dateKey = this.getDateKey(d);
      const shortLabel = d.toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
      if (!daysMap[dateKey]) {
        daysMap[dateKey] = {
          dateKey,
          label: shortLabel,
          expense: 0,
          capital: 0,
          income: 0,
          count: 0,
        };
      }
      if (t.type === 'income') {
        daysMap[dateKey].income += Number(t.amount || 0);
      } else if (isConsumptionExpense(categories, t)) {
        daysMap[dateKey].expense += Number(t.amount || 0);
      } else if (isCapitalAllocation(categories, t)) {
        daysMap[dateKey].capital += Number(t.amount || 0);
      }
      daysMap[dateKey].count += 1;
    });

    const dayEntries = Object.values(daysMap).sort((a, b) => a.dateKey.localeCompare(b.dateKey));
    const effectiveMonth = selectedMonth === undefined ? this.selectedMonth : selectedMonth;
    // Show ALL days for the selected month; only cap All Months view at recent 30 active days
    const visibleEntries = effectiveMonth ? dayEntries : dayEntries.slice(-30);

    return {
      dateKeys: visibleEntries.map(v => v.dateKey),
      labels: visibleEntries.map(v => v.label),
      expenseData: visibleEntries.map(v => v.expense),
      capitalData: visibleEntries.map(v => v.capital),
      incomeData: visibleEntries.map(v => v.income),
      daysMap,
    };
  },

  getFilteredTransactions(state) {
    const categories = state.categories || [];
    const selectedCats = this.getSelectedCategorySet();
    const base = this.getChartEligibleTransactions(state);

    const filtered = base.filter(t => {
      if (selectedCats.size > 0) {
        const cat = findCategory(categories, t.categoryId || t.category_id);
        const catName = (cat ? cat.name : 'Other').toLowerCase();
        if (!selectedCats.has(catName)) return false;
      }

      if (this.activeDateFilter) {
        const dateKey = this.getDateKey(t.timestamp);
        const shortLabel = new Date(t.timestamp).toLocaleDateString('en-US', {
          month: 'short',
          day: 'numeric',
        });
        if (dateKey !== this.activeDateFilter && shortLabel !== this.activeDateFilter) {
          return false;
        }
      }

      return true;
    });

    return filtered.sort((a, b) => {
      switch (this.sortBy) {
        case 'oldest':
          return new Date(a.timestamp) - new Date(b.timestamp);
        case 'highest':
          return Number(b.amount || 0) - Number(a.amount || 0);
        case 'lowest':
          return Number(a.amount || 0) - Number(b.amount || 0);
        case 'newest':
        default:
          return new Date(b.timestamp) - new Date(a.timestamp);
      }
    });
  },

  computeSummaryMetrics(list, state) {
    const categories = state.categories || [];
    let income = 0;
    let consumptionExpense = 0;
    let capitalAllocated = 0;
    let transferTotal = 0;

    list.forEach(tx => {
      const amt = Number(tx.amount || 0);
      if (tx.type === 'income') income += amt;
      else if (isConsumptionExpense(categories, tx)) consumptionExpense += amt;
      else if (isCapitalAllocation(categories, tx)) capitalAllocated += amt;
      else if (isTransferTransaction(tx)) transferTotal += amt;
    });

    const netFlow = income - consumptionExpense;

    // Month-over-month spend delta when viewing a single month
    let momDeltaPct = null;
    if (this.selectedMonth) {
      const prevKey = this.shiftMonthKey(this.selectedMonth, -1);
      let prevConsumption = 0;
      (state.transactions || []).forEach(tx => {
        if (
          this.getMonthKey(tx.timestamp) === prevKey &&
          isConsumptionExpense(categories, tx)
        ) {
          prevConsumption += Number(tx.amount || 0);
        }
      });
      if (prevConsumption > 0) {
        momDeltaPct = Math.round(((consumptionExpense - prevConsumption) / prevConsumption) * 100);
      }
    }

    return {
      income,
      consumptionExpense,
      capitalAllocated,
      transferTotal,
      netFlow,
      momDeltaPct,
    };
  },

  getCategoryDonutTitle() {
    if (this.activeTypeFilter === 'income') return 'Income by Category';
    if (this.activeTypeFilter === 'capital') return 'Savings & Investments';
    return 'Consumption Spend by Category';
  },

  getDonutCenterLabel(categoryBreakdown) {
    const selectedCats = this.getSelectedCategoryList();
    if (selectedCats.length === 1) {
      const match = categoryBreakdown.items.find(
        c => c.name.toLowerCase() === selectedCats[0].toLowerCase()
      );
      return match ? match.name : selectedCats[0];
    }
    if (selectedCats.length > 1) return `${selectedCats.length} Categories`;
    if (this.activeTypeFilter === 'income') return 'Total Inflow';
    if (this.activeTypeFilter === 'capital') return 'Saved / Inv.';
    return 'Total Spend';
  },

  getDonutCenterAmount(categoryBreakdown) {
    const selectedCats = this.getSelectedCategorySet();
    if (selectedCats.size > 0) {
      return categoryBreakdown.items
        .filter(c => selectedCats.has(c.name.toLowerCase()))
        .reduce((sum, c) => sum + c.amount, 0);
    }
    return categoryBreakdown.total;
  },

  getDateGroupHeader(dateKey) {
    const todayKey = this.getDateKey(new Date());
    const yesterdayDate = new Date();
    yesterdayDate.setDate(yesterdayDate.getDate() - 1);
    const yesterdayKey = this.getDateKey(yesterdayDate);
    if (dateKey === todayKey) return 'Today';
    if (dateKey === yesterdayKey) return 'Yesterday';
    const [y, m, d] = dateKey.split('-').map(Number);
    if (!y || !m || !d) return dateKey;
    return new Date(y, m - 1, d).toLocaleDateString('en-US', {
      weekday: 'short',
      month: 'short',
      day: 'numeric',
      year: 'numeric',
    });
  },

  renderListContent(list, state) {
    const categories = state.categories || [];
    const accounts = state.accounts || [];
    const monthScoped = this.getMonthScopedTransactions(state);

    if (list.length === 0) {
      const isEmptyMonth = Boolean(this.selectedMonth && monthScoped.length === 0 && (state.transactions || []).length > 0);
      const hasSubFilters = Boolean(
        this.getSelectedCategoryList().length > 0 ||
        this.activeDateFilter ||
        this.activeTypeFilter !== 'all' ||
        this.hideExcludedInAll ||
        this.activePaymentFilter ||
        this.activeAccountFilter ||
        this.searchQuery
      );

      return `
        <div style="text-align: center; padding: 56px 20px; color: var(--text-muted);">
          <div style="width: 56px; height: 56px; border-radius: 50%; background: var(--bg-surface-subtle); border: 1px solid var(--glass-border); display: flex; align-items: center; justify-content: center; margin: 0 auto 16px;">
            <span class="material-icons" style="font-size: 28px; opacity: 0.5;">${isEmptyMonth ? 'event_busy' : 'search_off'}</span>
          </div>
          <div style="font-size: 16px; font-weight: 600; color: var(--text-primary); margin-bottom: 4px;">
            ${isEmptyMonth ? `No transactions in ${this.formatMonthLabel(this.selectedMonth)}` : 'No matching transactions found'}
          </div>
          <div style="font-size: 13px; margin-bottom: 16px;">
            ${isEmptyMonth ? 'Switch to another month or view all transaction history.' : 'No records match the active filters and search query.'}
          </div>
          <div style="display: flex; justify-content: center; gap: 8px; flex-wrap: wrap;">
            ${isEmptyMonth ? `
              <button class="btn-secondary btn-sm" id="ledger-empty-view-all-months-btn" style="display: inline-flex; align-items: center; gap: 6px;">
                <span class="material-icons" style="font-size: 15px;">date_range</span> View All Months
              </button>
            ` : ''}
            ${hasSubFilters ? `
              <button class="btn-secondary btn-sm" id="ledger-empty-clear-filter-btn" style="display: inline-flex; align-items: center; gap: 6px;">
                <span class="material-icons" style="font-size: 15px;">filter_alt_off</span> Clear Active Filters
              </button>
            ` : ''}
          </div>
        </div>
      `;
    }

    const groupByDate = this.sortBy === 'newest' || this.sortBy === 'oldest';
    if (!groupByDate) {
      return `
        <div class="ledger-date-group-header">
          <span>${this.sortBy === 'highest' ? 'Sorted: Highest Amount First' : 'Sorted: Lowest Amount First'}</span>
          <span>${list.length} entries</span>
        </div>
        <div class="tx-list">
          ${list.map(tx => this.renderTransactionRow(tx, categories, accounts)).join('')}
        </div>
      `;
    }

    const groups = [];
    const groupMap = {};
    list.forEach(tx => {
      const dateKey = this.getDateKey(tx.timestamp) || 'Unknown';
      if (!groupMap[dateKey]) {
        groupMap[dateKey] = { dateKey, items: [], consumptionTotal: 0 };
        groups.push(groupMap[dateKey]);
      }
      groupMap[dateKey].items.push(tx);
      if (isConsumptionExpense(categories, tx)) {
        groupMap[dateKey].consumptionTotal += Number(tx.amount || 0);
      }
    });

    return groups
      .map(group => `
        <div class="ledger-date-group">
          <div class="ledger-date-group-header">
            <span>${this.getDateGroupHeader(group.dateKey)}</span>
            ${group.consumptionTotal > 0 ? `<span class="ledger-daily-subtotal">Spent -${Formatters.currency(group.consumptionTotal)}</span>` : ''}
          </div>
          <div class="tx-list">
            ${group.items.map(tx => this.renderTransactionRow(tx, categories, accounts)).join('')}
          </div>
        </div>
      `)
      .join('');
  },

  render(state) {
    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const categories = state.categories || [];
    const accounts = state.accounts || [];

    const monthScoped = this.getMonthScopedTransactions(state);
    const chartEligible = this.getChartEligibleTransactions(state);
    const list = this.getFilteredTransactions(state);
    const categoryBreakdown = this.getCategoryBreakdown(
      chartEligible,
      categories,
      this.activeTypeFilter,
      activeTheme
    );
    const metrics = this.computeSummaryMetrics(list, state);
    const quickMonths = this.getQuickMonthOptions(state.transactions || []);

    const paymentModes = Array.from(
      new Set(
        monthScoped
          .map(t => (t.paymentMode || t.payment_mode || 'Cash').trim())
          .filter(Boolean)
      )
    ).sort();

    const activeAccountIds = new Set(
      monthScoped.map(t => String(t.accountId || t.account_id || '')).filter(Boolean)
    );
    const availableAccounts = accounts.filter(
      a => activeAccountIds.has(String(a.id)) || (a.sync_id && activeAccountIds.has(String(a.sync_id)))
    );

    const selectedCats = this.getSelectedCategorySet();
    const momBadgeHtml = metrics.momDeltaPct !== null
      ? `<span class="ledger-mom-delta ${metrics.momDeltaPct <= 0 ? 'good' : 'warn'}">${metrics.momDeltaPct > 0 ? '+' : ''}${metrics.momDeltaPct}% vs prev</span>`
      : '';

    return `
      <div class="animate-fade-in" style="display: flex; flex-direction: column; gap: 20px;">
        <!-- Header & Action Controls -->
        <section class="hero-section" style="padding-bottom: 0;">
          <div class="hero-header" style="margin-bottom: 16px;">
            <div>
              <h1 class="hero-welcome-title">Transaction Ledger</h1>
              <p class="hero-subtitle">Month-wise spending audit, savings & investment separation, and interactive charts.</p>
            </div>

            <div style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap;">
              <button class="btn-secondary" id="export-ledger-csv-btn" style="justify-content: center; padding: 8px 12px; font-size: 13px;">
                <span class="material-icons" style="font-size: 16px;">table_view</span> Export CSV
              </button>
              <button class="btn-secondary" id="export-ledger-btn" style="justify-content: center; padding: 8px 12px; font-size: 13px;">
                <span class="material-icons" style="font-size: 16px;">download</span> Export JSON
              </button>
              <button class="btn-primary" id="ledger-add-tx-btn" style="justify-content: center; padding: 8px 14px; font-size: 13px;">
                <span class="material-icons" style="font-size: 18px;">add</span> Add Transaction
              </button>
            </div>
          </div>

          <!-- Month-Wise Navigator Strip -->
          <div class="ledger-month-bar">
            <div class="ledger-month-nav">
              <button type="button" class="btn-icon btn-icon-sm" id="ledger-prev-month-btn" title="Previous Month">
                <span class="material-icons">chevron_left</span>
              </button>
              <div class="ledger-month-picker-wrap">
                <span class="material-icons" style="font-size: 16px; color: var(--primary);">calendar_month</span>
                <span id="ledger-month-label" style="font-weight: 700; font-size: 13.5px; color: var(--text-primary);">
                  ${this.formatMonthLabel(this.selectedMonth)}
                </span>
                <input type="month" id="ledger-month-input" class="ledger-month-native-input" value="${this.selectedMonth || defaultCurrentMonthKey()}" aria-label="Select month" title="Choose month">
              </div>
              <button type="button" class="btn-icon btn-icon-sm" id="ledger-next-month-btn" title="Next Month">
                <span class="material-icons">chevron_right</span>
              </button>
            </div>

            <div class="ledger-month-quick-strip" id="ledger-month-quick-strip">
              <button type="button" class="ledger-month-pill ${!this.selectedMonth ? 'active' : ''}" id="ledger-all-months-btn">
                All Months
              </button>
              ${quickMonths.map(m => `
                <button type="button" class="ledger-month-pill ${this.selectedMonth === m.key ? 'active' : ''}" data-month-key="${m.key}">
                  <span>${m.label}</span>
                  ${m.count > 0 ? `<span class="ledger-month-pill-count">${m.count}</span>` : ''}
                </button>
              `).join('')}
            </div>
          </div>

          <!-- Ledger Summary Grid -->
          <div class="ledger-summary-grid ledger-summary-grid-5">
            <div class="ledger-stat-card">
              <span class="ledger-stat-label">Expenses (Spend)</span>
              <div class="ledger-stat-value" style="color: var(--error);" id="ledger-outflow-total">-${Formatters.currency(metrics.consumptionExpense)}</div>
              <div id="ledger-mom-delta-slot">${momBadgeHtml}</div>
            </div>

            <div class="ledger-stat-card">
              <span class="ledger-stat-label">Saved & Invested</span>
              <div class="ledger-stat-value" style="color: #38bdf8;" id="ledger-capital-total">${Formatters.currency(metrics.capitalAllocated)}</div>
            </div>

            <div class="ledger-stat-card">
              <span class="ledger-stat-label">Total Inflow</span>
              <div class="ledger-stat-value" style="color: var(--primary);" id="ledger-inflow-total">+${Formatters.currency(metrics.income)}</div>
            </div>

            <div class="ledger-stat-card">
              <span class="ledger-stat-label">Net Cash After Spend</span>
              <div class="ledger-stat-value" style="color: ${metrics.netFlow >= 0 ? 'var(--primary)' : 'var(--error)'};" id="ledger-net-flow">
                ${(metrics.netFlow >= 0 ? '+' : '') + Formatters.currency(metrics.netFlow)}
              </div>
            </div>

            <div class="ledger-stat-card">
              <span class="ledger-stat-label">Filtered Entries</span>
              <div class="ledger-stat-value" id="ledger-entries-count">${list.length} records</div>
            </div>
          </div>
        </section>

        <!-- Charts & Spending Analytics Section -->
        <div class="ledger-charts-grid" id="ledger-charts-section">
          <!-- Category Spending Breakdown Card -->
          <div class="fintech-card" style="padding: 20px 22px;">
            <div class="card-header" style="margin-bottom: 16px;">
              <div class="card-title">
                <span class="material-icons">pie_chart</span>
                <span id="ledger-cat-card-title">${this.getCategoryDonutTitle()}</span>
              </div>
              <div class="card-header-actions">
                <span class="kpi-badge neutral drilldown-hint" style="font-size: 11px; font-weight: 600;" title="Click to filter">
                  <span class="material-icons" style="font-size: 12px; margin-right: 2px;">touch_app</span><span class="hint-text">Click to filter</span>
                </span>
                <span id="ledger-cat-header-badge">
                  ${selectedCats.size > 0 ? `
                    <button class="kpi-badge" id="ledger-clear-category-pill-btn" style="cursor: pointer; background: var(--bg-surface-elevated); border: 1px solid var(--text-primary); color: var(--text-primary); font-size: 11px; font-weight: 700; display: inline-flex; align-items: center; gap: 4px;">
                      ${this.getSelectedCategoryList().join(', ')} <span class="material-icons" style="font-size: 13px;">close</span>
                    </button>
                  ` : ''}
                </span>
              </div>
            </div>

            <!-- Split view: Donut Chart on left, Category list on right -->
            <div class="ledger-donut-split">
              <div style="position: relative; height: 180px; width: 100%; display: flex; align-items: center; justify-content: center;">
                <canvas id="ledger-category-donut-canvas"></canvas>
                <div class="nw-donut-center" style="max-width: 120px;">
                  <div class="nw-donut-center-label" id="ledger-donut-label">
                    ${this.getDonutCenterLabel(categoryBreakdown)}
                  </div>
                  <div class="nw-donut-center-val" id="ledger-donut-val">
                    ${Formatters.compactCurrency(this.getDonutCenterAmount(categoryBreakdown))}
                  </div>
                </div>
              </div>

              <!-- Ranked Category List -->
              <div style="display: flex; flex-direction: column; gap: 6px; max-height: 180px; overflow-y: auto; padding-right: 4px;" id="ledger-category-list">
                ${this.renderCategoryBreakdownList(categoryBreakdown)}
              </div>
            </div>
          </div>

          <!-- Cash Flow Pacing Timeline Card -->
          <div class="fintech-card" style="padding: 20px 22px;">
            <div class="card-header" style="margin-bottom: 14px;">
              <div class="card-title">
                <span class="material-icons">bar_chart</span>
                <span>Daily Consumption Spend</span>
              </div>
              <div class="card-header-actions">
                <span class="kpi-badge neutral drilldown-hint" style="font-size: 11px; font-weight: 600;" title="Click day to filter">
                  <span class="material-icons" style="font-size: 12px; margin-right: 2px;">touch_app</span><span class="hint-text">Click day to filter</span>
                </span>
                <span id="ledger-date-header-badge">
                  ${this.activeDateFilter ? `
                    <button class="kpi-badge" id="ledger-clear-date-pill-btn" style="cursor: pointer; background: var(--bg-surface-elevated); border: 1px solid var(--text-primary); color: var(--text-primary); font-size: 11px; font-weight: 700; display: inline-flex; align-items: center; gap: 4px;">
                      ${this.getDateGroupHeader(this.activeDateFilter)} <span class="material-icons" style="font-size: 13px;">close</span>
                    </button>
                  ` : ''}
                </span>
              </div>
            </div>

            <div style="position: relative; height: 180px; width: 100%; max-width: 100%; min-width: 0; overflow: hidden;">
              <canvas id="ledger-timeline-canvas"></canvas>
            </div>
          </div>
        </div>

        <!-- Interactive Category Quick-Filter Strip -->
        <div class="ledger-category-strip" id="ledger-category-strip">
          ${this.renderCategoryStrip(chartEligible, categoryBreakdown)}
        </div>

        <!-- Search Bar, Type Tabs, Exclusion Toggle, Payment/Account/Sort Controls -->
        <div class="ledger-controls-row">
          <!-- Search Input with Clear Button -->
          <div style="flex: 1 1 260px; max-width: 420px; width: 100%;">
            <div class="search-bar-wrapper" style="position: relative;">
              <span class="material-icons search-icon">search</span>
              <input type="text" class="search-input" id="ledger-search-input" placeholder="Search note, category, amount, account..." value="${this.searchQuery}" style="padding-right: 38px;">
              <button type="button" class="btn-icon" id="ledger-search-clear-btn" style="position: absolute; right: 8px; width: 28px; height: 28px; display: ${this.searchQuery ? 'flex' : 'none'}; cursor: pointer; border: none; background: transparent;" title="Clear search">
                <span class="material-icons" style="font-size: 16px; color: var(--text-muted);">close</span>
              </button>
            </div>
          </div>

          <div class="ledger-select-group">
            <select id="ledger-payment-filter" class="ledger-filter-select" aria-label="Filter by payment mode">
              <option value="">All Payment Modes</option>
              ${paymentModes.map(m => `<option value="${m}" ${this.activePaymentFilter?.toLowerCase() === m.toLowerCase() ? 'selected' : ''}>${m}</option>`).join('')}
            </select>

            ${availableAccounts.length > 0 ? `
              <select id="ledger-account-filter" class="ledger-filter-select" aria-label="Filter by bank account">
                <option value="">All Accounts</option>
                ${availableAccounts.map(a => `<option value="${a.id}" ${String(this.activeAccountFilter || '') === String(a.id) ? 'selected' : ''}>${a.name || a.bankName || a.bank_name}</option>`).join('')}
              </select>
            ` : ''}

            <select id="ledger-sort-select" class="ledger-filter-select" aria-label="Sort transactions">
              <option value="newest" ${this.sortBy === 'newest' ? 'selected' : ''}>Newest First</option>
              <option value="oldest" ${this.sortBy === 'oldest' ? 'selected' : ''}>Oldest First</option>
              <option value="highest" ${this.sortBy === 'highest' ? 'selected' : ''}>Highest Amount</option>
              <option value="lowest" ${this.sortBy === 'lowest' ? 'selected' : ''}>Lowest Amount</option>
            </select>
          </div>

          <!-- Type Filter Chips -->
          <div style="display: flex; align-items: center; gap: 10px; flex-wrap: wrap; width: 100%; justify-content: space-between;">
            <div class="filter-group ledger-type-tabs">
              <button class="filter-chip ${this.activeTypeFilter === 'all' ? 'active' : ''}" data-type="all">All</button>
              <button class="filter-chip ${this.activeTypeFilter === 'expense' ? 'active' : ''}" data-type="expense">Expenses</button>
              <button class="filter-chip ${this.activeTypeFilter === 'capital' ? 'active' : ''}" data-type="capital">Savings & Inv.</button>
              <button class="filter-chip ${this.activeTypeFilter === 'income' ? 'active' : ''}" data-type="income">Income</button>
              <button class="filter-chip ${this.activeTypeFilter === 'recurring' ? 'active' : ''}" data-type="recurring">Recurring</button>
            </div>

            <button type="button" id="ledger-hide-excluded-toggle" class="ledger-exclude-toggle ${this.hideExcludedInAll ? 'active' : ''}" style="display: ${this.activeTypeFilter === 'all' ? 'inline-flex' : 'none'};">
              <span class="material-icons" style="font-size: 15px;">${this.hideExcludedInAll ? 'visibility_off' : 'savings'}</span>
              <span>Hide Savings & Inv.</span>
            </button>
          </div>
        </div>

        <!-- Active Filter Alert Banner Container -->
        <div id="ledger-filter-banner-container">
          ${this.renderFilterBanner(list.length)}
        </div>

        <!-- Transactions Ledger List -->
        <div class="fintech-card" style="padding: 16px 20px;" id="ledger-card-body">
          ${this.renderListContent(list, state)}
        </div>
      </div>
    `;
  },

  renderCategoryBreakdownList(categoryBreakdown) {
    const selectedCats = this.getSelectedCategorySet();
    if (categoryBreakdown.items.length === 0) {
      return `
        <div style="text-align: center; padding: 40px 10px; color: var(--text-muted); font-size: 12.5px;">
          No matching category data for this filter.
        </div>
      `;
    }
    return categoryBreakdown.items.map(cat => `
      <div class="ledger-cat-row ${selectedCats.has(cat.name.toLowerCase()) ? 'active' : ''}" data-cat-name="${cat.name}" title="Toggle ${cat.name}" style="min-width: 0;">
        <div style="display: flex; align-items: center; gap: 8px; min-width: 0; flex: 1;">
          <span class="nw-color-dot" style="background: ${cat.color}; flex-shrink: 0;"></span>
          <span style="font-size: 12px; font-weight: 600; color: var(--text-primary); text-overflow: ellipsis; overflow: hidden; white-space: nowrap; max-width: 140px;">${cat.name}</span>
        </div>
        <div style="display: flex; align-items: center; gap: 6px; flex-shrink: 0; margin-left: 8px;">
          <span style="font-size: 12px; font-weight: 700; color: var(--text-primary);">${Formatters.currency(cat.amount)}</span>
          <span style="font-size: 10.5px; color: var(--text-muted);">(${cat.percent}%)</span>
        </div>
      </div>
    `).join('');
  },

  renderCategoryStrip(chartEligible, categoryBreakdown) {
    const selectedCats = this.getSelectedCategorySet();
    return `
      <button class="ledger-cat-pill ${selectedCats.size === 0 ? 'active' : ''}" data-cat="all">
        <span>All Categories</span>
        <span class="ledger-cat-pill-count">(${chartEligible.length})</span>
      </button>
      ${categoryBreakdown.items.map(cat => `
        <button class="ledger-cat-pill ${selectedCats.has(cat.name.toLowerCase()) ? 'active' : ''}" data-cat="${cat.name}">
          <span class="material-icons" style="font-size: 14px; opacity: 0.75;">${IconHelper.getMaterialIcon(cat.icon)}</span>
          <span>${cat.name}</span>
          <span class="ledger-cat-pill-count">(${cat.count}) · ${Formatters.compactCurrency(cat.amount)}</span>
        </button>
      `).join('')}
    `;
  },

  renderFilterBanner(matchCount) {
    const selectedCats = this.getSelectedCategoryList();
    const parts = [];
    if (selectedCats.length > 0) parts.push(`<strong>Categories: ${selectedCats.join(', ')}</strong>`);
    if (this.activeDateFilter) parts.push(`<strong>Date: ${this.getDateGroupHeader(this.activeDateFilter)}</strong>`);
    if (this.activePaymentFilter) parts.push(`<strong>Mode: ${this.activePaymentFilter}</strong>`);
    if (this.activeAccountFilter) parts.push(`<strong>Account Filtered</strong>`);
    if (this.hideExcludedInAll && this.activeTypeFilter === 'all') parts.push(`<strong>Hiding Savings & Inv.</strong>`);

    if (parts.length === 0) return '';
    return `
      <div class="ledger-active-filter-bar">
        <div style="display: flex; align-items: center; gap: 8px; font-size: 13px; font-weight: 600; color: var(--text-primary); flex-wrap: wrap;">
          <span class="material-icons" style="font-size: 18px; color: var(--text-primary);">filter_alt</span>
          <span>Filtered by: ${parts.join(' • ')} (${matchCount} ${matchCount === 1 ? 'transaction' : 'transactions'})</span>
        </div>
        <button class="btn-ghost btn-sm" id="ledger-reset-all-filters-btn" style="padding: 4px 10px; font-size: 12px; display: inline-flex; align-items: center; gap: 4px;">
          <span class="material-icons" style="font-size: 14px;">close</span> Reset Filters
        </button>
      </div>
    `;
  },

  renderCharts(state) {
    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const isLight = isLightTheme(activeTheme);
    const themeObj = getTheme(activeTheme);
    const primaryColor = themeObj.primary || (isLight ? '#0F172A' : '#FFFFFF');
    const textColor = isLight ? '#475569' : '#94A3B8';
    const gridColor = isLight ? 'rgba(0, 0, 0, 0.05)' : 'rgba(255, 255, 255, 0.05)';
    const tooltipBg = isLight ? '#FFFFFF' : (themeObj.surface || '#11141E');
    const tooltipTitle = isLight ? '#0F172A' : (themeObj.primary || '#FFFFFF');
    const tooltipBorder = isLight ? 'rgba(0, 0, 0, 0.08)' : 'rgba(255, 255, 255, 0.12)';

    const categories = state.categories || [];
    const chartEligible = this.getChartEligibleTransactions(state);

    // 1. Category Donut Chart
    const catCanvas = document.getElementById('ledger-category-donut-canvas');
    if (catCanvas) {
      if (ledgerCategoryChartInstance) {
        ledgerCategoryChartInstance.destroy();
        ledgerCategoryChartInstance = null;
      }

      const breakdown = this.getCategoryBreakdown(
        chartEligible,
        categories,
        this.activeTypeFilter,
        activeTheme
      );
      if (breakdown.items.length > 0) {
        ledgerCategoryChartInstance = new Chart(catCanvas, {
          type: 'doughnut',
          data: {
            labels: breakdown.items.map(i => i.name),
            datasets: [{
              data: breakdown.items.map(i => i.amount),
              backgroundColor: breakdown.items.map(i => i.color),
              borderWidth: 0,
              hoverOffset: 6,
            }],
          },
          options: {
            responsive: true,
            maintainAspectRatio: false,
            cutout: '72%',
            onHover: (event, activeElements) => {
              if (event.native && event.native.target) {
                event.native.target.style.cursor = activeElements.length ? 'pointer' : 'default';
              }
              const donutLabel = document.getElementById('ledger-donut-label');
              const donutVal = document.getElementById('ledger-donut-val');
              const rows = document.querySelectorAll('.ledger-cat-row');

              if (activeElements && activeElements.length > 0) {
                const idx = activeElements[0].index;
                const cat = breakdown.items[idx];
                if (cat) {
                  if (donutLabel) donutLabel.textContent = `${cat.name} (${cat.percent}%)`;
                  if (donutVal) donutVal.textContent = Formatters.compactCurrency(cat.amount);
                  rows.forEach((row, rIdx) => {
                    const isMatch = rIdx === idx;
                    row.style.background = isMatch ? 'var(--bg-surface-hover)' : '';
                    row.style.borderColor = isMatch ? 'var(--text-primary)' : '';
                  });
                  return;
                }
              }

              if (donutLabel) donutLabel.textContent = this.getDonutCenterLabel(breakdown);
              if (donutVal) donutVal.textContent = Formatters.compactCurrency(this.getDonutCenterAmount(breakdown));
              rows.forEach(row => {
                row.style.background = '';
                row.style.borderColor = '';
              });
            },
            onClick: (event, elements) => {
              if (!elements || !elements.length) return;
              const idx = elements[0].index;
              const cat = breakdown.items[idx];
              if (cat) {
                this.toggleCategoryFilter(cat.name);
                this.updateLedgerView(state);
              }
            },
            plugins: {
              legend: { display: false },
              tooltip: { enabled: false },
            },
          },
        });
      }
    }

    // 2. Timeline Bar Chart (synchronized with active month & filters)
    const timelineCanvas = document.getElementById('ledger-timeline-canvas');
    if (timelineCanvas) {
      if (ledgerTimelineChartInstance) {
        ledgerTimelineChartInstance.destroy();
        ledgerTimelineChartInstance = null;
      }

      const timeline = this.getTimelineData(chartEligible, categories, this.selectedMonth);
      if (timeline.labels.length > 0) {
        const isCapitalTab = this.activeTypeFilter === 'capital';
        const isIncomeTab = this.activeTypeFilter === 'income';
        const chartSeries = isCapitalTab
          ? timeline.capitalData
          : isIncomeTab
            ? timeline.incomeData
            : timeline.expenseData;
        const seriesLabel = isCapitalTab
          ? 'Saved & Inv.'
          : isIncomeTab
            ? 'Inflow'
            : 'Spent';

        const barColor = primaryColor;
        const barHoverColor = themeObj.palette[1] || primaryColor;

        ledgerTimelineChartInstance = new Chart(timelineCanvas, {
          type: 'bar',
          data: {
            labels: timeline.labels,
            datasets: [{
              label: seriesLabel,
              data: chartSeries,
              backgroundColor: barColor,
              hoverBackgroundColor: barHoverColor,
              borderRadius: 4,
              maxBarThickness: 24,
            }],
          },
          options: {
            responsive: true,
            maintainAspectRatio: false,
            layout: {
              padding: { top: 6, right: 8, bottom: 4, left: 4 },
            },
            onHover: (event, activeElements) => {
              if (event.native && event.native.target) {
                event.native.target.style.cursor = activeElements.length ? 'pointer' : 'default';
              }
            },
            onClick: (event, elements) => {
              if (!elements || !elements.length) return;
              const idx = elements[0].index;
              const dateKey = timeline.dateKeys[idx];
              if (this.activeDateFilter === dateKey) {
                this.activeDateFilter = null;
              } else {
                this.activeDateFilter = dateKey;
              }
              this.updateLedgerView(state);
            },
            plugins: {
              legend: { display: false },
              tooltip: {
                backgroundColor: tooltipBg,
                titleColor: tooltipTitle,
                bodyColor: textColor,
                borderColor: tooltipBorder,
                borderWidth: 1,
                padding: 8,
                cornerRadius: 6,
                callbacks: {
                  label: (ctx) => ` ${seriesLabel}: ${Formatters.currency(ctx.parsed.y)}`,
                },
              },
            },
            scales: {
              x: {
                grid: { display: false },
                ticks: {
                  color: textColor,
                  font: { family: 'Plus Jakarta Sans', size: 10 },
                  maxRotation: 0,
                  minRotation: 0,
                  autoSkip: true,
                  maxTicksLimit: 8,
                },
              },
              y: {
                grid: { color: gridColor },
                border: { dash: [3, 3] },
                ticks: {
                  color: textColor,
                  font: { family: 'Plus Jakarta Sans', size: 10 },
                  maxTicksLimit: 4,
                  callback: (val) => Formatters.compactCurrency(val),
                },
              },
            },
          },
        });
      }
    }
  },

  toggleCategoryFilter(catName) {
    if (!catName || catName === 'all') {
      this.activeCategoryFilter = [];
      return;
    }
    const list = [...this.getSelectedCategoryList()];
    const existingIdx = list.findIndex(c => c.toLowerCase() === catName.toLowerCase());
    if (existingIdx >= 0) {
      list.splice(existingIdx, 1);
    } else {
      list.push(catName);
    }
    this.activeCategoryFilter = list;
  },

  resetSubFilters() {
    this.activeCategoryFilter = [];
    this.activeDateFilter = null;
    this.activePaymentFilter = null;
    this.activeAccountFilter = null;
    this.activeTypeFilter = 'all';
    this.hideExcludedInAll = false;
    this.searchQuery = '';
    const searchInput = document.getElementById('ledger-search-input');
    if (searchInput) searchInput.value = '';
    const clearBtn = document.getElementById('ledger-search-clear-btn');
    if (clearBtn) clearBtn.style.display = 'none';
    const pmSel = document.getElementById('ledger-payment-filter');
    if (pmSel) pmSel.value = '';
    const accSel = document.getElementById('ledger-account-filter');
    if (accSel) accSel.value = '';
  },

  renderTransactionRow(tx, categories, accounts = []) {
    const cat = findCategory(categories, tx.categoryId || tx.category_id);
    const icon = IconHelper.getMaterialIcon(cat ? cat.icon : 'category');
    const flowKind = getTransactionFlowKind(categories, tx);
    const isIncome = flowKind === 'income';
    const isTransfer = flowKind === 'transfer';
    const isCapital = flowKind === 'capital';
    const badgeLabel = getNonExpenseBadgeLabel(categories, tx);
    const formattedAmount = (isIncome ? '+' : '-') + Formatters.currency(tx.amount);
    const accountName = this.resolveAccountName(accounts, tx);

    const isRecurringRecord = Boolean(
      tx.isRecurring ||
      tx.is_recurring ||
      tx.is_recurring_instance ||
      tx.isRecurringInstance ||
      tx.recurring_parent_id ||
      tx.recurringParentId
    );

    const amountClass = isIncome
      ? 'income'
      : isTransfer
        ? 'transfer'
        : isCapital
          ? 'capital'
          : 'expense';

    const rowModClass = isTransfer
      ? 'ledger-row-transfer'
      : isCapital
        ? 'ledger-row-capital'
        : '';

    return `
      <div class="tx-row ledger-tx-row ${rowModClass}" data-sync-id="${tx.sync_id || ''}" data-id="${tx.id || ''}">
        <div class="tx-left">
          <div class="tx-icon-box ${rowModClass}">
            <span class="material-icons">${icon}</span>
          </div>
          <div class="tx-info">
            <div class="tx-title">${tx.note || (cat ? cat.name : 'Transaction')}</div>
            <div class="tx-meta">
              <span class="tx-tag">${cat ? cat.name : 'Other'}</span>
              ${badgeLabel ? `<span class="tx-tag ledger-flow-badge ${flowKind}">${badgeLabel}</span>` : ''}
              <span>•</span>
              <span>${tx.paymentMode || tx.payment_mode || 'Cash'}</span>
              ${accountName ? `<span class="tx-tag">${accountName}</span>` : ''}
              ${isRecurringRecord ? `<span class="tx-tag" style="background: rgba(99, 102, 241, 0.12); color: var(--primary); border: 1px solid rgba(99, 102, 241, 0.25);">Recurring</span>` : ''}
            </div>
          </div>
        </div>
        <div class="tx-right">
          <div style="display: flex; flex-direction: column; align-items: flex-end; justify-content: center;">
            <div class="tx-amount ${amountClass}">${formattedAmount}</div>
            <div class="tx-date">${Formatters.dateTime(tx.timestamp)}</div>
          </div>
          <button class="btn-icon btn-icon-sm delete-tx-btn" data-sync-id="${tx.sync_id || ''}" data-id="${tx.id || ''}" title="Delete transaction" style="flex-shrink: 0;">
            <span class="material-icons" style="font-size: 16px;">delete_outline</span>
          </button>
        </div>
      </div>
    `;
  },

  updateLedgerView(state, options = { rerenderCharts: true }) {
    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const categories = state.categories || [];
    const chartEligible = this.getChartEligibleTransactions(state);
    const list = this.getFilteredTransactions(state);
    const categoryBreakdown = this.getCategoryBreakdown(
      chartEligible,
      categories,
      this.activeTypeFilter,
      activeTheme
    );
    const metrics = this.computeSummaryMetrics(list, state);

    const monthLabelEl = document.getElementById('ledger-month-label');
    if (monthLabelEl) monthLabelEl.textContent = this.formatMonthLabel(this.selectedMonth);
    const monthInputEl = document.getElementById('ledger-month-input');
    if (monthInputEl && this.selectedMonth) monthInputEl.value = this.selectedMonth;

    document.getElementById('ledger-all-months-btn')?.classList.toggle('active', !this.selectedMonth);
    document.querySelectorAll('.ledger-month-pill[data-month-key]').forEach(btn => {
      btn.classList.toggle('active', btn.getAttribute('data-month-key') === this.selectedMonth);
    });

    const entriesEl = document.getElementById('ledger-entries-count');
    if (entriesEl) entriesEl.textContent = `${list.length} records`;

    const inflowEl = document.getElementById('ledger-inflow-total');
    if (inflowEl) inflowEl.textContent = `+${Formatters.currency(metrics.income)}`;

    const outflowEl = document.getElementById('ledger-outflow-total');
    if (outflowEl) outflowEl.textContent = `-${Formatters.currency(metrics.consumptionExpense)}`;

    const capitalEl = document.getElementById('ledger-capital-total');
    if (capitalEl) capitalEl.textContent = Formatters.currency(metrics.capitalAllocated);

    const momSlotEl = document.getElementById('ledger-mom-delta-slot');
    if (momSlotEl) {
      momSlotEl.innerHTML = metrics.momDeltaPct !== null
        ? `<span class="ledger-mom-delta ${metrics.momDeltaPct <= 0 ? 'good' : 'warn'}">${metrics.momDeltaPct > 0 ? '+' : ''}${metrics.momDeltaPct}% vs prev</span>`
        : '';
    }

    const netFlowEl = document.getElementById('ledger-net-flow');
    if (netFlowEl) {
      netFlowEl.textContent = `${(metrics.netFlow >= 0 ? '+' : '') + Formatters.currency(metrics.netFlow)}`;
      netFlowEl.style.color = metrics.netFlow >= 0 ? 'var(--primary)' : 'var(--error)';
    }

    const catTitleEl = document.getElementById('ledger-cat-card-title');
    if (catTitleEl) catTitleEl.textContent = this.getCategoryDonutTitle();

    const donutLabel = document.getElementById('ledger-donut-label');
    const donutVal = document.getElementById('ledger-donut-val');
    if (donutLabel) donutLabel.textContent = this.getDonutCenterLabel(categoryBreakdown);
    if (donutVal) donutVal.textContent = Formatters.compactCurrency(this.getDonutCenterAmount(categoryBreakdown));

    const catListEl = document.getElementById('ledger-category-list');
    if (catListEl) {
      catListEl.innerHTML = this.renderCategoryBreakdownList(categoryBreakdown);
      this.bindCategoryRowEvents(state);
    }

    const stripEl = document.getElementById('ledger-category-strip');
    if (stripEl) {
      stripEl.innerHTML = this.renderCategoryStrip(chartEligible, categoryBreakdown);
      this.bindCategoryStripEvents(state);
    }

    document.querySelectorAll('.filter-chip[data-type]').forEach(chip => {
      chip.classList.toggle('active', chip.getAttribute('data-type') === this.activeTypeFilter);
    });

    const hideToggleEl = document.getElementById('ledger-hide-excluded-toggle');
    if (hideToggleEl) {
      hideToggleEl.style.display = this.activeTypeFilter === 'all' ? 'inline-flex' : 'none';
      hideToggleEl.classList.toggle('active', this.hideExcludedInAll);
      const iconSpan = hideToggleEl.querySelector('.material-icons');
      if (iconSpan) iconSpan.textContent = this.hideExcludedInAll ? 'visibility_off' : 'savings';
    }

    const bannerContainer = document.getElementById('ledger-filter-banner-container');
    if (bannerContainer) {
      bannerContainer.innerHTML = this.renderFilterBanner(list.length);
      document.getElementById('ledger-reset-all-filters-btn')?.addEventListener('click', () => {
        this.resetSubFilters();
        this.updateLedgerView(state);
      });
    }

    const selectedCats = this.getSelectedCategoryList();
    const catBadgeContainer = document.getElementById('ledger-cat-header-badge');
    if (catBadgeContainer) {
      if (selectedCats.length > 0) {
        catBadgeContainer.innerHTML = `
          <button class="kpi-badge" id="ledger-clear-category-pill-btn" style="cursor: pointer; background: var(--bg-surface-elevated); border: 1px solid var(--text-primary); color: var(--text-primary); font-size: 11px; font-weight: 700; display: inline-flex; align-items: center; gap: 4px;">
            ${selectedCats.join(', ')} <span class="material-icons" style="font-size: 13px;">close</span>
          </button>
        `;
        document.getElementById('ledger-clear-category-pill-btn')?.addEventListener('click', () => {
          this.activeCategoryFilter = [];
          this.updateLedgerView(state);
        });
      } else {
        catBadgeContainer.innerHTML = '';
      }
    }

    const dateBadgeContainer = document.getElementById('ledger-date-header-badge');
    if (dateBadgeContainer) {
      if (this.activeDateFilter) {
        dateBadgeContainer.innerHTML = `
          <button class="kpi-badge" id="ledger-clear-date-pill-btn" style="cursor: pointer; background: var(--bg-surface-elevated); border: 1px solid var(--text-primary); color: var(--text-primary); font-size: 11px; font-weight: 700; display: inline-flex; align-items: center; gap: 4px;">
            ${this.getDateGroupHeader(this.activeDateFilter)} <span class="material-icons" style="font-size: 13px;">close</span>
          </button>
        `;
        document.getElementById('ledger-clear-date-pill-btn')?.addEventListener('click', () => {
          this.activeDateFilter = null;
          this.updateLedgerView(state);
        });
      } else {
        dateBadgeContainer.innerHTML = '';
      }
    }

    const listCardBody = document.getElementById('ledger-card-body');
    if (listCardBody) {
      listCardBody.innerHTML = this.renderListContent(list, state);
      document.getElementById('ledger-empty-clear-filter-btn')?.addEventListener('click', () => {
        this.resetSubFilters();
        this.updateLedgerView(state);
      });
      document.getElementById('ledger-empty-view-all-months-btn')?.addEventListener('click', () => {
        this.selectedMonth = null;
        this.activeDateFilter = null;
        this.rerenderFull(state);
      });
      this.bindRowEvents(state);
    }

    if (options.rerenderCharts !== false) {
      this.renderCharts(state);
    }
  },

  rerenderFull(state) {
    const container = document.getElementById('app-main-content');
    if (container) {
      container.innerHTML = this.render(state);
      this.bindEvents(state);
    } else {
      this.updateLedgerView(state);
    }
  },

  bindCategoryStripEvents(state) {
    document.querySelectorAll('.ledger-cat-pill').forEach(pill => {
      pill.addEventListener('click', () => {
        const cat = pill.getAttribute('data-cat');
        this.toggleCategoryFilter(cat);
        this.updateLedgerView(state);
      });
    });
  },

  bindCategoryRowEvents(state) {
    document.querySelectorAll('.ledger-cat-row').forEach(row => {
      row.addEventListener('click', () => {
        const cat = row.getAttribute('data-cat-name');
        this.toggleCategoryFilter(cat);
        this.updateLedgerView(state);
      });
    });
  },

  exportFilteredCsv(state) {
    const list = this.getFilteredTransactions(state);
    const categories = state.categories || [];
    const accounts = state.accounts || [];
    const escapeCsv = (val) => `"${String(val ?? '').replace(/"/g, '""')}"`;

    const headers = [
      'Date',
      'Type',
      'Flow Kind',
      'Badge',
      'Category',
      'Note',
      'Payment Mode',
      'Account',
      'Amount',
      'Excluded From Expenses',
    ];

    const rows = list.map(tx => {
      const cat = findCategory(categories, tx.categoryId || tx.category_id);
      const flowKind = getTransactionFlowKind(categories, tx);
      const badge = getNonExpenseBadgeLabel(categories, tx) || '';
      const accountName = this.resolveAccountName(accounts, tx);
      return [
        escapeCsv(new Date(tx.timestamp).toISOString()),
        escapeCsv(tx.type || 'expense'),
        escapeCsv(flowKind),
        escapeCsv(badge),
        escapeCsv(cat ? cat.name : 'Other'),
        escapeCsv(tx.note || ''),
        escapeCsv(tx.paymentMode || tx.payment_mode || 'Cash'),
        escapeCsv(accountName),
        Number(tx.amount || 0).toFixed(2),
        isExcludedFromExpenses(categories, tx) ? 'true' : 'false',
      ].join(',');
    });

    const csvContent = [headers.join(','), ...rows].join('\n');
    const dataStr = 'data:text/csv;charset=utf-8,' + encodeURIComponent(csvContent);
    const downloadAnchor = document.createElement('a');
    const periodSuffix = this.selectedMonth || 'all_months';
    downloadAnchor.setAttribute('href', dataStr);
    downloadAnchor.setAttribute('download', `quantro_ledger_${periodSuffix}.csv`);
    document.body.appendChild(downloadAnchor);
    downloadAnchor.click();
    downloadAnchor.remove();
  },

  bindEvents(state) {
    const searchInput = document.getElementById('ledger-search-input');
    const clearBtn = document.getElementById('ledger-search-clear-btn');

    if (searchInput) {
      searchInput.addEventListener('input', (e) => {
        this.searchQuery = e.target.value;
        if (clearBtn) clearBtn.style.display = this.searchQuery ? 'flex' : 'none';
        this.updateLedgerView(state);
      });
    }

    if (clearBtn) {
      clearBtn.addEventListener('click', () => {
        this.searchQuery = '';
        if (searchInput) {
          searchInput.value = '';
          searchInput.focus();
        }
        clearBtn.style.display = 'none';
        this.updateLedgerView(state);
      });
    }

    // Month-wise controls
    document.getElementById('ledger-prev-month-btn')?.addEventListener('click', () => {
      this.selectedMonth = this.shiftMonthKey(this.selectedMonth, -1);
      this.activeDateFilter = null;
      this.rerenderFull(state);
    });

    document.getElementById('ledger-next-month-btn')?.addEventListener('click', () => {
      this.selectedMonth = this.shiftMonthKey(this.selectedMonth, 1);
      this.activeDateFilter = null;
      this.rerenderFull(state);
    });

    document.getElementById('ledger-month-input')?.addEventListener('change', (e) => {
      if (e.target.value) {
        this.selectedMonth = e.target.value;
        this.activeDateFilter = null;
        this.rerenderFull(state);
      }
    });

    document.getElementById('ledger-all-months-btn')?.addEventListener('click', () => {
      this.selectedMonth = null;
      this.activeDateFilter = null;
      this.rerenderFull(state);
    });

    document.querySelectorAll('.ledger-month-pill[data-month-key]').forEach(btn => {
      btn.addEventListener('click', () => {
        this.selectedMonth = btn.getAttribute('data-month-key');
        this.activeDateFilter = null;
        this.rerenderFull(state);
      });
    });

    // Payment, account, and sort selectors
    document.getElementById('ledger-payment-filter')?.addEventListener('change', (e) => {
      this.activePaymentFilter = e.target.value || null;
      this.updateLedgerView(state);
    });

    document.getElementById('ledger-account-filter')?.addEventListener('change', (e) => {
      this.activeAccountFilter = e.target.value || null;
      this.updateLedgerView(state);
    });

    document.getElementById('ledger-sort-select')?.addEventListener('change', (e) => {
      this.sortBy = e.target.value || 'newest';
      this.updateLedgerView(state, { rerenderCharts: false });
    });

    // Hide Savings & Inv. toggle on All tab
    document.getElementById('ledger-hide-excluded-toggle')?.addEventListener('click', () => {
      this.hideExcludedInAll = !this.hideExcludedInAll;
      this.updateLedgerView(state);
    });

    // Type filter chips
    document.querySelectorAll('.filter-chip[data-type]').forEach(chip => {
      chip.addEventListener('click', () => {
        this.activeTypeFilter = chip.getAttribute('data-type');
        this.activeCategoryFilter = [];
        this.activeDateFilter = null;
        this.updateLedgerView(state);
      });
    });

    this.bindCategoryStripEvents(state);
    this.bindCategoryRowEvents(state);

    // Clear filter buttons
    document.getElementById('ledger-clear-category-pill-btn')?.addEventListener('click', () => {
      this.activeCategoryFilter = [];
      this.updateLedgerView(state);
    });

    document.getElementById('ledger-clear-date-pill-btn')?.addEventListener('click', () => {
      this.activeDateFilter = null;
      this.updateLedgerView(state);
    });

    document.getElementById('ledger-reset-all-filters-btn')?.addEventListener('click', () => {
      this.resetSubFilters();
      this.updateLedgerView(state);
    });

    document.getElementById('ledger-empty-clear-filter-btn')?.addEventListener('click', () => {
      this.resetSubFilters();
      this.updateLedgerView(state);
    });

    document.getElementById('ledger-empty-view-all-months-btn')?.addEventListener('click', () => {
      this.selectedMonth = null;
      this.activeDateFilter = null;
      this.rerenderFull(state);
    });

    // Add Transaction CTA
    document.getElementById('ledger-add-tx-btn')?.addEventListener('click', () => {
      import('./add-transaction.js').then(({ AddTransactionModal }) => {
        AddTransactionModal.show(null);
      });
    });

    // Export CSV (filtered)
    document.getElementById('export-ledger-csv-btn')?.addEventListener('click', () => {
      this.exportFilteredCsv(state);
    });

    // Export JSON (filtered)
    document.getElementById('export-ledger-btn')?.addEventListener('click', () => {
      const filtered = this.getFilteredTransactions(state);
      const dataStr = 'data:text/json;charset=utf-8,' + encodeURIComponent(JSON.stringify(filtered, null, 2));
      const downloadAnchor = document.createElement('a');
      const periodSuffix = this.selectedMonth || 'all_months';
      downloadAnchor.setAttribute('href', dataStr);
      downloadAnchor.setAttribute('download', `quantro_ledger_${periodSuffix}.json`);
      document.body.appendChild(downloadAnchor);
      downloadAnchor.click();
      downloadAnchor.remove();
    });

    this.bindRowEvents(state);
    this.renderCharts(state);
  },

  bindRowEvents(state) {
    const rows = document.querySelectorAll('.ledger-tx-row');
    rows.forEach(row => {
      row.addEventListener('click', (e) => {
        if (e.target.closest('.delete-tx-btn')) return;

        const syncId = row.getAttribute('data-sync-id');
        const localId = row.getAttribute('data-id');
        const tx = state.transactions.find(
          t => (syncId && t.sync_id === syncId) || (localId && String(t.id) === String(localId))
        );
        if (tx) {
          import('./add-transaction.js').then(({ AddTransactionModal }) => {
            AddTransactionModal.show(tx);
          });
        }
      });
    });

    const delBtns = document.querySelectorAll('.delete-tx-btn');
    delBtns.forEach(btn => {
      btn.addEventListener('click', async (e) => {
        e.stopPropagation();
        const syncId = btn.getAttribute('data-sync-id');
        const localId = btn.getAttribute('data-id');
        if (confirm('Are you sure you want to delete this transaction?')) {
          await DbService.deleteTransaction(syncId, localId);
        }
      });
    });
  },
};


