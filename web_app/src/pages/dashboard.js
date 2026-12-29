/* Modern Financial Overview & Command Center Module */
import { Chart, registerables } from 'chart.js';
import { StateManager } from '../state.js';
import { DateRangeHelper } from '../utils/date-range.js';
import { Formatters } from '../utils/formatters.js';
import {
  IconHelper,
  findCategory,
  isInvestmentCategory,
  isCapitalAllocation,
  isExcludedFromExpenses,
  isConsumptionExpense,
  isTransferTransaction,
  getTransactionFlowKind,
  getNonExpenseBadgeLabel,
} from '../utils/icons.js';
import { Router } from '../router.js';
import { NetWorthPage } from './net-worth.js';
import { reconcileGoalSavedAmounts, reconcileInvestmentAssets } from '../db.js';
import { getTheme, isLightTheme, getThemePalette, hexToRgba } from '../utils/theme.js';

// Register Chart.js
Chart.register(...registerables);

let cashFlowChartInstance = null;
let categoryChartInstance = null;
let monthlyTrendChartInstance = null;
let dayOfWeekChartInstance = null;

export const DashboardPage = {
  cashFlowViewMode: 'trajectory', // 'trajectory', 'net', 'daily'
  categoryDonutType: 'expense', // 'expense', 'income'
  momentumViewMode: 'monthly', // 'monthly', 'weekly', 'cumulative'

  render(state) {
    reconcileGoalSavedAmounts(state);
    reconcileInvestmentAssets(state);
    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const isLight = activeTheme === 'light';
    const stats = this.calculateStats(state);
    const recentTx = this.getRecentTransactions(state);
    const activeGoals = state.goals.filter(g => g.is_active !== false && !g.is_completed).slice(0, 2);
    const cardBillAlerts = this.getCardBillAlerts(state);

    return `
      <div class="animate-fade-in" style="display: flex; flex-direction: column; gap: 28px;">
        <!-- Hero Command Bar -->
        <section class="hero-section">
          <div class="hero-command-bar">
            <div class="hero-command-left">
              <div class="telemetry-tag">
                <span class="telemetry-dot"></span>
                <span>FINANCIAL TELEMETRY // LIVE</span>
                <span class="telemetry-sep">•</span>
                <span class="telemetry-period">${this.getFilterLabel(state.dateFilter)}</span>
              </div>
              <h1 class="hero-welcome-title">Financial Overview</h1>
              <p class="hero-subtitle">Unified capital tracking, automated cash flow forecasting and multi-horizon analytics.</p>
            </div>

            <!-- Action & Filter Strip -->
            <div class="hero-command-right">
              <div class="filter-group">
                ${this.renderFilterChip('thisWeek', '7 Days', state.dateFilter)}
                ${this.renderFilterChip('thisMonth', 'This Month', state.dateFilter)}
                ${this.renderFilterChip('lastMonth', 'Last Month', state.dateFilter)}
                ${this.renderFilterChip('thisYear', 'This Year', state.dateFilter)}
                ${this.renderFilterChip('allTime', 'All Time', state.dateFilter)}
              </div>
              <button class="btn-primary hero-quick-action" id="hero-quick-add-btn">
                <span class="material-icons" style="font-size: 16px;">add</span>
                <span>Quick Entry</span>
              </button>
            </div>
          </div>

          <!-- Credit Card Bill Alerts -->
          ${this.renderCardBillAlerts(cardBillAlerts)}

          <!-- 4 Asymmetrical Bento KPI Stat Cards -->
          <div class="kpi-grid">
            <!-- 1. Hero Net Balance / Primary Capital Reserve Anchor -->
            <div class="kpi-card kpi-card-hero">
              <div class="kpi-top">
                <div class="kpi-label-group">
                  <span class="kpi-label">Net Reserve Balance</span>
                  <span class="kpi-sublabel">Current Liquidity</span>
                </div>
                <div class="kpi-icon-box">
                  <span class="material-icons" style="font-size: 20px;">account_balance_wallet</span>
                </div>
              </div>
              <div class="kpi-value-row">
                <div class="kpi-value">${Formatters.currency(stats.balance)}</div>
                <span class="kpi-badge positive">
                  <span class="material-icons" style="font-size: 13px;">trending_up</span>
                  ${stats.savingsRate}% retained
                </span>
              </div>
              ${stats.carriedForward !== 0 ? `
                <div style="font-size: 11.5px; color: ${stats.carriedForward > 0 ? 'var(--secondary)' : 'var(--error)'}; margin-top: 4px; font-weight: 500;">
                  Includes ${stats.carriedForward > 0 ? '+' : '-'}${Formatters.currency(Math.abs(stats.carriedForward))} carried forward
                </div>
              ` : ''}
              <div class="kpi-ratio-section">
                <div class="kpi-ratio-bar">
                  <div class="kpi-ratio-fill inflow" style="width: ${stats.inflowRatio}%;"></div>
                  <div class="kpi-ratio-fill outflow" style="width: ${100 - stats.inflowRatio}%;"></div>
                </div>
                <div class="kpi-ratio-legend">
                  <span>Inflow ${stats.inflowRatio}%</span>
                  <span>Outflow ${100 - stats.inflowRatio}%</span>
                </div>
              </div>
            </div>

            <!-- 2. Capital Inflow -->
            <div class="kpi-card">
              <div class="kpi-top">
                <div class="kpi-label-group">
                  <span class="kpi-label">Total Inflow</span>
                  <span class="kpi-sublabel">Period Revenue</span>
                </div>
                <div class="kpi-icon-box">
                  <span class="material-icons" style="font-size: 20px;">arrow_downward</span>
                </div>
              </div>
              <div class="kpi-value">
                ${Formatters.currency(stats.totalIncome)}
              </div>
              <div class="kpi-footer">
                <span class="kpi-badge neutral">
                  Baseline: ${Formatters.currency(state.userSettings?.monthlyIncome || 0)}
                </span>
                ${stats.inflowDeltaText ? `<span class="kpi-subtext">${stats.inflowDeltaText}</span>` : ''}
              </div>
            </div>

            <!-- 3. Consumption Spend -->
            <div class="kpi-card">
              <div class="kpi-top">
                <div class="kpi-label-group">
                  <span class="kpi-label">Total Outflow</span>
                  <span class="kpi-sublabel">Consumption Spend</span>
                </div>
                <div class="kpi-icon-box">
                  <span class="material-icons" style="font-size: 20px;">arrow_upward</span>
                </div>
              </div>
              <div class="kpi-value">
                ${Formatters.currency(stats.consumptionExpenses)}
              </div>
              <div class="kpi-footer">
                <span class="kpi-badge neutral">
                  Lifestyle: ${Formatters.currency(Math.round(stats.dailyBurnRate))}/day
                </span>
                ${stats.capitalAllocations > 0 ? `<span class="kpi-subtext">${Formatters.compactCurrency(stats.capitalAllocations)} saved/inv.</span>` : ''}
              </div>
            </div>

            <!-- 4. Month-End Forecast & Burn Velocity -->
            <div class="kpi-card kpi-card-projection">
              <div class="kpi-top">
                <div class="kpi-label-group">
                  <span class="kpi-label">Month-End Runway</span>
                  <span class="kpi-sublabel">Dynamic Forecast</span>
                </div>
                <div class="kpi-icon-box">
                  <span class="material-icons" style="font-size: 20px;">auto_graph</span>
                </div>
              </div>
              <div class="kpi-value ${stats.projectedBalance < 0 ? 'deficit-val' : ''}">
                ${Formatters.currency(stats.projectedBalance)}
              </div>
              <div class="burn-velocity-container">
                <div class="burn-velocity-header">
                  <span>Cycle (Day ${stats.daysElapsed}/${stats.totalDays})</span>
                  <span class="kpi-badge ${stats.forecastStatus === 'safe' ? 'positive' : stats.forecastStatus === 'caution' ? 'neutral' : 'negative'}">
                    ${stats.forecastStatus === 'safe' ? 'Safe' : stats.forecastStatus === 'caution' ? 'Moderate' : 'Deficit Risk'}
                  </span>
                </div>
                <div class="burn-velocity-track">
                  <div class="burn-velocity-fill" style="width: ${stats.monthPercentElapsed}%;"></div>
                </div>
              </div>
            </div>
          </div>
        </section>

        <!-- Main Content Split Section -->
        <div class="dashboard-split-grid">
          
          <!-- Left Column (Cash Flow Chart & Recent Transactions) -->
          <div style="display: flex; flex-direction: column; gap: 24px;">
            
            <!-- Cash Flow Chart Card -->
            <div class="fintech-card">
              <div class="card-header" style="flex-wrap: wrap; gap: 10px;">
                <div class="card-title">
                  <span class="material-icons">query_stats</span>
                  <span>Cash Flow Analysis</span>
                </div>
                <div class="card-header-actions">
                  <!-- View Mode Switcher -->
                  <div class="filter-group" style="margin: 0;" id="dashboard-cf-mode-group">
                    <button class="filter-chip ${this.cashFlowViewMode === 'trajectory' ? 'active' : ''}" data-cf-mode="trajectory" style="padding: 3px 10px; font-size: 11.5px;">Trajectory</button>
                    <button class="filter-chip ${this.cashFlowViewMode === 'net' ? 'active' : ''}" data-cf-mode="net" style="padding: 3px 10px; font-size: 11.5px;">Net Spread</button>
                    <button class="filter-chip ${this.cashFlowViewMode === 'daily' ? 'active' : ''}" data-cf-mode="daily" style="padding: 3px 10px; font-size: 11.5px;">Daily Bars</button>
                  </div>
                  <span class="kpi-badge neutral drilldown-hint" style="font-size: 11px; font-weight: 600;" title="Click chart points to drill down">
                    <span class="material-icons" style="font-size: 12px; margin-right: 2px;">touch_app</span><span class="hint-text">Click to drill down</span>
                  </span>
                </div>
              </div>

              <!-- Dynamic Mini Summary Row -->
              <div class="cf-mini-summary" id="cf-mini-summary"></div>

              <div style="position: relative; height: 260px; width: 100%; max-width: 100%; min-width: 0; overflow: hidden;">
                <canvas id="cashflow-chart-canvas"></canvas>
              </div>
            </div>

            <!-- Recent Activity Feed -->
            <div class="fintech-card">
              <div class="card-header">
                <div class="card-title">
                  <span class="material-icons">receipt_long</span>
                  <span>Recent Activity</span>
                  <span class="kpi-badge neutral" style="font-size: 11px; font-weight: 600;">${recentTx.length} items</span>
                </div>
                <div class="card-header-actions">
                  <button class="btn-ghost" id="recent-activity-add-btn" style="padding: 4px 10px; font-size: 12px;">
                    <span class="material-icons" style="font-size: 15px;">add</span> New
                  </button>
                  <button class="btn-ghost" id="view-all-tx-btn" style="padding: 4px 10px; font-size: 12px;">
                    Full Ledger <span class="material-icons" style="font-size: 15px;">arrow_forward</span>
                  </button>
                </div>
              </div>

              ${recentTx.length === 0 ? `
                <div style="text-align: center; padding: 48px 20px; color: var(--text-muted);">
                  <div style="width: 56px; height: 56px; border-radius: 50%; background: var(--bg-surface-subtle); border: 1px solid var(--glass-border); display: flex; align-items: center; justify-content: center; margin: 0 auto 16px;">
                    <span class="material-icons" style="font-size: 28px; opacity: 0.5;">receipt</span>
                  </div>
                  <div style="font-size: 15px; font-weight: 600; color: var(--text-primary); margin-bottom: 4px;">No transactions recorded yet</div>
                  <div style="font-size: 13px; margin-bottom: 20px;">Add your first transaction or sync with your cloud account.</div>
                  <button class="btn-primary" id="empty-add-tx-btn" style="width: auto;">
                    <span class="material-icons" style="font-size: 16px;">add</span> Add Transaction
                  </button>
                </div>
              ` : `
                <div class="tx-list">
                  ${recentTx.map(tx => this.renderTransactionRow(tx, state.categories)).join('')}
                </div>
              `}
            </div>
          </div>

          <!-- Right Column (Category Breakdown, Recurring Liabilities, Goals & Intelligence) -->
          <div style="display: flex; flex-direction: column; gap: 24px;">
            
            <!-- Category Spending / Inflow Donut & Top List -->
            <div class="fintech-card" id="dashboard-category-card">
              <div class="card-header">
                <div class="card-title">
                  <span class="material-icons">donut_large</span>
                  <span id="dashboard-cat-card-title">${this.categoryDonutType === 'income' ? 'Income by Source' : 'Spending by Category'}</span>
                </div>
                <div class="card-header-actions">
                  <div class="filter-group" style="margin: 0;" id="dashboard-cat-donut-group">
                    <button class="filter-chip ${this.categoryDonutType === 'expense' ? 'active' : ''}" data-donut-type="expense" style="padding: 3px 8px; font-size: 11px;">Expenses</button>
                    <button class="filter-chip ${this.categoryDonutType === 'income' ? 'active' : ''}" data-donut-type="income" style="padding: 3px 8px; font-size: 11px;">Income</button>
                  </div>
                  <span class="kpi-badge neutral drilldown-hint" style="font-size: 11px; font-weight: 600;" title="Click any category to drill down">
                    <span class="material-icons" style="font-size: 12px; margin-right: 2px;">touch_app</span><span class="hint-text">Drill down</span>
                  </span>
                </div>
              </div>

              <div id="dashboard-category-card-body">
                ${this.renderCategoryCardBody(state)}
              </div>
            </div>

            <!-- New Intelligence Module: Upcoming Recurring Liabilities -->
            ${this.renderRecurringWidget(state)}

            <!-- Active Savings Goals Quick Preview -->
            ${this.renderGoalsWidget(state, activeGoals)}

            <!-- Financial Intelligence Advice Card -->
            <div class="fintech-card">
              <div style="display: flex; gap: 14px; align-items: flex-start;">
                <div class="tx-icon-box" style="width: 36px; height: 36px; border-radius: 8px; background: var(--bg-surface-subtle); border: 1px solid var(--glass-border); color: var(--text-primary);">
                  <span class="material-icons" style="font-size: 18px;">insights</span>
                </div>
                <div style="min-width: 0; flex: 1;">
                  <div style="font-size: 14px; font-weight: 700; color: var(--text-primary); margin-bottom: 3px;">Smart Wealth Intelligence</div>
                  <div style="font-size: 13px; color: var(--text-secondary); line-height: 1.5; overflow-wrap: anywhere;">
                    ${(() => {
                      const totalInvested = (state.transactions || [])
                        .filter(t => t.type === 'expense' && isInvestmentCategory(state.categories, t.categoryId || t.category_id))
                        .reduce((sum, t) => sum + Number(t.amount || 0), 0);
                      if (totalInvested > 0) {
                        return `<b>Wealth Compounding:</b> You channeled ${Formatters.currency(totalInvested)} into investments. This directly expands your Net Worth and compounds future wealth!`;
                      } else if (stats.savingsRate >= 20) {
                        return `Excellent savings discipline! You are currently retaining ${stats.savingsRate}% of your capital this period.`;
                      } else {
                        return `Your daily consumption burn rate is ${Formatters.currency(Math.round(stats.dailyBurnRate))}/day. Setting category budget limits will help retain more capital for investments.`;
                      }
                    })()}
                  </div>
                </div>
              </div>
            </div>

          </div>
        </div>

        <!-- Behavioral & Historical Analytics Section -->
        <div class="analytics-charts-grid">
          <!-- Financial Trajectory & Momentum with multi-horizon toggle -->
          <div class="fintech-card">
            <div class="card-header">
              <div class="card-title">
                <span class="material-icons">bar_chart</span>
                <span>Financial Trajectory & Momentum</span>
              </div>
              <div class="card-header-actions">
                <div class="filter-group" style="margin: 0;" id="dashboard-momentum-mode-group">
                  <button class="filter-chip ${this.momentumViewMode === 'monthly' ? 'active' : ''}" data-momentum-mode="monthly" style="padding: 3px 8px; font-size: 11px;">6 Months</button>
                  <button class="filter-chip ${this.momentumViewMode === 'weekly' ? 'active' : ''}" data-momentum-mode="weekly" style="padding: 3px 8px; font-size: 11px;">8 Weeks</button>
                  <button class="filter-chip ${this.momentumViewMode === 'cumulative' ? 'active' : ''}" data-momentum-mode="cumulative" style="padding: 3px 8px; font-size: 11px;">Cumulative</button>
                </div>
              </div>
            </div>
            <div class="cf-mini-summary" id="momentum-mini-summary" style="margin-bottom: 12px; font-size: 12px; color: var(--text-muted);">
              Track monthly income velocity, burn rate, and capital retention trends over time.
            </div>
            <div style="position: relative; height: 260px; width: 100%; max-width: 100%; min-width: 0;">
              <canvas id="monthly-trend-chart-canvas"></canvas>
            </div>
          </div>

          <!-- Day-of-Week Spending Heatmap / Velocity -->
          <div class="fintech-card">
            <div class="card-header">
              <div class="card-title">
                <span class="material-icons">view_week</span>
                <span>Day-of-Week Spending Velocity</span>
              </div>
              <div class="card-header-actions">
                <span class="kpi-badge neutral drilldown-hint" style="font-size: 11px; font-weight: 600;" title="Click any bar to drill down">
                  <span class="material-icons" style="font-size: 12px; margin-right: 2px;">touch_app</span><span class="hint-text">Click to drill down</span>
                </span>
              </div>
            </div>
            <div class="cf-mini-summary" style="margin-bottom: 12px; font-size: 12px; color: var(--text-muted);">
              Identify which days of the week experience the highest discretionary outflow. Click bar to inspect.
            </div>
            <div style="position: relative; height: 260px; width: 100%; max-width: 100%; min-width: 0;">
              <canvas id="day-of-week-chart-canvas"></canvas>
            </div>
          </div>
        </div>
      </div>
    `;
  },

  getFilterLabel(key) {
    const labels = {
      thisWeek: 'Last 7 Days',
      thisMonth: 'Current Month',
      lastMonth: 'Previous Month',
      thisYear: 'Year to Date',
      allTime: 'All Time Records'
    };
    return labels[key] || 'Current View';
  },

  getRecurringCommitments(state) {
    const list = (state.transactions || []).filter(t => {
      if (t.type !== 'expense') return false;
      const isRec = Boolean(t.isRecurring || t.is_recurring);
      const note = (t.note || '').toLowerCase();
      const isLikelyRecurring = /sip|subscription|fiber|wifi|rent|utility|utilities|bill|membership|cloud|server|gym|spotify|netflix/i.test(note);
      return isRec || isLikelyRecurring;
    });

    const now = new Date();
    const currentYear = now.getFullYear();
    const currentMonth = now.getMonth();
    const currentDay = now.getDate();

    const map = new Map();
    for (const tx of list) {
      const key = (tx.note || 'Commitment').toLowerCase().trim();
      if (!map.has(key)) {
        const cat = findCategory(state.categories, tx.categoryId || tx.category_id);
        const d = new Date(tx.timestamp);
        const dayOfMonth = d.getDate();

        // Check if an instance or payment already exists this month
        const hasProcessedThisMonth = (state.transactions || []).some(t => {
          if (t.type !== 'expense') return false;
          const td = new Date(t.timestamp);
          if (td.getFullYear() !== currentYear || td.getMonth() !== currentMonth) return false;
          const noteMatch = (t.note || '').toLowerCase().trim() === key;
          const amountMatch = Math.abs(Number(t.amount || 0) - Number(tx.amount || 0)) < 0.01;
          return noteMatch && amountMatch;
        });

        const isDueOrPast = currentDay >= dayOfMonth;
        const status = hasProcessedThisMonth ? 'processed' : (isDueOrPast ? 'due' : 'upcoming');

        map.set(key, {
          id: tx.id || tx.sync_id,
          name: tx.note || (cat ? cat.name : 'Subscription'),
          amount: Number(tx.amount || 0),
          categoryId: tx.categoryId || tx.category_id,
          categoryName: cat ? cat.name : 'Subscription',
          icon: cat ? cat.icon : 'receipt_long',
          dayOfMonth,
          timestamp: tx.timestamp,
          status,
          hasProcessedThisMonth
        });
      }
    }
    return Array.from(map.values()).sort((a, b) => a.dayOfMonth - b.dayOfMonth);
  },

  renderRecurringWidget(state) {
    const recurringList = this.getRecurringCommitments(state);
    const totalRecurring = recurringList.reduce((sum, item) => sum + item.amount, 0);

    return `
      <div class="fintech-card">
        <div class="card-header">
          <div class="card-title">
            <span class="material-icons">event_repeat</span>
            <span>Recurring Liabilities</span>
          </div>
          <button class="btn-ghost" id="manage-recurring-btn">
            View All Records <span class="material-icons" style="font-size: 16px;">arrow_forward</span>
          </button>
        </div>

        <div class="recurring-summary-strip">
          <div class="recurring-stat-item">
            <span class="recurring-stat-label">Active Commitments</span>
            <strong class="recurring-stat-val">${recurringList.length} Items</strong>
          </div>
          <div class="recurring-stat-item" style="text-align: right;">
            <span class="recurring-stat-label">Monthly Allocation</span>
            <strong class="recurring-stat-val">${Formatters.currency(totalRecurring)}</strong>
          </div>
        </div>

        ${recurringList.length === 0 ? `
          <div style="text-align: center; padding: 24px 0; color: var(--text-muted); font-size: 13px;">
            No recurring liabilities detected. Mark transactions as recurring to forecast commitments.
          </div>
        ` : `
          <div class="recurring-items-list">
            ${recurringList.map(item => `
              <div class="recurring-item-row" data-id="${item.id || ''}">
                <div class="recurring-item-left">
                  <div class="recurring-date-pill">
                    <span class="recurring-date-num">${item.dayOfMonth}th</span>
                    <span class="recurring-date-sub">Monthly</span>
                  </div>
                  <div class="recurring-item-info">
                    <div class="recurring-item-title">${item.name}</div>
                    <div class="recurring-item-meta">${item.categoryName}</div>
                  </div>
                </div>
                <div class="recurring-item-right">
                  <div class="recurring-item-amount">-${Formatters.currency(item.amount)}</div>
                  <span class="kpi-badge ${item.status === 'processed' ? 'positive' : 'neutral'}" style="font-size: 10px; padding: 2px 7px;">
                    ${item.status === 'processed' ? 'Processed' : `Due ${item.dayOfMonth}th`}
                  </span>
                </div>
              </div>
            `).join('')}
          </div>
        `}
      </div>
    `;
  },

  renderGoalsWidget(state, activeGoals) {
    return `
      <div class="fintech-card">
        <div class="card-header">
          <div class="card-title">
            <span class="material-icons">savings</span>
            <span>Savings Milestones</span>
          </div>
          <button class="btn-ghost" id="view-all-goals-btn">
            Manage <span class="material-icons" style="font-size: 16px;">arrow_forward</span>
          </button>
        </div>

        ${activeGoals.length === 0 ? `
          <div style="text-align: center; padding: 24px 0; color: var(--text-muted); font-size: 13px;">
            No active savings goals. Create one to track your milestones!
          </div>
        ` : `
          <div style="display: flex; flex-direction: column; gap: 14px;">
            ${activeGoals.map(goal => {
              const saved = goal.savedAmount || goal.saved_amount || 0;
              const target = goal.targetAmount || goal.target_amount || 1;
              const pct = Math.min(100, Math.round((saved / target) * 100));
              return `
                <div class="goal-preview-card" data-goal-id="${goal.id || ''}">
                  <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 6px;">
                    <span style="font-weight: 700; font-size: 14px; color: var(--text-primary);">${goal.name}</span>
                    <span style="font-size: 12px; font-weight: 700; color: var(--primary);">${pct}%</span>
                  </div>
                  <div class="progress-track" style="margin: 6px 0 8px; height: 6px;">
                    <div class="progress-bar-fill safe" style="width: ${pct}%;"></div>
                  </div>
                  <div style="display: flex; justify-content: space-between; font-size: 11px; color: var(--text-muted);">
                    <span>${Formatters.currency(saved)} saved</span>
                    <span>Target: ${Formatters.currency(target)}</span>
                  </div>
                </div>
              `;
            }).join('')}
          </div>
        `}
      </div>
    `;
  },

  renderFilterChip(key, label, activeKey) {
    const isActive = key === activeKey;
    return `
      <button class="filter-chip ${isActive ? 'active' : ''}" data-filter="${key}">
        ${label}
      </button>
    `;
  },

  renderTransactionRow(tx, categories) {
    const cat = findCategory(categories, tx.categoryId || tx.category_id);
    const icon = IconHelper.getMaterialIcon(cat ? cat.icon : 'category');
    const flowKind = getTransactionFlowKind(categories, tx);
    const isIncome = flowKind === 'income';
    const isTransfer = flowKind === 'transfer';
    const isCapital = flowKind === 'capital';
    const badgeLabel = getNonExpenseBadgeLabel(categories, tx);
    const formattedAmount = (isIncome ? '+' : '-') + Formatters.currency(tx.amount);
    const amountClass = isIncome ? 'income' : isTransfer ? 'transfer' : isCapital ? 'capital' : 'expense';
    const rowModClass = isTransfer ? 'ledger-row-transfer' : isCapital ? 'ledger-row-capital' : '';

    return `
      <div class="tx-row ${rowModClass}" data-sync-id="${tx.sync_id || ''}" data-id="${tx.id || ''}">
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
            </div>
          </div>
        </div>
        <div class="tx-right">
          <div>
            <div class="tx-amount ${amountClass}">${formattedAmount}</div>
            <div class="tx-date">${Formatters.relativeDate(tx.timestamp)}</div>
          </div>
          <span class="material-icons" style="color: var(--text-muted); font-size: 18px;">chevron_right</span>
        </div>
      </div>
    `;
  },

  getRecentTransactions(state) {
    return [...state.transactions]
      .sort((a, b) => new Date(b.timestamp) - new Date(a.timestamp))
      .slice(0, 6);
  },

  getCardBillAlerts(state) {
    const cards = (state.bankAccounts || []).filter(acc => 
      acc.account_type === 'credit_card' || 
      acc.accountType === 'credit_card' ||
      acc.account_type === 'Credit Card' || 
      acc.accountType === 'Credit Card'
    );
    
    const alerts = [];
    const today = new Date();
    const todayDay = today.getDate();

    for (const card of cards) {
      const notifyEnabled = card.auto_notify_bill !== false && card.autoNotifyBill !== false;
      if (!notifyEnabled) continue;

      const billingDay = Number(card.billing_cycle_day || card.billingCycleDay || 0);
      const dueDay = Number(card.payment_due_day || card.paymentDueDay || 0);
      const debt = Number(card.balance || 0);
      const cardName = card.name || card.bank_name || 'Credit Card';
      const lastBill = Number(card.last_bill_amount || card.lastBillAmount || debt);

      if (billingDay > 0 && (todayDay === billingDay || todayDay === billingDay + 1)) {
        alerts.push({
          type: 'statement',
          card,
          title: `Statement Generated: ${cardName}`,
          message: `Bill generated for ${cardName}. Total due: ${Formatters.currency(lastBill > 0 ? lastBill : debt)}${dueDay > 0 ? ` (Due on day ${dueDay})` : ''}.`,
          severity: 'info'
        });
        continue;
      }

      if (dueDay > 0 && debt > 0) {
        let daysUntilDue = dueDay - todayDay;
        if (daysUntilDue < 0) {
          const daysInMonth = new Date(today.getFullYear(), today.getMonth() + 1, 0).getDate();
          daysUntilDue = (daysInMonth - todayDay) + dueDay;
        }

        if (daysUntilDue >= 0 && daysUntilDue <= 3) {
          alerts.push({
            type: 'due',
            card,
            title: `Payment Due: ${cardName}`,
            message: daysUntilDue === 0
              ? `Payment of ${Formatters.currency(debt)} for ${cardName} is due today!`
              : `Payment of ${Formatters.currency(debt)} for ${cardName} is due in ${daysUntilDue} day${daysUntilDue > 1 ? 's' : ''}!`,
            severity: 'warning'
          });
        }
      }
    }

    return alerts;
  },

  renderCardBillAlerts(alerts) {
    if (!alerts || alerts.length === 0) return '';

    return `
      <div class="card-bill-alerts-container" style="display: flex; flex-direction: column; gap: 10px; margin-top: 14px;">
        ${alerts.map(a => `
          <div class="card-bill-alert" style="display: flex; align-items: center; justify-content: space-between; gap: 16px; padding: 12px 18px; border-radius: var(--radius-md); background: ${a.severity === 'warning' ? 'rgba(239, 68, 68, 0.1)' : 'rgba(59, 130, 246, 0.1)'}; border: 1px solid ${a.severity === 'warning' ? 'rgba(239, 68, 68, 0.3)' : 'rgba(59, 130, 246, 0.3)'};">
            <div style="display: flex; align-items: center; gap: 12px; min-width: 0;">
              <div style="width: 36px; height: 36px; border-radius: var(--radius-sm); display: flex; align-items: center; justify-content: center; background: ${a.severity === 'warning' ? 'rgba(239, 68, 68, 0.18)' : 'rgba(59, 130, 246, 0.18)'}; color: ${a.severity === 'warning' ? 'var(--error)' : 'var(--primary)'}; flex-shrink: 0;">
                <span class="material-icons" style="font-size: 20px;">${a.severity === 'warning' ? 'notification_important' : 'receipt'}</span>
              </div>
              <div style="min-width: 0;">
                <div style="font-size: 13.5px; font-weight: 700; color: var(--text-primary); white-space: nowrap; overflow: hidden; text-overflow: ellipsis;">${a.title}</div>
                <div style="font-size: 12px; color: var(--text-secondary); margin-top: 2px;">${a.message}</div>
              </div>
            </div>
            <div style="display: flex; align-items: center; gap: 10px; flex-shrink: 0;">
              <button class="btn-primary btn-sm alert-pay-bill-btn" data-card-id="${a.card.sync_id || a.card.id}" style="padding: 6px 14px; font-size: 12px; height: 32px; border-radius: var(--radius-sm);">
                Pay Bill
              </button>
            </div>
          </div>
        `).join('')}
      </div>
    `;
  },

  renderCategoryCardBody(state) {
    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const stats = this.calculateStats(state);
    const isIncome = this.categoryDonutType === 'income';
    const activeTotal = isIncome ? stats.totalIncome : stats.consumptionExpenses;
    const topCategories = this.getTopCategories(state, activeTotal, activeTheme, this.categoryDonutType);
    const centerTitle = isIncome ? 'Total Inflow' : 'Total Spend';

    if (activeTotal <= 0 || topCategories.length === 0) {
      return `
        <div style="text-align: center; padding: 36px 0; color: var(--text-muted); font-size: 13px;">
          ${isIncome ? 'No income records in this period.' : 'No consumption expense records in this period.'}
        </div>
      `;
    }

    return `
      <div style="position: relative; height: 210px; width: 100%; max-width: 100%; min-width: 0; display: flex; align-items: center; justify-content: center; margin-bottom: 16px;">
        <canvas id="category-donut-canvas"></canvas>
        <div class="nw-donut-center" style="max-width: 150px;">
          <div class="nw-donut-center-label" id="dashboard-cat-donut-label" style="max-width: 145px; font-size: 9.5px; letter-spacing: 0.3px;">${centerTitle}</div>
          <div class="nw-donut-center-val" id="dashboard-cat-donut-val" style="font-size: 17px;">${Formatters.compactCurrency(activeTotal)}</div>
        </div>
      </div>
      <div style="display: flex; flex-direction: column; gap: 6px;" id="dashboard-category-list">
        ${topCategories.map((cat, idx) => `
          <div class="category-breakdown-row" data-cat-name="${cat.name}" data-cat-idx="${idx}" title="Click to view all ${cat.name} transactions">
            <div style="display: flex; justify-content: space-between; font-size: 13px; font-weight: 600; margin-bottom: 6px;">
              <span style="display: flex; align-items: center; gap: 8px; color: var(--text-primary); min-width: 0;">
                <span class="nw-color-dot" style="background: ${cat.color}; flex-shrink: 0;"></span>
                <span class="material-icons" style="font-size: 15px; opacity: 0.8; flex-shrink: 0;">${IconHelper.getMaterialIcon(cat.icon)}</span>
                <span style="overflow: hidden; text-overflow: ellipsis; white-space: nowrap;">${cat.name}</span>
              </span>
              <span style="color: var(--text-primary); display: flex; align-items: center; gap: 6px; flex-shrink: 0; margin-left: 8px;">
                <span>${Formatters.currency(cat.amount)}</span>
                <span style="font-size: 11px; color: var(--text-muted); font-weight: 500;">(${cat.percent}%)</span>
                <span class="material-icons" style="font-size: 14px; color: var(--text-muted);">chevron_right</span>
              </span>
            </div>
            <div class="progress-track" style="margin: 0; height: 5px;">
              <div class="progress-bar-fill" style="width: ${cat.percent}%; background: ${cat.color};"></div>
            </div>
          </div>
        `).join('')}
      </div>
    `;
  },

  getTopCategories(state, totalAmount, themeId = 'dark', flowType = 'expense') {
    if (!totalAmount || totalAmount <= 0) return [];

    const categoryMap = {};
    const range = DateRangeHelper.getDateRange(state.dateFilter);
    const txList = (state.transactions || []).filter(t => {
      const ts = new Date(t.timestamp);
      if (ts < range.start || ts > range.end) return false;
      if (flowType === 'income') return t.type === 'income';
      return isConsumptionExpense(state.categories, t);
    });

    for (const tx of txList) {
      const cat = findCategory(state.categories, tx.categoryId || tx.category_id);
      const name = cat ? cat.name : (tx.note || (flowType === 'income' ? 'Direct Income' : 'Other'));
      const icon = cat ? cat.icon : (flowType === 'income' ? 'payments' : 'category');
      if (!categoryMap[name]) {
        categoryMap[name] = { name, icon, amount: 0, count: 0 };
      }
      categoryMap[name].amount += Number(tx.amount || 0);
      categoryMap[name].count += 1;
    }

    const palette = getThemePalette(themeId);

    const sorted = Object.values(categoryMap).sort((a, b) => b.amount - a.amount);
    
    let displayList = [];
    if (sorted.length > 5) {
      const top4 = sorted.slice(0, 4);
      const remainder = sorted.slice(4);
      const remainderAmount = remainder.reduce((sum, c) => sum + c.amount, 0);
      const remainderCount = remainder.reduce((sum, c) => sum + c.count, 0);
      displayList = [
        ...top4,
        {
          name: `Other (${remainder.length} ${flowType === 'income' ? 'sources' : 'categories'})`,
          icon: 'more_horiz',
          amount: remainderAmount,
          count: remainderCount
        }
      ];
    } else {
      displayList = sorted;
    }

    return displayList.map((c, idx) => ({
      ...c,
      color: palette[idx % palette.length],
      percent: totalAmount > 0 ? Math.round((c.amount / totalAmount) * 100) : 0
    }));
  },

  calculateStats(state) {
    const range = DateRangeHelper.getDateRange(state.dateFilter);
    const txList = (state.transactions || []).filter(t => {
      const ts = new Date(t.timestamp);
      return ts >= range.start && ts <= range.end;
    });

    let totalIncome = 0;
    let totalExpenses = 0;
    let capitalAllocations = 0;
    let consumptionExpenses = 0;

    for (const tx of txList) {
      if (tx.type === 'income') {
        totalIncome += Number(tx.amount || 0);
      } else if (!isTransferTransaction(tx)) {
        const amt = Number(tx.amount || 0);
        totalExpenses += amt;
        if (isCapitalAllocation(state.categories, tx)) {
          capitalAllocations += amt;
        } else {
          consumptionExpenses += amt;
        }
      }
    }

    const carryForwardEnabled = state.userSettings?.carryForwardEnabled !== false && state.userSettings?.carry_forward_enabled !== false;
    let carriedForward = 0;

    const isEligibleFilter = state.dateFilter === 'thisMonth' || state.dateFilter === 'lastMonth' || state.dateFilter === 'thisYear';
    if (carryForwardEnabled && isEligibleFilter) {
      for (const tx of (state.transactions || [])) {
        const ts = new Date(tx.timestamp);
        if (ts < range.start) {
          if (tx.type === 'income') {
            carriedForward += Number(tx.amount || 0);
          } else if (!isTransferTransaction(tx)) {
            carriedForward -= Number(tx.amount || 0);
          }
        }
      }
    }

    const periodNet = totalIncome - totalExpenses;
    const balance = periodNet + carriedForward;
    const savingsRate = totalIncome > 0
      ? Math.max(0, Math.min(100, Math.round(((totalIncome - consumptionExpenses) / totalIncome) * 100)))
      : 0;
    const totalVolume = totalIncome + consumptionExpenses;
    const inflowRatio = totalVolume > 0 ? Math.round((totalIncome / totalVolume) * 100) : 50;

    const daysElapsed = Math.max(1, Formatters.daysElapsedInMonth());
    const daysRemaining = Formatters.daysRemainingInMonth();
    const totalDays = Formatters.daysInCurrentMonth();
    const monthPercentElapsed = Math.min(100, Math.round((daysElapsed / totalDays) * 100));

    let dailyBurnRate = 0;
    let projectedBalance = balance;
    let forecastStatus = 'safe';
    let burnRateStatus = 'positive';

    const monthlyIncome = state.userSettings?.monthlyIncome || state.userSettings?.monthly_income || 0;

    if (state.dateFilter === 'thisMonth') {
      // Only lifestyle consumption expenses are projected into daily burn rate.
      // Lump-sum savings and investments occur periodically and are not daily burns.
      dailyBurnRate = consumptionExpenses / daysElapsed;
      projectedBalance = balance - (dailyBurnRate * daysRemaining);
      
      if (projectedBalance > monthlyIncome * 0.2) {
        forecastStatus = 'safe';
      } else if (projectedBalance > 0) {
        forecastStatus = 'caution';
      } else {
        forecastStatus = 'deficit';
      }

      if (monthlyIncome > 0 && dailyBurnRate > (monthlyIncome / 30)) {
        burnRateStatus = 'negative';
      }
    } else {
      const diffMs = range.end - range.start;
      const activeDays = Math.max(1, Math.round(diffMs / (1000 * 60 * 60 * 24)));
      dailyBurnRate = consumptionExpenses / activeDays;
      projectedBalance = balance;
      forecastStatus = balance >= 0 ? 'safe' : 'deficit';
    }

    let inflowDeltaText = '';
    if (monthlyIncome > 0) {
      const diff = totalIncome - monthlyIncome;
      if (diff > 0) inflowDeltaText = `+${Formatters.compactCurrency(diff)} vs base`;
      else if (diff < 0) inflowDeltaText = `${Formatters.compactCurrency(Math.abs(diff))} under base`;
      else inflowDeltaText = 'Target reached';
    }

    return {
      totalIncome,
      totalExpenses,
      capitalAllocations,
      consumptionExpenses,
      balance,
      carriedForward,
      periodNet,
      savingsRate,
      inflowRatio,
      dailyBurnRate,
      projectedBalance,
      forecastStatus,
      burnRateStatus,
      daysElapsed,
      daysRemaining,
      totalDays,
      monthPercentElapsed,
      inflowDeltaText
    };
  },

  bindEvents(state) {
    // Filter chip clicks
    const chips = document.querySelectorAll('.filter-chip[data-filter]');
    chips.forEach(chip => {
      chip.addEventListener('click', () => {
        const filter = chip.getAttribute('data-filter');
        StateManager.setState({ dateFilter: filter });
      });
    });

    // Hero Quick Add CTA
    document.getElementById('hero-quick-add-btn')?.addEventListener('click', () => {
      import('./add-transaction.js').then(({ AddTransactionModal }) => {
        AddTransactionModal.show(null);
      });
    });

    // Recent Activity Add CTA
    document.getElementById('recent-activity-add-btn')?.addEventListener('click', () => {
      import('./add-transaction.js').then(({ AddTransactionModal }) => {
        AddTransactionModal.show(null);
      });
    });

    // View All Transactions CTA
    document.getElementById('view-all-tx-btn')?.addEventListener('click', () => {
      StateManager.setState({ navIndex: 1 });
    });

    // Manage Recurring Liabilities CTA
    document.getElementById('manage-recurring-btn')?.addEventListener('click', () => {
      import('./all-transactions.js').then(({ AllTransactionsPage }) => {
        AllTransactionsPage.activeTypeFilter = 'recurring';
        StateManager.setState({ navIndex: 1 });
      });
    });

    // View All Goals CTA
    document.getElementById('view-all-goals-btn')?.addEventListener('click', () => {
      StateManager.setState({ navIndex: 3 });
    });

    // Goal Preview Cards Click
    document.querySelectorAll('.goal-preview-card').forEach(card => {
      card.addEventListener('click', () => {
        StateManager.setState({ navIndex: 3 });
      });
    });

    // Recurring Items Click
    document.querySelectorAll('.recurring-item-row').forEach(row => {
      row.addEventListener('click', () => {
        const id = row.getAttribute('data-id');
        const tx = state.transactions.find(t => String(t.id) === String(id) || (t.sync_id && t.sync_id === id));
        if (tx) {
          import('./add-transaction.js').then(({ AddTransactionModal }) => {
            AddTransactionModal.show(tx);
          });
        } else {
          import('./all-transactions.js').then(({ AllTransactionsPage }) => {
            AllTransactionsPage.activeTypeFilter = 'recurring';
            StateManager.setState({ navIndex: 1 });
          });
        }
      });
    });

    // Empty state Add Tx CTA
    document.getElementById('empty-add-tx-btn')?.addEventListener('click', () => {
      import('./add-transaction.js').then(({ AddTransactionModal }) => {
        AddTransactionModal.show(null);
      });
    });

    // Transaction row click to edit
    const rows = document.querySelectorAll('.tx-row');
    rows.forEach(row => {
      row.addEventListener('click', () => {
        const syncId = row.getAttribute('data-sync-id');
        const localId = row.getAttribute('data-id');
        const tx = state.transactions.find(t => (syncId && t.sync_id === syncId) || (localId && String(t.id) === String(localId)));
        if (tx) {
          import('./add-transaction.js').then(({ AddTransactionModal }) => {
            AddTransactionModal.show(tx);
          });
        }
      });
    });

    // Credit card bill alert CTA
    document.querySelectorAll('.alert-pay-bill-btn').forEach(btn => {
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        const cardId = btn.getAttribute('data-card-id');
        const card = (state.bankAccounts || []).find(a => String(a.sync_id || a.id) === String(cardId));
        if (card) {
          NetWorthPage.showPayBillModal(card);
        }
      });
    });

    // Cash flow view mode switch buttons
    document.querySelectorAll('#dashboard-cf-mode-group [data-cf-mode]').forEach(btn => {
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        const mode = btn.getAttribute('data-cf-mode');
        if (this.cashFlowViewMode !== mode) {
          this.cashFlowViewMode = mode;
          document.querySelectorAll('#dashboard-cf-mode-group [data-cf-mode]').forEach(b => {
            b.classList.toggle('active', b.getAttribute('data-cf-mode') === mode);
          });
          this.renderCashFlowChart(state);
        }
      });
    });

    // Category donut mode toggle buttons
    document.querySelectorAll('#dashboard-cat-donut-group [data-donut-type]').forEach(btn => {
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        const donutType = btn.getAttribute('data-donut-type');
        if (this.categoryDonutType !== donutType) {
          this.categoryDonutType = donutType;
          document.querySelectorAll('#dashboard-cat-donut-group [data-donut-type]').forEach(b => {
            b.classList.toggle('active', b.getAttribute('data-donut-type') === donutType);
          });
          this.refreshCategoryDonut(state);
        }
      });
    });

    // Momentum view mode toggle buttons
    document.querySelectorAll('#dashboard-momentum-mode-group [data-momentum-mode]').forEach(btn => {
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        const mode = btn.getAttribute('data-momentum-mode');
        if (this.momentumViewMode !== mode) {
          this.momentumViewMode = mode;
          document.querySelectorAll('#dashboard-momentum-mode-group [data-momentum-mode]').forEach(b => {
            b.classList.toggle('active', b.getAttribute('data-momentum-mode') === mode);
          });
          this.renderMonthlyTrendChart(state);
        }
      });
    });

    // Bind initial category hover & click events
    this.bindCategoryEvents(state);

    // Initialize Charts after DOM render
    this.renderCharts(state);
  },

  renderCharts(state) {
    this.renderCashFlowChart(state);
    this.renderCategoryChart(state);
    this.renderMonthlyTrendChart(state);
    this.renderDayOfWeekChart(state);
  },

  renderCashFlowChart(state) {
    const cashFlowCtx = document.getElementById('cashflow-chart-canvas');
    if (!cashFlowCtx) return;

    if (cashFlowChartInstance) {
      cashFlowChartInstance.destroy();
      cashFlowChartInstance = null;
    }

    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const isLight = isLightTheme(activeTheme);
    const themeObj = getTheme(activeTheme);
    const primaryColor = themeObj.primary || (isLight ? '#0F172A' : '#FFFFFF');
    const textColor = isLight ? '#475569' : '#94A3B8';
    const gridColor = isLight ? 'rgba(0, 0, 0, 0.05)' : 'rgba(255, 255, 255, 0.05)';
    const tooltipBg = isLight ? '#FFFFFF' : (themeObj.surface || '#11141E');
    const tooltipTitle = isLight ? '#0F172A' : (themeObj.primary || '#FFFFFF');
    const tooltipBorder = isLight ? 'rgba(0, 0, 0, 0.08)' : 'rgba(255, 255, 255, 0.12)';

    const range = DateRangeHelper.getDateRange(state.dateFilter);
    const filteredTx = state.transactions
      .filter(t => {
        const ts = new Date(t.timestamp);
        return ts >= range.start && ts <= range.end;
      })
      .sort((a, b) => new Date(a.timestamp) - new Date(b.timestamp));

    // Group by date
    const daysMap = {};
    filteredTx.forEach(tx => {
      const dStr = new Date(tx.timestamp).toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
      if (!daysMap[dStr]) {
        daysMap[dStr] = {
          income: 0,
          expense: 0,
          transactions: [],
          dateObj: new Date(tx.timestamp)
        };
      }
      if (tx.type === 'income') {
        daysMap[dStr].income += Number(tx.amount || 0);
        daysMap[dStr].transactions.push(tx);
      } else if (isConsumptionExpense(state.categories, tx)) {
        daysMap[dStr].expense += Number(tx.amount || 0);
        daysMap[dStr].transactions.push(tx);
      }
    });

    const dayEntries = Object.entries(daysMap);
    const labels = [];
    let cumIncome = 0;
    let cumExpense = 0;
    const incomeCumulative = [];
    const expenseCumulative = [];
    const dailyNetList = [];
    const dailyIncomeList = [];
    const dailyExpenseList = [];

    if (dayEntries.length === 0) {
      labels.push('Today');
      incomeCumulative.push(0);
      expenseCumulative.push(0);
      dailyNetList.push(0);
      dailyIncomeList.push(0);
      dailyExpenseList.push(0);
    } else {
      dayEntries.forEach(([day, vals]) => {
        labels.push(day);
        cumIncome += vals.income;
        cumExpense += vals.expense;
        incomeCumulative.push(cumIncome);
        expenseCumulative.push(cumExpense);
        dailyNetList.push(vals.income - vals.expense);
        dailyIncomeList.push(vals.income);
        dailyExpenseList.push(vals.expense);
      });
    }

    const netPeriod = cumIncome - cumExpense;

    // Update Mini Summary
    const summaryContainer = document.getElementById('cf-mini-summary');
    if (summaryContainer) {
      if (this.cashFlowViewMode === 'trajectory') {
        summaryContainer.innerHTML = `
          <div class="cf-mini-item"><span>Total Inflow</span><strong>+${Formatters.currency(cumIncome)}</strong></div>
          <div class="cf-mini-item"><span>Total Outflow</span><strong>-${Formatters.currency(cumExpense)}</strong></div>
          <div class="cf-mini-item"><span>Net Margin</span><strong style="color: ${netPeriod >= 0 ? 'var(--primary)' : 'var(--error)'};">${(netPeriod >= 0 ? '+' : '') + Formatters.currency(netPeriod)}</strong></div>
        `;
      } else if (this.cashFlowViewMode === 'net') {
        let maxSurplusDay = null;
        let maxDeficitDay = null;
        dayEntries.forEach(([day, vals]) => {
          const net = vals.income - vals.expense;
          if (net > 0 && (!maxSurplusDay || net > (maxSurplusDay[1].income - maxSurplusDay[1].expense))) {
            maxSurplusDay = [day, vals];
          }
          if (net < 0 && (!maxDeficitDay || net < (maxDeficitDay[1].income - maxDeficitDay[1].expense))) {
            maxDeficitDay = [day, vals];
          }
        });
        summaryContainer.innerHTML = `
          <div class="cf-mini-item"><span>Net Period Cashflow</span><strong style="color: ${netPeriod >= 0 ? 'var(--primary)' : 'var(--error)'};">${(netPeriod >= 0 ? '+' : '') + Formatters.currency(netPeriod)}</strong></div>
          <div class="cf-mini-item"><span>Top Surplus</span><strong>${maxSurplusDay ? `${maxSurplusDay[0]} (+${Formatters.compactCurrency(maxSurplusDay[1].income - maxSurplusDay[1].expense)})` : 'None'}</strong></div>
          <div class="cf-mini-item"><span>Top Outflow</span><strong>${maxDeficitDay ? `${maxDeficitDay[0]} (-${Formatters.compactCurrency(maxDeficitDay[1].expense - maxDeficitDay[1].income)})` : 'None'}</strong></div>
        `;
      } else {
        summaryContainer.innerHTML = `
          <div class="cf-mini-item"><span>Active Days</span><strong>${dayEntries.length}</strong></div>
          <div class="cf-mini-item"><span>Daily Avg Inflow</span><strong>${Formatters.compactCurrency(dayEntries.length ? cumIncome / dayEntries.length : 0)}</strong></div>
          <div class="cf-mini-item"><span>Daily Avg Outflow</span><strong>${Formatters.compactCurrency(dayEntries.length ? cumExpense / dayEntries.length : 0)}</strong></div>
        `;
      }
    }

    // Chart Options & Datasets by Mode
    let chartConfig = null;

    if (this.cashFlowViewMode === 'trajectory') {
      const gradientInflows = cashFlowCtx.getContext('2d').createLinearGradient(0, 0, 0, 240);
      gradientInflows.addColorStop(0, hexToRgba(primaryColor, isLight ? 0.14 : 0.24));
      gradientInflows.addColorStop(1, 'transparent');

      const gradientOutflows = cashFlowCtx.getContext('2d').createLinearGradient(0, 0, 0, 240);
      gradientOutflows.addColorStop(0, isLight ? 'rgba(100, 116, 139, 0.08)' : 'rgba(148, 163, 184, 0.08)');
      gradientOutflows.addColorStop(1, 'transparent');

      chartConfig = {
        type: 'line',
        data: {
          labels,
          datasets: [
            {
              label: 'Inflows',
              data: incomeCumulative,
              borderColor: primaryColor,
              backgroundColor: gradientInflows,
              borderWidth: 2,
              tension: 0.35,
              fill: true,
              pointRadius: labels.length > 15 ? 0 : 3.5,
              pointHoverRadius: 6,
              pointBackgroundColor: primaryColor
            },
            {
              label: 'Outflows',
              data: expenseCumulative,
              borderColor: isLight ? '#64748B' : '#94A3B8',
              backgroundColor: gradientOutflows,
              borderWidth: 2,
              tension: 0.35,
              fill: true,
              pointRadius: labels.length > 15 ? 0 : 3.5,
              pointHoverRadius: 6,
              pointBackgroundColor: isLight ? '#64748B' : '#94A3B8'
            }
          ]
        },
        options: {
          responsive: true,
          maintainAspectRatio: false,
          interaction: { mode: 'index', intersect: false },
          layout: { padding: { top: 6, right: 8, bottom: 4, left: 4 } },
          onHover: (event, activeElements) => {
            if (event.native && event.native.target) {
              event.native.target.style.cursor = activeElements.length ? 'pointer' : 'default';
            }
          },
          onClick: (event, elements) => {
            if (!elements || !elements.length) return;
            const idx = elements[0].index;
            const dayLabel = labels[idx];
            const dayData = daysMap[dayLabel];
            if (dayData?.transactions?.length > 0) {
              this.showDateDrillDown(dayLabel, dayData, state);
            }
          },
          plugins: {
            legend: {
              position: 'top',
              labels: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 11.5, weight: 600 }, boxWidth: 10, padding: 12 }
            },
            tooltip: {
              backgroundColor: tooltipBg,
              titleColor: tooltipTitle,
              bodyColor: textColor,
              borderColor: tooltipBorder,
              borderWidth: 1,
              padding: 10,
              cornerRadius: 6,
              callbacks: {
                label: (ctx) => ` ${ctx.dataset.label}: ${Formatters.currency(ctx.parsed.y)}`
              }
            }
          },
          scales: {
            x: {
              grid: { color: gridColor },
              ticks: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 10 }, maxRotation: 0, minRotation: 0, autoSkip: true, maxTicksLimit: 7 }
            },
            y: {
              grid: { color: gridColor },
              border: { dash: [3, 3] },
              ticks: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 10 }, maxTicksLimit: 5, callback: (val) => Formatters.compactCurrency(val) }
            }
          }
        }
      };
    } else if (this.cashFlowViewMode === 'net') {
      const netBarColors = dailyNetList.map(net => {
        if (net >= 0) return primaryColor;
        return 'rgba(239, 68, 68, 0.85)';
      });

      chartConfig = {
        type: 'bar',
        data: {
          labels,
          datasets: [
            {
              label: 'Net Flow',
              data: dailyNetList,
              backgroundColor: netBarColors,
              borderRadius: 4,
              maxBarThickness: 22
            }
          ]
        },
        options: {
          responsive: true,
          maintainAspectRatio: false,
          layout: { padding: { top: 6, right: 8, bottom: 4, left: 4 } },
          onHover: (event, activeElements) => {
            if (event.native && event.native.target) {
              event.native.target.style.cursor = activeElements.length ? 'pointer' : 'default';
            }
          },
          onClick: (event, elements) => {
            if (!elements || !elements.length) return;
            const idx = elements[0].index;
            const dayLabel = labels[idx];
            const dayData = daysMap[dayLabel];
            if (dayData?.transactions?.length > 0) {
              this.showDateDrillDown(dayLabel, dayData, state);
            }
          },
          plugins: {
            legend: { display: false },
            tooltip: {
              backgroundColor: tooltipBg,
              titleColor: tooltipTitle,
              bodyColor: textColor,
              borderColor: tooltipBorder,
              borderWidth: 1,
              padding: 10,
              cornerRadius: 6,
              callbacks: {
                label: (ctx) => {
                  const val = ctx.parsed.y;
                  const prefix = val >= 0 ? '+' : '';
                  const status = val >= 0 ? 'Surplus' : 'Deficit';
                  return ` Net Flow: ${prefix}${Formatters.currency(val)} (${status})`;
                }
              }
            }
          },
          scales: {
            x: {
              grid: { display: false },
              ticks: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 10 }, maxRotation: 0, minRotation: 0, autoSkip: true, maxTicksLimit: 7 }
            },
            y: {
              grid: {
                color: (ctx) => ctx.tick?.value === 0 ? (isLight ? 'rgba(0,0,0,0.35)' : 'rgba(255,255,255,0.35)') : gridColor
              },
              border: { dash: [3, 3] },
              ticks: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 10 }, maxTicksLimit: 5, callback: (val) => Formatters.compactCurrency(val) }
            }
          }
        }
      };
    } else {
      chartConfig = {
        type: 'bar',
        data: {
          labels,
          datasets: [
            {
              label: 'Inflows',
              data: dailyIncomeList,
              backgroundColor: primaryColor,
              borderRadius: 4,
              maxBarThickness: 16
            },
            {
              label: 'Outflows',
              data: dailyExpenseList,
              backgroundColor: isLight ? '#64748B' : 'rgba(148, 163, 184, 0.75)',
              borderRadius: 4,
              maxBarThickness: 16
            }
          ]
        },
        options: {
          responsive: true,
          maintainAspectRatio: false,
          layout: { padding: { top: 6, right: 8, bottom: 4, left: 4 } },
          onHover: (event, activeElements) => {
            if (event.native && event.native.target) {
              event.native.target.style.cursor = activeElements.length ? 'pointer' : 'default';
            }
          },
          onClick: (event, elements) => {
            if (!elements || !elements.length) return;
            const idx = elements[0].index;
            const dayLabel = labels[idx];
            const dayData = daysMap[dayLabel];
            if (dayData?.transactions?.length > 0) {
              this.showDateDrillDown(dayLabel, dayData, state);
            }
          },
          plugins: {
            legend: {
              position: 'top',
              labels: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 11.5, weight: 600 }, boxWidth: 10, padding: 12 }
            },
            tooltip: {
              backgroundColor: tooltipBg,
              titleColor: tooltipTitle,
              bodyColor: textColor,
              borderColor: tooltipBorder,
              borderWidth: 1,
              padding: 10,
              cornerRadius: 6,
              callbacks: {
                label: (ctx) => ` ${ctx.dataset.label}: ${Formatters.currency(ctx.parsed.y)}`
              }
            }
          },
          scales: {
            x: {
              grid: { display: false },
              ticks: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 10 }, maxRotation: 0, minRotation: 0, autoSkip: true, maxTicksLimit: 7 }
            },
            y: {
              grid: { color: gridColor },
              border: { dash: [3, 3] },
              ticks: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 10 }, maxTicksLimit: 5, callback: (val) => Formatters.compactCurrency(val) }
            }
          }
        }
      };
    }

    cashFlowChartInstance = new Chart(cashFlowCtx, chartConfig);
  },

  bindCategoryEvents(state) {
    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const stats = this.calculateStats(state);
    const isIncome = this.categoryDonutType === 'income';
    const activeTotal = isIncome ? stats.totalIncome : stats.consumptionExpenses;
    const topCats = this.getTopCategories(state, activeTotal, activeTheme, this.categoryDonutType);
    const defaultCenterLabel = isIncome ? 'Total Inflow' : 'Total Spend';

    const catRows = document.querySelectorAll('#dashboard-category-list .category-breakdown-row');
    catRows.forEach(row => {
      const idx = Number(row.getAttribute('data-cat-idx'));
      const cat = topCats[idx];

      row.addEventListener('mouseenter', () => {
        if (cat) {
          const donutLabel = document.getElementById('dashboard-cat-donut-label');
          const donutVal = document.getElementById('dashboard-cat-donut-val');
          if (donutLabel) donutLabel.textContent = `${cat.name} (${cat.percent}%)`;
          if (donutVal) donutVal.textContent = Formatters.currency(cat.amount);
          if (categoryChartInstance) {
            categoryChartInstance.setActiveElements([{ datasetIndex: 0, index: idx }]);
            categoryChartInstance.update();
          }
        }
      });

      row.addEventListener('mouseleave', () => {
        const donutLabel = document.getElementById('dashboard-cat-donut-label');
        const donutVal = document.getElementById('dashboard-cat-donut-val');
        if (donutLabel) donutLabel.textContent = defaultCenterLabel;
        if (donutVal) donutVal.textContent = Formatters.compactCurrency(activeTotal);
        if (categoryChartInstance) {
          categoryChartInstance.setActiveElements([]);
          categoryChartInstance.update();
        }
      });

      row.addEventListener('click', () => {
        if (cat) {
          this.showCategoryDrillDown(cat, state, this.categoryDonutType);
        }
      });
    });
  },

  refreshCategoryDonut(state) {
    const titleEl = document.getElementById('dashboard-cat-card-title');
    if (titleEl) {
      titleEl.textContent = this.categoryDonutType === 'income' ? 'Income by Source' : 'Spending by Category';
    }
    const container = document.getElementById('dashboard-category-card-body');
    if (container) {
      container.innerHTML = this.renderCategoryCardBody(state);
    }
    this.bindCategoryEvents(state);
    this.renderCategoryChart(state);
  },

  renderCategoryChart(state) {
    const categoryCtx = document.getElementById('category-donut-canvas');
    if (!categoryCtx) return;

    if (categoryChartInstance) {
      categoryChartInstance.destroy();
      categoryChartInstance = null;
    }

    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const isLight = isLightTheme(activeTheme);
    const stats = this.calculateStats(state);
    const isIncome = this.categoryDonutType === 'income';
    const activeTotal = isIncome ? stats.totalIncome : stats.consumptionExpenses;
    const topCats = this.getTopCategories(state, activeTotal, activeTheme, this.categoryDonutType);
    const defaultCenterLabel = isIncome ? 'Total Inflow' : 'Total Spend';

    if (topCats.length > 0) {
      const labels = topCats.map(c => c.name);
      const data = topCats.map(c => c.amount);
      const colors = topCats.map(c => c.color);

      categoryChartInstance = new Chart(categoryCtx, {
        type: 'doughnut',
        data: {
          labels,
          datasets: [{
            data,
            backgroundColor: colors,
            borderWidth: 0,
            hoverOffset: 8
          }]
        },
        options: {
          responsive: true,
          maintainAspectRatio: false,
          cutout: '74%',
          onHover: (event, activeElements) => {
            if (event.native && event.native.target) {
              event.native.target.style.cursor = activeElements.length ? 'pointer' : 'default';
            }
            const donutLabel = document.getElementById('dashboard-cat-donut-label');
            const donutVal = document.getElementById('dashboard-cat-donut-val');
            const catRows = document.querySelectorAll('#dashboard-category-list .category-breakdown-row');

            if (activeElements && activeElements.length > 0) {
              const idx = activeElements[0].index;
              const cat = topCats[idx];
              if (cat) {
                if (donutLabel) donutLabel.textContent = `${cat.name} (${cat.percent}%)`;
                if (donutVal) donutVal.textContent = Formatters.currency(cat.amount);
                catRows.forEach((r, rIdx) => {
                  r.classList.toggle('active', rIdx === idx);
                });
                return;
              }
            }

            if (donutLabel) donutLabel.textContent = defaultCenterLabel;
            if (donutVal) donutVal.textContent = Formatters.compactCurrency(activeTotal);
            catRows.forEach(r => r.classList.remove('active'));
          },
          onClick: (event, elements) => {
            if (!elements || !elements.length) return;
            const idx = elements[0].index;
            const cat = topCats[idx];
            if (cat) {
              this.showCategoryDrillDown(cat, state, this.categoryDonutType);
            }
          },
          plugins: {
            legend: { display: false },
            tooltip: { enabled: false }
          }
        }
      });

      categoryCtx.addEventListener('mouseleave', () => {
        const donutLabel = document.getElementById('dashboard-cat-donut-label');
        const donutVal = document.getElementById('dashboard-cat-donut-val');
        if (donutLabel) donutLabel.textContent = defaultCenterLabel;
        if (donutVal) donutVal.textContent = Formatters.compactCurrency(activeTotal);
        document.querySelectorAll('#dashboard-category-list .category-breakdown-row').forEach(r => {
          r.classList.remove('active');
        });
      });
    }
  },

  renderMonthlyTrendChart(state) {
    const canvas = document.getElementById('monthly-trend-chart-canvas');
    if (!canvas) return;

    if (monthlyTrendChartInstance) {
      monthlyTrendChartInstance.destroy();
      monthlyTrendChartInstance = null;
    }

    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const isLight = isLightTheme(activeTheme);
    const themeObj = getTheme(activeTheme);
    const primaryColor = themeObj.primary || (isLight ? '#0F172A' : '#FFFFFF');
    const textColor = isLight ? '#475569' : '#94A3B8';
    const gridColor = isLight ? 'rgba(0, 0, 0, 0.05)' : 'rgba(255, 255, 255, 0.05)';
    const tooltipBg = isLight ? '#FFFFFF' : (themeObj.surface || '#11141E');
    const tooltipTitle = isLight ? '#0F172A' : (themeObj.primary || '#FFFFFF');
    const tooltipBorder = isLight ? 'rgba(0, 0, 0, 0.08)' : 'rgba(255, 255, 255, 0.12)';

    const txList = state.transactions || [];
    const now = new Date();
    const summaryEl = document.getElementById('momentum-mini-summary');

    if (this.momentumViewMode === 'weekly') {
      if (summaryEl) {
        summaryEl.textContent = 'Trailing 8-week cash velocity and weekly net burn rate.';
      }

      const weeks = [];
      const startOfCurrentWeek = new Date(now);
      const day = startOfCurrentWeek.getDay();
      const diff = (day === 0 ? -6 : 1) - day;
      startOfCurrentWeek.setDate(startOfCurrentWeek.getDate() + diff);
      startOfCurrentWeek.setHours(0, 0, 0, 0);

      for (let i = 7; i >= 0; i--) {
        const wStart = new Date(startOfCurrentWeek);
        wStart.setDate(wStart.getDate() - i * 7);
        const wEnd = new Date(wStart);
        wEnd.setDate(wEnd.getDate() + 6);
        wEnd.setHours(23, 59, 59, 999);
        const label = i === 0 ? 'This Wk' : wStart.toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
        weeks.push({ label, start: wStart, end: wEnd });
      }

      const incomeData = [];
      const expenseData = [];
      const netSavingsData = [];

      weeks.forEach(w => {
        const inWeek = txList.filter(t => {
          const ts = new Date(t.timestamp);
          return ts >= w.start && ts <= w.end;
        });
        const inc = inWeek.filter(t => t.type === 'income').reduce((sum, t) => sum + Number(t.amount || 0), 0);
        const exp = inWeek.filter(t => isConsumptionExpense(state.categories, t)).reduce((sum, t) => sum + Number(t.amount || 0), 0);
        incomeData.push(inc);
        expenseData.push(exp);
        netSavingsData.push(inc - exp);
      });

      monthlyTrendChartInstance = new Chart(canvas, {
        type: 'bar',
        data: {
          labels: weeks.map(w => w.label),
          datasets: [
            {
              type: 'line',
              label: 'Weekly Net',
              data: netSavingsData,
              borderColor: primaryColor,
              backgroundColor: hexToRgba(primaryColor, 0.15),
              borderWidth: 2.5,
              pointBackgroundColor: primaryColor,
              pointBorderColor: isLight ? '#FFFFFF' : '#111215',
              pointRadius: 4,
              pointHoverRadius: 6,
              tension: 0.3,
              order: 1
            },
            {
              type: 'bar',
              label: 'Inflow',
              data: incomeData,
              backgroundColor: isLight ? 'rgba(22, 163, 74, 0.8)' : 'rgba(34, 197, 94, 0.75)',
              hoverBackgroundColor: isLight ? '#16A34A' : '#22C55E',
              borderRadius: 4,
              order: 2
            },
            {
              type: 'bar',
              label: 'Outflow',
              data: expenseData,
              backgroundColor: isLight ? 'rgba(220, 38, 38, 0.75)' : 'rgba(244, 63, 94, 0.75)',
              hoverBackgroundColor: isLight ? '#DC2626' : '#F43F5E',
              borderRadius: 4,
              order: 3
            }
          ]
        },
        options: this.getMomentumChartOptions({ textColor, gridColor, tooltipBg, tooltipTitle, tooltipBorder })
      });
      return;
    }

    if (this.momentumViewMode === 'cumulative') {
      if (summaryEl) {
        summaryEl.textContent = 'Cumulative net capital retained over the past 6 monthly cycles.';
      }

      const months = [];
      for (let i = 5; i >= 0; i--) {
        const d = new Date(now.getFullYear(), now.getMonth() - i, 1);
        months.push({
          label: d.toLocaleDateString('en-US', { month: 'short' }),
          start: new Date(d.getFullYear(), d.getMonth(), 1),
          end: new Date(d.getFullYear(), d.getMonth() + 1, 0, 23, 59, 59, 999)
        });
      }

      let runningNet = 0;
      const cumulativeData = [];

      months.forEach(m => {
        const inMonth = txList.filter(t => {
          const ts = new Date(t.timestamp);
          return ts >= m.start && ts <= m.end;
        });
        const inc = inMonth.filter(t => t.type === 'income').reduce((sum, t) => sum + Number(t.amount || 0), 0);
        const exp = inMonth.filter(t => isConsumptionExpense(state.categories, t)).reduce((sum, t) => sum + Number(t.amount || 0), 0);
        runningNet += (inc - exp);
        cumulativeData.push(runningNet);
      });

      monthlyTrendChartInstance = new Chart(canvas, {
        type: 'line',
        data: {
          labels: months.map(m => m.label),
          datasets: [
            {
              label: 'Cumulative Net Retention',
              data: cumulativeData,
              borderColor: primaryColor,
              backgroundColor: hexToRgba(primaryColor, 0.18),
              borderWidth: 3,
              fill: true,
              pointBackgroundColor: primaryColor,
              pointBorderColor: isLight ? '#FFFFFF' : '#111215',
              pointRadius: 5,
              pointHoverRadius: 7,
              tension: 0.35
            }
          ]
        },
        options: this.getMomentumChartOptions({ textColor, gridColor, tooltipBg, tooltipTitle, tooltipBorder })
      });
      return;
    }

    // Default: 'monthly'
    if (summaryEl) {
      summaryEl.textContent = 'Track monthly income velocity, burn rate, and capital retention trends over time.';
    }

    const months = [];
    for (let i = 5; i >= 0; i--) {
      const d = new Date(now.getFullYear(), now.getMonth() - i, 1);
      months.push({
        label: d.toLocaleDateString('en-US', { month: 'short' }),
        start: new Date(d.getFullYear(), d.getMonth(), 1),
        end: new Date(d.getFullYear(), d.getMonth() + 1, 0, 23, 59, 59, 999)
      });
    }

    const incomeData = [];
    const expenseData = [];
    const netSavingsData = [];

    months.forEach(m => {
      const inMonth = txList.filter(t => {
        const ts = new Date(t.timestamp);
        return ts >= m.start && ts <= m.end;
      });
      const inc = inMonth.filter(t => t.type === 'income').reduce((sum, t) => sum + Number(t.amount || 0), 0);
      const exp = inMonth.filter(t => isConsumptionExpense(state.categories, t)).reduce((sum, t) => sum + Number(t.amount || 0), 0);
      incomeData.push(inc);
      expenseData.push(exp);
      netSavingsData.push(inc - exp);
    });

    monthlyTrendChartInstance = new Chart(canvas, {
      type: 'bar',
      data: {
        labels: months.map(m => m.label),
        datasets: [
          {
            type: 'line',
            label: 'Net Savings',
            data: netSavingsData,
            borderColor: primaryColor,
            backgroundColor: hexToRgba(primaryColor, 0.15),
            borderWidth: 2.5,
            pointBackgroundColor: primaryColor,
            pointBorderColor: isLight ? '#FFFFFF' : '#111215',
            pointRadius: 4,
            pointHoverRadius: 6,
            tension: 0.3,
            order: 1
          },
          {
            type: 'bar',
            label: 'Income',
            data: incomeData,
            backgroundColor: isLight ? 'rgba(22, 163, 74, 0.8)' : 'rgba(34, 197, 94, 0.75)',
            hoverBackgroundColor: isLight ? '#16A34A' : '#22C55E',
            borderRadius: 5,
            order: 2
          },
          {
            type: 'bar',
            label: 'Expenses',
            data: expenseData,
            backgroundColor: isLight ? 'rgba(220, 38, 38, 0.75)' : 'rgba(244, 63, 94, 0.75)',
            hoverBackgroundColor: isLight ? '#DC2626' : '#F43F5E',
            borderRadius: 5,
            order: 3
          }
        ]
      },
      options: this.getMomentumChartOptions({ textColor, gridColor, tooltipBg, tooltipTitle, tooltipBorder })
    });
  },

  getMomentumChartOptions({ textColor, gridColor, tooltipBg, tooltipTitle, tooltipBorder }) {
    return {
      responsive: true,
      maintainAspectRatio: false,
      interaction: {
        mode: 'index',
        intersect: false
      },
      scales: {
        x: {
          grid: { display: false },
          ticks: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 11, weight: '600' } }
        },
        y: {
          grid: { color: gridColor },
          ticks: {
            color: textColor,
            font: { family: 'JetBrains Mono', size: 10 },
            callback: (v) => Formatters.compactCurrency(v)
          }
        }
      },
      plugins: {
        legend: {
          display: true,
          position: 'top',
          align: 'end',
          labels: {
            boxWidth: 10,
            boxHeight: 10,
            usePointStyle: true,
            pointStyle: 'circle',
            color: textColor,
            font: { family: 'Plus Jakarta Sans', size: 11 }
          }
        },
        tooltip: {
          backgroundColor: tooltipBg,
          titleColor: tooltipTitle,
          bodyColor: textColor,
          borderColor: tooltipBorder,
          borderWidth: 1,
          padding: 10,
          callbacks: {
            label: (ctx) => `${ctx.dataset.label}: ${Formatters.currency(ctx.parsed.y)}`
          }
        }
      }
    };
  },

  renderDayOfWeekChart(state) {
    const canvas = document.getElementById('day-of-week-chart-canvas');
    if (!canvas) return;

    if (dayOfWeekChartInstance) {
      dayOfWeekChartInstance.destroy();
      dayOfWeekChartInstance = null;
    }

    const activeTheme = document.documentElement.getAttribute('data-theme') || state.theme || 'dark';
    const isLight = isLightTheme(activeTheme);
    const themeObj = getTheme(activeTheme);
    const primaryColor = themeObj.primary || (isLight ? '#0F172A' : '#FFFFFF');
    const textColor = isLight ? '#475569' : '#94A3B8';
    const gridColor = isLight ? 'rgba(0, 0, 0, 0.05)' : 'rgba(255, 255, 255, 0.05)';
    const tooltipBg = isLight ? '#FFFFFF' : (themeObj.surface || '#11141E');
    const tooltipTitle = isLight ? '#0F172A' : (themeObj.primary || '#FFFFFF');
    const tooltipBorder = isLight ? 'rgba(0, 0, 0, 0.08)' : 'rgba(255, 255, 255, 0.12)';

    const dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const dayTotals = [0, 0, 0, 0, 0, 0, 0];

    const range = DateRangeHelper.getDateRange(state.dateFilter);
    const txList = (state.transactions || []).filter(t => {
      if (!isConsumptionExpense(state.categories, t)) return false;
      const ts = new Date(t.timestamp);
      return ts >= range.start && ts <= range.end;
    });

    txList.forEach(t => {
      const d = new Date(t.timestamp);
      const dayIdx = (d.getDay() + 6) % 7;
      dayTotals[dayIdx] += Number(t.amount || 0);
    });

    const maxVal = Math.max(...dayTotals);
    const backgroundColors = dayTotals.map(val => {
      if (val === 0) return isLight ? 'rgba(0,0,0,0.06)' : 'rgba(255,255,255,0.06)';
      if (val === maxVal && maxVal > 0) return primaryColor;
      return hexToRgba(primaryColor, 0.35);
    });

    dayOfWeekChartInstance = new Chart(canvas, {
      type: 'bar',
      data: {
        labels: dayNames,
        datasets: [{
          label: 'Total Spent',
          data: dayTotals,
          backgroundColor: backgroundColors,
          borderRadius: 6,
          maxBarThickness: 32
        }]
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        onHover: (event, elements) => {
          if (event.native && event.native.target) {
            event.native.target.style.cursor = elements.length ? 'pointer' : 'default';
          }
        },
        onClick: (event, elements) => {
          if (!elements || !elements.length) return;
          const idx = elements[0].index;
          this.showDayOfWeekDrillDown(dayNames[idx], idx, state);
        },
        plugins: {
          legend: { display: false },
          tooltip: {
            backgroundColor: tooltipBg,
            titleColor: tooltipTitle,
            bodyColor: textColor,
            borderColor: tooltipBorder,
            borderWidth: 1,
            padding: 10,
            callbacks: {
              label: (ctx) => `Spent: ${Formatters.currency(ctx.parsed.y)}`
            }
          }
        },
        scales: {
          x: {
            grid: { display: false },
            ticks: { color: textColor, font: { family: 'Plus Jakarta Sans', size: 11, weight: '600' } }
          },
          y: {
            grid: { color: gridColor },
            ticks: {
              color: textColor,
              font: { family: 'JetBrains Mono', size: 10 },
              callback: (v) => Formatters.compactCurrency(v)
            }
          }
        }
      }
    });
  },

  showDayOfWeekDrillDown(dayName, dayIdx, state) {
    const fullDayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const fullDay = fullDayNames[dayIdx] || dayName;
    const range = DateRangeHelper.getDateRange(state.dateFilter);
    const dayTransactions = (state.transactions || [])
      .filter(t => {
        if (!isConsumptionExpense(state.categories, t)) return false;
        const ts = new Date(t.timestamp);
        if (ts < range.start || ts > range.end) return false;
        const idx = (ts.getDay() + 6) % 7;
        return idx === dayIdx;
      })
      .sort((a, b) => new Date(b.timestamp) - new Date(a.timestamp));

    const totalSpent = dayTransactions.reduce((sum, t) => sum + Number(t.amount || 0), 0);
    const txCount = dayTransactions.length;
    const avgSpend = txCount > 0 ? totalSpent / txCount : 0;

    const overlay = document.createElement('div');
    overlay.className = 'modal-overlay active';
    overlay.innerHTML = `
      <div class="modern-modal-dialog drilldown-dialog animate-scale-up">
        <div class="modal-header" style="margin-bottom: 18px; padding-bottom: 14px;">
          <div class="modal-title" style="font-size: 18px;">
            <div class="tx-icon-box" style="width: 38px; height: 38px; border-radius: var(--radius-sm); background: var(--bg-surface-elevated); border: 1px solid var(--glass-border); color: var(--primary);">
              <span class="material-icons" style="font-size: 20px;">calendar_view_day</span>
            </div>
            <div>
              <div style="color: var(--text-primary); font-weight: 800;">${fullDay} Outflows</div>
              <div style="font-size: 12px; font-weight: 500; color: var(--text-muted); margin-top: 2px;">
                ${txCount} ${txCount === 1 ? 'expense' : 'expenses'} on ${fullDay}s in active view
              </div>
            </div>
          </div>
          <button class="modal-close-btn" id="day-drilldown-close-btn" aria-label="Close">
            <span class="material-icons" style="font-size: 18px;">close</span>
          </button>
        </div>

        <div class="drilldown-summary-grid">
          <div class="drilldown-stat-card">
            <div class="drilldown-stat-label">Total Outflow</div>
            <div class="drilldown-stat-value" style="color: var(--error);">${Formatters.currency(totalSpent)}</div>
          </div>
          <div class="drilldown-stat-card">
            <div class="drilldown-stat-label">Transactions</div>
            <div class="drilldown-stat-value" style="color: var(--text-primary);">${txCount}</div>
          </div>
          <div class="drilldown-stat-card">
            <div class="drilldown-stat-label">Average / Purchase</div>
            <div class="drilldown-stat-value" style="color: var(--text-primary);">${Formatters.currency(avgSpend)}</div>
          </div>
        </div>

        <div style="display: flex; align-items: center; justify-content: space-between; margin-bottom: 12px;">
          <div style="font-size: 13px; font-weight: 700; color: var(--text-primary); display: flex; align-items: center; gap: 6px;">
            <span class="material-icons" style="font-size: 16px; color: var(--primary);">receipt_long</span>
            <span>Recorded ${fullDay} Expenses</span>
          </div>
          <span style="font-size: 11.5px; color: var(--text-muted);">Click row to edit</span>
        </div>

        <div class="drilldown-tx-list">
          ${dayTransactions.length === 0 ? `
            <div style="text-align: center; padding: 40px 16px; color: var(--text-muted); font-size: 13px;">
              No expenses recorded on ${fullDay}s for this period.
            </div>
          ` : dayTransactions.map(tx => {
            const d = new Date(tx.timestamp);
            const dateStr = d.toLocaleDateString('en-US', { day: '2-digit', month: 'short', year: 'numeric' });
            const timeStr = d.toLocaleTimeString('en-US', { hour: '2-digit', minute: '2-digit' });
            const dayNum = d.getDate();
            const monthStr = d.toLocaleDateString('en-US', { month: 'short' });
            const cat = findCategory(state.categories, tx.categoryId || tx.category_id);

            return `
              <div class="drilldown-tx-row" data-sync-id="${tx.sync_id || ''}" data-id="${tx.id || ''}">
                <div style="display: flex; align-items: center; gap: 12px; min-width: 0;">
                  <div class="drilldown-date-badge">
                    <span class="drilldown-date-day">${dayNum}</span>
                    <span class="drilldown-date-month">${monthStr}</span>
                  </div>
                  <div style="min-width: 0;">
                    <div style="font-size: 13.5px; font-weight: 700; color: var(--text-primary); text-overflow: ellipsis; overflow: hidden; white-space: nowrap;">
                      ${tx.note || (cat ? cat.name : 'Expense')}
                    </div>
                    <div style="font-size: 11.5px; color: var(--text-muted); display: flex; align-items: center; gap: 8px; margin-top: 2px;">
                      <span>${dateStr} • ${timeStr}</span>
                      ${cat ? `<span class="tx-tag" style="font-size: 10px; padding: 1px 6px;">${cat.name}</span>` : ''}
                    </div>
                  </div>
                </div>
                <div style="text-align: right; flex-shrink: 0; margin-left: 12px;">
                  <div style="font-size: 14.5px; font-weight: 800; color: var(--error);">
                    -${Formatters.currency(tx.amount)}
                  </div>
                </div>
              </div>
            `;
          }).join('')}
        </div>

        <div style="display: flex; justify-content: space-between; align-items: center; margin-top: 22px; padding-top: 14px; border-top: 1px solid var(--glass-border);">
          <button class="btn-ghost" id="day-drilldown-ledger-btn" style="font-size: 12.5px;">
            <span class="material-icons" style="font-size: 16px;">format_list_bulleted</span> Open Full Ledger
          </button>
          <button class="btn-secondary" id="day-drilldown-dismiss-btn" style="width: auto; padding: 8px 18px; font-size: 12.5px;">
            Done
          </button>
        </div>
      </div>
    `;

    document.body.appendChild(overlay);

    const closeModal = () => {
      if (document.body.contains(overlay)) {
        overlay.classList.remove('active');
        setTimeout(() => overlay.remove(), 200);
      }
    };

    overlay.querySelector('#day-drilldown-close-btn')?.addEventListener('click', closeModal);
    overlay.querySelector('#day-drilldown-dismiss-btn')?.addEventListener('click', closeModal);
    overlay.addEventListener('click', (e) => {
      if (e.target === overlay) closeModal();
    });

    overlay.querySelector('#day-drilldown-ledger-btn')?.addEventListener('click', () => {
      closeModal();
      StateManager.setState({ navIndex: 1 });
    });

    overlay.querySelectorAll('.drilldown-tx-row').forEach(row => {
      row.addEventListener('click', () => {
        const syncId = row.getAttribute('data-sync-id');
        const localId = row.getAttribute('data-id');
        const tx = state.transactions.find(t => (syncId && t.sync_id === syncId) || (localId && String(t.id) === String(localId)));
        if (tx) {
          closeModal();
          import('./add-transaction.js').then(({ AddTransactionModal }) => {
            AddTransactionModal.show(tx);
          });
        }
      });
    });
  },

  showCategoryDrillDown(cat, state, flowType = 'expense') {
    const isIncome = flowType === 'income';
    const range = DateRangeHelper.getDateRange(state.dateFilter);
    const categoryTransactions = (state.transactions || [])
      .filter(t => {
        const ts = new Date(t.timestamp);
        if (isIncome) {
          if (t.type !== 'income') return false;
        } else {
          if (!isConsumptionExpense(state.categories, t)) return false;
        }
        if (ts < range.start || ts > range.end) return false;
        const c = findCategory(state.categories, t.categoryId || t.category_id);
        const name = c ? c.name : (isIncome ? (t.note || 'Direct Income') : 'Other');
        if (cat.name.startsWith('Other (')) {
          return true;
        }
        return name.toLowerCase() === cat.name.toLowerCase();
      })
      .sort((a, b) => new Date(b.timestamp) - new Date(a.timestamp));

    const totalAmount = categoryTransactions.reduce((sum, t) => sum + Number(t.amount || 0), 0);
    const txCount = categoryTransactions.length;
    const avgAmount = txCount > 0 ? totalAmount / txCount : 0;

    const overlay = document.createElement('div');
    overlay.className = 'modal-overlay active';
    overlay.innerHTML = `
      <div class="modern-modal-dialog drilldown-dialog animate-scale-up">
        <div class="modal-header" style="margin-bottom: 18px; padding-bottom: 14px;">
          <div class="modal-title" style="font-size: 18px;">
            <div class="tx-icon-box" style="width: 38px; height: 38px; border-radius: var(--radius-sm); background: var(--bg-surface-elevated); border: 1px solid var(--glass-border); color: var(--primary);">
              <span class="material-icons" style="font-size: 20px;">${IconHelper.getMaterialIcon(cat.icon)}</span>
            </div>
            <div>
              <div style="color: var(--text-primary); font-weight: 800;">${cat.name} ${isIncome ? 'Inflows' : 'Spending'}</div>
              <div style="font-size: 12px; font-weight: 500; color: var(--text-muted); margin-top: 2px;">
                ${txCount} ${txCount === 1 ? 'transaction' : 'transactions'} in active view
              </div>
            </div>
          </div>
          <button class="modal-close-btn" id="drilldown-close-btn" aria-label="Close">
            <span class="material-icons" style="font-size: 18px;">close</span>
          </button>
        </div>

        <div class="drilldown-summary-grid">
          <div class="drilldown-stat-card">
            <div class="drilldown-stat-label">${isIncome ? 'Total Inflow' : 'Total Spent'}</div>
            <div class="drilldown-stat-value" style="color: ${isIncome ? 'var(--success)' : 'var(--error)'};">${Formatters.currency(totalAmount)}</div>
          </div>
          <div class="drilldown-stat-card">
            <div class="drilldown-stat-label">Category Share</div>
            <div class="drilldown-stat-value" style="color: var(--text-primary);">${cat.percent || 0}%</div>
          </div>
          <div class="drilldown-stat-card">
            <div class="drilldown-stat-label">${isIncome ? 'Avg / Inflow' : 'Avg / Expense'}</div>
            <div class="drilldown-stat-value" style="color: var(--text-primary);">${Formatters.currency(avgAmount)}</div>
          </div>
        </div>

        <div style="display: flex; align-items: center; justify-content: space-between; margin-bottom: 12px;">
          <div style="font-size: 13px; font-weight: 700; color: var(--text-primary); display: flex; align-items: center; gap: 6px;">
            <span class="material-icons" style="font-size: 16px; color: var(--primary);">calendar_month</span>
            <span>Itemized Transactions by Date</span>
          </div>
          <span style="font-size: 11.5px; color: var(--text-muted);">Click row to view / edit</span>
        </div>

        <div class="drilldown-tx-list">
          ${categoryTransactions.length === 0 ? `
            <div style="text-align: center; padding: 40px 16px; color: var(--text-muted); font-size: 13px;">
              No individual transactions recorded in this category for this period.
            </div>
          ` : categoryTransactions.map(tx => {
            const d = new Date(tx.timestamp);
            const dateStr = d.toLocaleDateString('en-US', { day: '2-digit', month: 'short', year: 'numeric' });
            const timeStr = d.toLocaleTimeString('en-US', { hour: '2-digit', minute: '2-digit' });
            const dayNum = d.getDate();
            const monthStr = d.toLocaleDateString('en-US', { month: 'short' });

            return `
              <div class="drilldown-tx-row" data-sync-id="${tx.sync_id || ''}" data-id="${tx.id || ''}">
                <div style="display: flex; align-items: center; gap: 12px; min-width: 0;">
                  <div class="drilldown-date-badge">
                    <span class="drilldown-date-day">${dayNum}</span>
                    <span class="drilldown-date-month">${monthStr}</span>
                  </div>
                  <div style="min-width: 0;">
                    <div style="font-size: 13.5px; font-weight: 700; color: var(--text-primary); text-overflow: ellipsis; overflow: hidden; white-space: nowrap;">
                      ${tx.note || cat.name}
                    </div>
                    <div style="font-size: 11.5px; color: var(--text-muted); display: flex; align-items: center; gap: 8px; margin-top: 2px;">
                      <span>${dateStr} • ${timeStr}</span>
                      ${tx.paymentMode ? `<span class="tx-tag" style="font-size: 10px; padding: 1px 6px;">${tx.paymentMode}</span>` : ''}
                    </div>
                  </div>
                </div>
                <div style="text-align: right; flex-shrink: 0; margin-left: 12px;">
                  <div style="font-size: 14.5px; font-weight: 800; color: ${isIncome ? 'var(--success)' : 'var(--error)'};">
                    ${isIncome ? '+' : '-'}${Formatters.currency(tx.amount)}
                  </div>
                </div>
              </div>
            `;
          }).join('')}
        </div>

        <div style="display: flex; justify-content: space-between; align-items: center; margin-top: 22px; padding-top: 14px; border-top: 1px solid var(--glass-border);">
          <button class="btn-ghost" id="drilldown-ledger-btn" style="font-size: 12.5px;">
            <span class="material-icons" style="font-size: 16px;">format_list_bulleted</span> Open Full Ledger
          </button>
          <button class="btn-secondary" id="drilldown-dismiss-btn" style="width: auto; padding: 8px 18px; font-size: 12.5px;">
            Done
          </button>
        </div>
      </div>
    `;

    document.body.appendChild(overlay);

    const closeModal = () => {
      if (document.body.contains(overlay)) {
        overlay.classList.remove('active');
        setTimeout(() => overlay.remove(), 200);
      }
    };

    overlay.querySelector('#drilldown-close-btn')?.addEventListener('click', closeModal);
    overlay.querySelector('#drilldown-dismiss-btn')?.addEventListener('click', closeModal);
    overlay.addEventListener('click', (e) => {
      if (e.target === overlay) closeModal();
    });

    overlay.querySelector('#drilldown-ledger-btn')?.addEventListener('click', () => {
      closeModal();
      StateManager.setState({ navIndex: 1 });
    });

    overlay.querySelectorAll('.drilldown-tx-row').forEach(row => {
      row.addEventListener('click', () => {
        const syncId = row.getAttribute('data-sync-id');
        const localId = row.getAttribute('data-id');
        const tx = state.transactions.find(t => (syncId && t.sync_id === syncId) || (localId && String(t.id) === String(localId)));
        if (tx) {
          closeModal();
          import('./add-transaction.js').then(({ AddTransactionModal }) => {
            AddTransactionModal.show(tx);
          });
        }
      });
    });
  },

  showDateDrillDown(dayLabel, dayData, state) {
    const txList = (dayData.transactions || []).sort((a, b) => new Date(b.timestamp) - new Date(a.timestamp));
    const totalIncome = dayData.income || 0;
    const totalExpense = dayData.expense || 0;
    const netFlow = totalIncome - totalExpense;

    let fullDateTitle = dayLabel;
    if (dayData.dateObj) {
      fullDateTitle = dayData.dateObj.toLocaleDateString('en-US', {
        weekday: 'long',
        month: 'long',
        day: 'numeric',
        year: 'numeric'
      });
    }

    const overlay = document.createElement('div');
    overlay.className = 'modal-overlay active';
    overlay.innerHTML = `
      <div class="modern-modal-dialog drilldown-dialog animate-scale-up">
        <div class="modal-header" style="margin-bottom: 18px; padding-bottom: 14px;">
          <div class="modal-title" style="font-size: 18px;">
            <div class="tx-icon-box" style="width: 38px; height: 38px; border-radius: var(--radius-sm); background: var(--bg-surface-elevated); border: 1px solid var(--glass-border); color: var(--primary);">
              <span class="material-icons" style="font-size: 20px;">event</span>
            </div>
            <div>
              <div style="color: var(--text-primary); font-weight: 800;">${fullDateTitle}</div>
              <div style="font-size: 12px; font-weight: 500; color: var(--text-muted); margin-top: 2px;">
                ${txList.length} ${txList.length === 1 ? 'transaction' : 'transactions'} on this date
              </div>
            </div>
          </div>
          <button class="modal-close-btn" id="drilldown-close-btn" aria-label="Close">
            <span class="material-icons" style="font-size: 18px;">close</span>
          </button>
        </div>

        <div class="drilldown-summary-grid">
          <div class="drilldown-stat-card">
            <div class="drilldown-stat-label">Total Inflow</div>
            <div class="drilldown-stat-value" style="color: var(--primary);">+${Formatters.currency(totalIncome)}</div>
          </div>
          <div class="drilldown-stat-card">
            <div class="drilldown-stat-label">Total Outflow</div>
            <div class="drilldown-stat-value" style="color: var(--error);">-${Formatters.currency(totalExpense)}</div>
          </div>
          <div class="drilldown-stat-card">
            <div class="drilldown-stat-label">Net Daily Flow</div>
            <div class="drilldown-stat-value" style="color: ${netFlow >= 0 ? 'var(--primary)' : 'var(--error)'};">
              ${netFlow >= 0 ? '+' : ''}${Formatters.currency(netFlow)}
            </div>
          </div>
        </div>

        <div style="display: flex; align-items: center; justify-content: space-between; margin-bottom: 12px;">
          <div style="font-size: 13px; font-weight: 700; color: var(--text-primary); display: flex; align-items: center; gap: 6px;">
            <span class="material-icons" style="font-size: 16px; color: var(--primary);">receipt_long</span>
            <span>Activity Breakdown</span>
          </div>
          <span style="font-size: 11.5px; color: var(--text-muted);">Click row to view / edit</span>
        </div>

        <div class="drilldown-tx-list">
          ${txList.length === 0 ? `
            <div style="text-align: center; padding: 40px 16px; color: var(--text-muted); font-size: 13px;">
              No transactions recorded for this date.
            </div>
          ` : txList.map(tx => {
            const isIncome = tx.type === 'income';
            const cat = findCategory(state.categories, tx.categoryId || tx.category_id);
            const iconName = cat ? cat.icon : 'category';
            const catName = cat ? cat.name : 'General';
            const d = new Date(tx.timestamp);
            const timeStr = d.toLocaleTimeString('en-US', { hour: '2-digit', minute: '2-digit' });

            return `
              <div class="drilldown-tx-row" data-sync-id="${tx.sync_id || ''}" data-id="${tx.id || ''}">
                <div style="display: flex; align-items: center; gap: 12px; min-width: 0;">
                  <div class="tx-icon-box" style="width: 36px; height: 36px; border-radius: var(--radius-sm); background: var(--bg-surface-elevated); border: 1px solid var(--glass-border); color: ${isIncome ? 'var(--primary)' : 'var(--text-secondary)'};">
                    <span class="material-icons" style="font-size: 18px;">${IconHelper.getMaterialIcon(iconName)}</span>
                  </div>
                  <div style="min-width: 0;">
                    <div style="font-size: 13.5px; font-weight: 700; color: var(--text-primary); text-overflow: ellipsis; overflow: hidden; white-space: nowrap;">
                      ${tx.note || catName}
                    </div>
                    <div style="font-size: 11.5px; color: var(--text-muted); display: flex; align-items: center; gap: 8px; margin-top: 2px;">
                      <span>${catName} • ${timeStr}</span>
                      ${tx.paymentMode ? `<span class="tx-tag" style="font-size: 10px; padding: 1px 6px;">${tx.paymentMode}</span>` : ''}
                    </div>
                  </div>
                </div>
                <div style="text-align: right; flex-shrink: 0; margin-left: 12px;">
                  <div style="font-size: 14.5px; font-weight: 800; color: ${isIncome ? 'var(--primary)' : 'var(--error)'};">
                    ${isIncome ? '+' : '-'}${Formatters.currency(tx.amount)}
                  </div>
                </div>
              </div>
            `;
          }).join('')}
        </div>

        <div style="display: flex; justify-content: space-between; align-items: center; margin-top: 22px; padding-top: 14px; border-top: 1px solid var(--glass-border);">
          <button class="btn-ghost" id="drilldown-ledger-btn" style="font-size: 12.5px;">
            <span class="material-icons" style="font-size: 16px;">format_list_bulleted</span> Open Full Ledger
          </button>
          <button class="btn-secondary" id="drilldown-dismiss-btn" style="width: auto; padding: 8px 18px; font-size: 12.5px;">
            Done
          </button>
        </div>
      </div>
    `;

    document.body.appendChild(overlay);

    const closeModal = () => {
      if (document.body.contains(overlay)) {
        document.body.removeChild(overlay);
      }
    };

    overlay.querySelector('#drilldown-close-btn')?.addEventListener('click', closeModal);
    overlay.querySelector('#drilldown-dismiss-btn')?.addEventListener('click', closeModal);
    overlay.addEventListener('click', (e) => {
      if (e.target === overlay) closeModal();
    });

    overlay.querySelector('#drilldown-ledger-btn')?.addEventListener('click', () => {
      closeModal();
      StateManager.setState({ navIndex: 1 });
    });

    overlay.querySelectorAll('.drilldown-tx-row').forEach(row => {
      row.addEventListener('click', () => {
        const syncId = row.getAttribute('data-sync-id');
        const localId = row.getAttribute('data-id');
        const tx = state.transactions.find(t => (syncId && t.sync_id === syncId) || (localId && String(t.id) === String(localId)));
        if (tx) {
          closeModal();
          import('./add-transaction.js').then(({ AddTransactionModal }) => {
            AddTransactionModal.show(tx);
          });
        }
      });
    });
  }
};
