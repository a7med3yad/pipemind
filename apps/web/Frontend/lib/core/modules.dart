import 'package:flutter/material.dart';

import 'theme.dart';

enum AnalyticsModule { sales, hr, marketing }

enum FieldKind { id, date, numeric, category, any }

class ModuleField {
  const ModuleField(this.key, this.label, {this.required = false, this.kind = FieldKind.any, this.synonyms = const []});
  final String key;
  final String label;
  final bool required;
  final FieldKind kind;
  final List<String> synonyms;
}

class KpiSpec {
  const KpiSpec(this.name, this.fields, this.basis, {this.anyOf = false});
  final String name;

  /// Field keys the KPI needs (all of them unless [anyOf]).
  final List<String> fields;
  final String basis;
  final bool anyOf;
}

extension AnalyticsModuleX on AnalyticsModule {
  String get label => switch (this) { AnalyticsModule.sales => 'Sales', AnalyticsModule.hr => 'HR', AnalyticsModule.marketing => 'Marketing' };
  String get title => '$label Analytics';
  String get tag => name;

  Color get accent => switch (this) { AnalyticsModule.sales => ZColors.sales, AnalyticsModule.hr => ZColors.hr, AnalyticsModule.marketing => ZColors.marketing };
  Color get badge => switch (this) { AnalyticsModule.sales => ZColors.salesBadge, AnalyticsModule.hr => ZColors.hrBadge, AnalyticsModule.marketing => ZColors.marketingBadge };
  Color soft(ZColors z) => switch (this) { AnalyticsModule.sales => z.salesSoft, AnalyticsModule.hr => z.hrSoft, AnalyticsModule.marketing => z.marketingSoft };

  IconData get icon => switch (this) {
        AnalyticsModule.sales => Icons.trending_up_rounded,
        AnalyticsModule.hr => Icons.groups_outlined,
        AnalyticsModule.marketing => Icons.campaign_outlined,
      };

  String get description => switch (this) {
        AnalyticsModule.sales => 'Revenue, orders, products, regions and sales trends.',
        AnalyticsModule.hr => 'Workforce, attendance, turnover, retention and hiring.',
        AnalyticsModule.marketing => 'Campaigns, channels, leads, conversions and returns.',
      };

  /// One-line summary used on the phone home screen.
  String get shortDescription => switch (this) {
        AnalyticsModule.sales => 'Revenue, orders, products',
        AnalyticsModule.hr => 'Headcount, turnover, attendance',
        AnalyticsModule.marketing => 'Leads, CTR, ROMI',
      };

  List<String> get kpiChips => switch (this) {
        AnalyticsModule.sales => ['Total Revenue', 'Total Orders', 'Avg Order Value', 'Sales Growth', 'Best-sellers', 'By Region'],
        AnalyticsModule.hr => ['Headcount', 'Turnover Rate', 'Absenteeism', 'Attendance', 'Retention', 'Recruitment'],
        AnalyticsModule.marketing => ['Total Leads', 'Reach', 'CTR', 'Conversion Rate', 'CPL / CAC', 'ROMI'],
      };

