import 'package:flutter_test/flutter_test.dart';
import 'package:project_de_finale_desktop_app/core/dashboard_engine.dart';
import 'package:project_de_finale_desktop_app/core/format.dart';
import 'package:project_de_finale_desktop_app/core/modules.dart';

void main() {
  test('number formatting', () {
    expect(fmtInt(12480), '12,480');
    expect(fmtCompact(8450000), '8.45M');
    expect(fmtCompact(742000), '742K');
  });

  test('column suggestions match the design example', () {
    final cols = ['OrderID', 'Order_Date', 'Product_Name', 'Category', 'Qty', 'Unit_Price', 'Total Amount', 'Region', 'Customer_No'];
    final m = suggestMapping(AnalyticsModule.sales, cols, types: {'Qty': 'numeric', 'Unit_Price': 'numeric', 'Total Amount': 'numeric'});
    expect(m['orderId']!.column, 'OrderID');
    expect(m['orderDate']!.column, 'Order_Date');
    expect(m['amount']!.column, 'Total Amount');
    expect(m['quantity']!.column, 'Qty');
    expect(m['unitPrice']!.column, 'Unit_Price');
    expect(m['region']!.column, 'Region');
    expect(m['customer']!.column, 'Customer_No');
  });

  test('module tag round-trips through the dataset description', () {
    final d = describeWithModule(AnalyticsModule.hr, 'Q3 export');
    expect(moduleFromDescription(d), AnalyticsModule.hr);
    expect(stripModuleTag(d), 'Q3 export');
  });

  test('monthly bucketing and period change', () {
    final s = DashboardEngine.byMonth({'2025-07-03': 10, '2025-07-20 00:00:00': 5, '2025-08-01': 30})!;
    expect(s.length, 2);
    expect(s.first.value, 15);
    expect(DashboardEngine.periodChange(s)!.pct, 100);
  });
}
