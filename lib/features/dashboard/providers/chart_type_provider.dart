import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Available chart types for the dashboard
enum DashboardChartType { pie, bar, line, cashflow, weekday }

extension DashboardChartTypeExtension on DashboardChartType {
  String get label {
    switch (this) {
      case DashboardChartType.pie:
        return 'Pie';
      case DashboardChartType.bar:
        return 'Bar';
      case DashboardChartType.line:
        return 'Trend';
      case DashboardChartType.cashflow:
        return 'Flow';
      case DashboardChartType.weekday:
        return 'Weekdays';
    }
  }

  IconData get icon {
    switch (this) {
      case DashboardChartType.pie:
        return Icons.pie_chart_outline_rounded;
      case DashboardChartType.bar:
        return Icons.bar_chart_rounded;
      case DashboardChartType.line:
        return Icons.show_chart_rounded;
      case DashboardChartType.cashflow:
        return Icons.stacked_bar_chart_rounded;
      case DashboardChartType.weekday:
        return Icons.calendar_view_week_rounded;
    }
  }

  String get tooltip {
    switch (this) {
      case DashboardChartType.pie:
        return 'Category breakdown';
      case DashboardChartType.bar:
        return 'Category ranking & benchmark';
      case DashboardChartType.line:
        return 'Daily & cumulative trend';
      case DashboardChartType.cashflow:
        return '6-month cashflow vs savings';
      case DashboardChartType.weekday:
        return 'Day-of-week spending velocity';
    }
  }
}

/// Provider for the selected chart type
final dashboardChartTypeProvider = StateProvider<DashboardChartType>((ref) {
  return DashboardChartType.pie;
});