  List<ModuleField> get fields => switch (this) {
        AnalyticsModule.sales => const [
            ModuleField('orderId', 'Order ID', required: true, kind: FieldKind.id, synonyms: ['order id', 'orderid', 'order no', 'order number', 'invoice', 'invoice no', 'transaction id', 'so number']),
            ModuleField('orderDate', 'Order date', required: true, kind: FieldKind.date, synonyms: ['order date', 'orderdate', 'date', 'invoice date', 'transaction date', 'sale date']),
            ModuleField('amount', 'Sales amount', required: true, kind: FieldKind.numeric, synonyms: ['sales amount', 'total amount', 'revenue', 'sales', 'amount', 'total', 'net sales', 'line total', 'sales value']),
            ModuleField('product', 'Product', kind: FieldKind.category, synonyms: ['product', 'product name', 'item', 'item name', 'sku', 'product id']),
            ModuleField('quantity', 'Quantity', kind: FieldKind.numeric, synonyms: ['quantity', 'qty', 'units', 'units sold']),
            ModuleField('unitPrice', 'Unit price', kind: FieldKind.numeric, synonyms: ['unit price', 'price', 'unitprice', 'selling price']),
            ModuleField('category', 'Category', kind: FieldKind.category, synonyms: ['category', 'product category', 'segment', 'product line']),
            ModuleField('region', 'Region', kind: FieldKind.category, synonyms: ['region', 'city', 'area', 'territory', 'branch', 'governorate', 'state', 'location']),
            ModuleField('customer', 'Customer', kind: FieldKind.id, synonyms: ['customer', 'customer id', 'customer no', 'customer number', 'client', 'client id']),
          ],
        AnalyticsModule.hr => const [
            ModuleField('employeeId', 'Employee ID', required: true, kind: FieldKind.id, synonyms: ['employee id', 'employeeid', 'emp id', 'employee no', 'staff id', 'employee number']),
            ModuleField('department', 'Department', required: true, kind: FieldKind.category, synonyms: ['department', 'dept', 'division', 'team', 'business unit']),
            ModuleField('status', 'Employment status', kind: FieldKind.any, synonyms: ['status', 'employment status', 'attrition', 'left', 'active', 'terminated']),
            ModuleField('hireDate', 'Hire date', kind: FieldKind.date, synonyms: ['hire date', 'hiredate', 'join date', 'joining date', 'start date', 'date of joining']),
            ModuleField('absenceDays', 'Absence days', kind: FieldKind.numeric, synonyms: ['absence days', 'absent days', 'absences', 'days absent', 'sick days', 'absence']),
            ModuleField('scheduledDays', 'Scheduled days', kind: FieldKind.numeric, synonyms: ['scheduled days', 'working days', 'work days', 'scheduled']),
            ModuleField('performance', 'Performance score', kind: FieldKind.numeric, synonyms: ['performance', 'performance score', 'rating', 'appraisal', 'performance rating']),
            ModuleField('location', 'Location', kind: FieldKind.category, synonyms: ['location', 'office', 'site', 'city', 'branch']),
          ],
        AnalyticsModule.marketing => const [
            ModuleField('campaign', 'Campaign', required: true, kind: FieldKind.category, synonyms: ['campaign', 'campaign name', 'campaign id']),
            ModuleField('channel', 'Channel', required: true, kind: FieldKind.category, synonyms: ['channel', 'source', 'medium', 'platform', 'marketing channel']),
            ModuleField('leads', 'Leads', required: true, kind: FieldKind.numeric, synonyms: ['leads', 'lead count', 'signups', 'total leads']),
            ModuleField('impressions', 'Impressions', kind: FieldKind.numeric, synonyms: ['impressions', 'views', 'impr']),
            ModuleField('clicks', 'Clicks', kind: FieldKind.numeric, synonyms: ['clicks', 'link clicks']),
            ModuleField('reach', 'Reach', kind: FieldKind.numeric, synonyms: ['reach', 'people reached', 'audience']),
            ModuleField('conversions', 'Conversions', kind: FieldKind.numeric, synonyms: ['conversions', 'converted', 'customers', 'purchases']),
            ModuleField('spend', 'Spend', kind: FieldKind.numeric, synonyms: ['spend', 'cost', 'ad spend', 'amount spent', 'budget']),
            ModuleField('revenue', 'Revenue', kind: FieldKind.numeric, synonyms: ['revenue', 'return', 'sales value', 'income', 'sales']),
            ModuleField('newCustomers', 'New customers', kind: FieldKind.numeric, synonyms: ['new customers', 'newcustomers', 'acquired customers']),
            ModuleField('date', 'Date / week', kind: FieldKind.date, synonyms: ['date', 'week', 'period', 'day', 'month']),
          ],
      };

  List<KpiSpec> get kpis => switch (this) {
        AnalyticsModule.sales => const [
            KpiSpec('Total Revenue', ['amount'], 'Sales amount'),
            KpiSpec('Total Orders', ['orderId'], 'Order ID'),
            KpiSpec('Average Order Value', ['amount', 'orderId'], 'Revenue ÷ Orders'),
            KpiSpec('Sales Growth Rate', ['orderDate', 'amount'], 'Order date + Sales amount'),
            KpiSpec('Best / low-selling products', ['product'], 'Product + Quantity'),
            KpiSpec('Sales by Region', ['region', 'amount'], 'Region'),
            KpiSpec('Sales by Category', ['category', 'amount'], 'Category'),
            KpiSpec('Customer purchasing behavior', ['customer'], 'Customer'),
          ],
        AnalyticsModule.hr => const [
            KpiSpec('Total Employees', ['employeeId'], 'Employee ID'),
            KpiSpec('Turnover Rate', ['status'], 'Employment status'),
            KpiSpec('Retention Rate', ['status'], '1 − Turnover'),
            KpiSpec('Absenteeism Rate', ['absenceDays', 'scheduledDays'], 'Absence ÷ Scheduled days'),
            KpiSpec('Attendance Rate', ['absenceDays', 'scheduledDays'], '1 − Absenteeism'),
            KpiSpec('Recruitment Rate', ['hireDate'], 'Hire date'),
            KpiSpec('Headcount by department', ['department'], 'Department'),
            KpiSpec('Performance by department', ['department', 'performance'], 'Performance score'),
          ],
        AnalyticsModule.marketing => const [
            KpiSpec('Total Leads', ['leads'], 'Leads'),
            KpiSpec('Campaign Reach', ['reach'], 'Reach'),
            KpiSpec('Click-Through Rate', ['clicks', 'impressions'], 'Clicks ÷ Impressions'),
            KpiSpec('Conversion Rate', ['conversions', 'leads'], 'Conversions ÷ Leads'),
            KpiSpec('Cost Per Lead', ['spend', 'leads'], 'Spend ÷ Leads'),
            KpiSpec('ROMI', ['revenue', 'spend'], '(Revenue − Spend) ÷ Spend'),
            KpiSpec('Customer Acquisition Cost', ['spend', 'newCustomers'], 'Spend ÷ New customers'),
            KpiSpec('Leads by channel', ['channel', 'leads'], 'Channel'),
          ],
      };

  List<String> get copilotSuggestions => switch (this) {
        AnalyticsModule.sales => ['Summarize this dashboard', 'Which products are underperforming?', 'Explain Average Order Value', 'Which region sells the most?'],
        AnalyticsModule.hr => ['Summarize this dashboard', 'Which department has the most staff?', 'Explain the turnover rate', 'Where is absenteeism highest?'],
        AnalyticsModule.marketing => ['Summarize this dashboard', 'Which channel is cheapest per lead?', 'Explain ROMI', 'Which campaign performs best?'],
      };

  String get workflowHint => switch (this) {
        AnalyticsModule.sales => 'Sales fields we look for',
        AnalyticsModule.hr => 'HR fields we look for',
        AnalyticsModule.marketing => 'Marketing fields we look for',
      };
}

AnalyticsModule? moduleFromTag(String? tag) {
  if (tag == null) return null;
  for (final m in AnalyticsModule.values) {
    if (m.tag == tag.toLowerCase()) return m;
  }
  return null;
}

/// The backend has no "module" concept, so the module is stored as a tag
/// at the start of the dataset description: `[module:sales] …`.
final _moduleTagRe = RegExp(r'^\[module:(\w+)\]\s*');

AnalyticsModule? moduleFromDescription(String? description) {
  if (description == null) return null;
  final m = _moduleTagRe.firstMatch(description);
  return moduleFromTag(m?.group(1));
}

String describeWithModule(AnalyticsModule module, String? userText) =>
    '[module:${module.tag}]${(userText == null || userText.isEmpty) ? '' : ' $userText'}';

String stripModuleTag(String? description) => description == null ? '' : description.replaceFirst(_moduleTagRe, '');

// ─────────────── Automatic column matching ───────────────

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

enum MatchQuality { exact, synonym, partial, none }

class FieldMatch {
  FieldMatch(this.column, this.quality, [this.synonym]);
  final String? column;
  final MatchQuality quality;
  final String? synonym;
}

/// Suggests one dataset column per module field, each column used once.
Map<String, FieldMatch> suggestMapping(AnalyticsModule module, List<String> columns, {Map<String, String> types = const {}}) {
  final used = <String>{};
  final result = <String, FieldMatch>{};
  final normCols = {for (final c in columns) c: _norm(c)};

  bool typeOk(ModuleField f, String col) {
    final t = (types[col] ?? '').toLowerCase();
    if (t.isEmpty) return true;
    if (f.kind == FieldKind.numeric) return t == 'numeric';
    return true;
  }

  // Pass 1: exact / synonym, pass 2: partial (contains).
  for (final pass in [1, 2]) {
    for (final f in module.fields) {
      if (result.containsKey(f.key)) continue;
      final targets = [f.label, ...f.synonyms];
      for (final syn in targets) {
        final ns = _norm(syn);
        String? hit;
        for (final c in columns) {
          if (used.contains(c) || !typeOk(f, c)) continue;
          final nc = normCols[c]!;
          if (pass == 1 && nc == ns) {
            hit = c;
            break;
          }
          if (pass == 2 && ns.length >= 3 && (nc.contains(ns) || (nc.length >= 4 && ns.contains(nc)))) {
            hit = c;
            break;
          }
        }
        if (hit != null) {
          used.add(hit);
          final q = pass == 2 ? MatchQuality.partial : (_norm(f.label) == ns ? MatchQuality.exact : MatchQuality.synonym);
          result[f.key] = FieldMatch(hit, q, syn);
          break;
        }
      }
    }
  }
  for (final f in module.fields) {
    result.putIfAbsent(f.key, () => FieldMatch(null, MatchQuality.none));
  }
  return result;
}
