// Observability, Prometheus Infrastructure Monitoring & Langfuse ML Execution Report models.

DateTime? _obsDate(dynamic v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();
int? _obsInt(dynamic v) => v == null ? null : (v is num ? v.toInt() : int.tryParse(v.toString()));
double? _obsDbl(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse(v.toString()));
Map<String, dynamic> _obsMap(dynamic v) => v is Map ? v.map((k, e) => MapEntry(k.toString(), e)) : <String, dynamic>{};

class MetricPoint {
  const MetricPoint({required this.timestampUnix, required this.value});
  final int timestampUnix;
  final double value;

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(timestampUnix * 1000, isUtc: true).toLocal();

  factory MetricPoint.fromJson(Map<String, dynamic> j) => MetricPoint(
        timestampUnix: _obsInt(j['timestampUnix']) ?? 0,
        value: _obsDbl(j['value']) ?? 0.0,
      );
}

class MetricSeries {
  const MetricSeries({required this.name, required this.labels, required this.points});
  final String name;
  final Map<String, String> labels;
  final List<MetricPoint> points;

  factory MetricSeries.fromJson(Map<String, dynamic> j) => MetricSeries(
        name: j['name']?.toString() ?? 'series',
        labels: _obsMap(j['labels']).map((k, v) => MapEntry(k, v?.toString() ?? '')),
        points: (j['points'] as List? ?? []).map((e) => MetricPoint.fromJson(_obsMap(e))).toList(),
      );
}

class InfrastructureKpi {
  const InfrastructureKpi({
    required this.id,
    required this.label,
    required this.available,
    this.value,
    required this.unit,
    required this.formattedValue,
    required this.status,
    this.thresholdNote,
    this.sparkline = const [],
    this.unavailableReason,
  });

  final String id;
  final String label;
  final bool available;
  final double? value;
  final String unit;
  final String formattedValue;
  final String status; // healthy | warning | critical | unavailable
  final String? thresholdNote;
  final List<MetricPoint> sparkline;
  final String? unavailableReason;

  factory InfrastructureKpi.fromJson(Map<String, dynamic> j) => InfrastructureKpi(
        id: j['id']?.toString() ?? '',
        label: j['label']?.toString() ?? '',
        available: j['available'] == true,
        value: _obsDbl(j['value']),
        unit: j['unit']?.toString() ?? '',
        formattedValue: j['formattedValue']?.toString() ?? 'Unavailable',
        status: j['status']?.toString() ?? 'unavailable',
        thresholdNote: j['thresholdNote']?.toString(),
        sparkline: (j['sparkline'] as List? ?? []).map((e) => MetricPoint.fromJson(_obsMap(e))).toList(),
        unavailableReason: j['unavailableReason']?.toString(),
      );
}

class InfrastructureSection {
  const InfrastructureSection({
    required this.id,
    required this.title,
    required this.available,
    this.unavailableReason,
    this.summary = const {},
    this.series = const [],
  });

  final String id;
  final String title;
  final bool available;
  final String? unavailableReason;
  final Map<String, dynamic> summary;
  final List<MetricSeries> series;

  factory InfrastructureSection.fromJson(Map<String, dynamic> j) => InfrastructureSection(
        id: j['id']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        available: j['available'] == true,
        unavailableReason: j['unavailableReason']?.toString(),
        summary: _obsMap(j['summary']),
        series: (j['series'] as List? ?? []).map((e) => MetricSeries.fromJson(_obsMap(e))).toList(),
      );
}

class PrometheusTargetHealth {
  const PrometheusTargetHealth({
    required this.job,
    required this.instance,
    required this.health,
    required this.scrapeUrl,
    this.lastScrapeUtc,
    required this.lastScrapeDurationSeconds,
    this.lastError,
    required this.scrapeInterval,
  });

  final String job;
  final String instance;
  final String health;
  final String scrapeUrl;
  final DateTime? lastScrapeUtc;
  final double lastScrapeDurationSeconds;
  final String? lastError;
  final String scrapeInterval;

  bool get isUp => health.toLowerCase() == 'up';

  factory PrometheusTargetHealth.fromJson(Map<String, dynamic> j) => PrometheusTargetHealth(
        job: j['job']?.toString() ?? 'unknown',
        instance: j['instance']?.toString() ?? 'unknown',
        health: j['health']?.toString() ?? 'unknown',
        scrapeUrl: j['scrapeUrl']?.toString() ?? '',
        lastScrapeUtc: _obsDate(j['lastScrapeUtc']),
        lastScrapeDurationSeconds: _obsDbl(j['lastScrapeDurationSeconds']) ?? 0.0,
        lastError: j['lastError']?.toString(),
        scrapeInterval: j['scrapeInterval']?.toString() ?? '15s',
      );
}

class PrometheusTargetSummary {
  const PrometheusTargetSummary({
    required this.prometheusServerAvailable,
    required this.totalTargets,
    required this.healthyTargets,
    required this.unhealthyTargets,
    this.targets = const [],
  });

  final bool prometheusServerAvailable;
  final int totalTargets;
  final int healthyTargets;
  final int unhealthyTargets;
  final List<PrometheusTargetHealth> targets;

  factory PrometheusTargetSummary.fromJson(Map<String, dynamic> j) => PrometheusTargetSummary(
        prometheusServerAvailable: j['prometheusServerAvailable'] == true,
        totalTargets: _obsInt(j['totalTargets']) ?? 0,
        healthyTargets: _obsInt(j['healthyTargets']) ?? 0,
        unhealthyTargets: _obsInt(j['unhealthyTargets']) ?? 0,
        targets: (j['targets'] as List? ?? []).map((e) => PrometheusTargetHealth.fromJson(_obsMap(e))).toList(),
      );
}

class PrometheusAlertItem {
  const PrometheusAlertItem({
    required this.name,
    required this.severity,
    required this.state,
    required this.service,
    this.activeAtUtc,
    this.durationSeconds,
    required this.description,
  });

  final String name;
  final String severity;
  final String state;
  final String service;
  final DateTime? activeAtUtc;
  final int? durationSeconds;
  final String description;

  factory PrometheusAlertItem.fromJson(Map<String, dynamic> j) => PrometheusAlertItem(
        name: j['name']?.toString() ?? 'Alert',
        severity: j['severity']?.toString() ?? 'warning',
        state: j['state']?.toString() ?? 'firing',
        service: j['service']?.toString() ?? 'platform',
        activeAtUtc: _obsDate(j['activeAtUtc']),
        durationSeconds: _obsInt(j['durationSeconds']),
        description: j['description']?.toString() ?? '',
      );
}

class AlertsSummary {
  const AlertsSummary({
    required this.alertingConfigured,
    required this.alertRulesCount,
    required this.activeAlertsCount,
    this.notice,
    this.alerts = const [],
  });

  final bool alertingConfigured;
  final int alertRulesCount;
  final int activeAlertsCount;
  final String? notice;
  final List<PrometheusAlertItem> alerts;

  factory AlertsSummary.fromJson(Map<String, dynamic> j) => AlertsSummary(
        alertingConfigured: j['alertingConfigured'] == true,
        alertRulesCount: _obsInt(j['alertRulesCount']) ?? 0,
        activeAlertsCount: _obsInt(j['activeAlertsCount']) ?? 0,
        notice: j['notice']?.toString(),
        alerts: (j['alerts'] as List? ?? []).map((e) => PrometheusAlertItem.fromJson(_obsMap(e))).toList(),
      );
}

class InfrastructureMonitoringData {
  const InfrastructureMonitoringData({
    required this.range,
    this.lastUpdatedUtc,
    required this.prometheusAvailable,
    required this.prometheusStatus,
    this.errorMessage,
    required this.queryDurationMs,
    this.kpis = const [],
    required this.cpu,
    required this.memory,
    required this.storage,
    required this.network,
    required this.applicationAndContainers,
    required this.targetHealth,
    required this.alerts,
  });

  final String range;
  final DateTime? lastUpdatedUtc;
  final bool prometheusAvailable;
  final String prometheusStatus; // connected | unavailable | timeout
  final String? errorMessage;
  final int queryDurationMs;
  final List<InfrastructureKpi> kpis;
  final InfrastructureSection cpu;
  final InfrastructureSection memory;
  final InfrastructureSection storage;
  final InfrastructureSection network;
  final InfrastructureSection applicationAndContainers;
  final PrometheusTargetSummary targetHealth;
  final AlertsSummary alerts;

  factory InfrastructureMonitoringData.fromJson(Map<String, dynamic> j) => InfrastructureMonitoringData(
        range: j['range']?.toString() ?? '15m',
        lastUpdatedUtc: _obsDate(j['lastUpdatedUtc']),
        prometheusAvailable: j['prometheusAvailable'] == true,
        prometheusStatus: j['prometheusStatus']?.toString() ?? 'unavailable',
        errorMessage: j['errorMessage']?.toString(),
        queryDurationMs: _obsInt(j['queryDurationMs']) ?? 0,
        kpis: (j['kpis'] as List? ?? []).map((e) => InfrastructureKpi.fromJson(_obsMap(e))).toList(),
        cpu: InfrastructureSection.fromJson(_obsMap(j['cpu'])),
        memory: InfrastructureSection.fromJson(_obsMap(j['memory'])),
        storage: InfrastructureSection.fromJson(_obsMap(j['storage'])),
        network: InfrastructureSection.fromJson(_obsMap(j['network'])),
        applicationAndContainers: InfrastructureSection.fromJson(_obsMap(j['applicationAndContainers'])),
        targetHealth: PrometheusTargetSummary.fromJson(_obsMap(j['targetHealth'])),
        alerts: AlertsSummary.fromJson(_obsMap(j['alerts'])),
      );
}

class ServiceHealthItem {
  const ServiceHealthItem({
    required this.id,
    required this.name,
    required this.category,
    required this.status,
    required this.summary,
    this.latencyMs,
    this.errorRatePct,
    this.totalExecutions24h,
    this.failedExecutions24h,
    this.details = const {},
  });

  final String id;
  final String name;
  final String category;
  final String status; // healthy | degraded | unavailable | not_configured
  final String summary;
  final double? latencyMs;
  final double? errorRatePct;
  final int? totalExecutions24h;
  final int? failedExecutions24h;
  final Map<String, dynamic> details;

  factory ServiceHealthItem.fromJson(Map<String, dynamic> j) => ServiceHealthItem(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        category: j['category']?.toString() ?? '',
        status: j['status']?.toString() ?? 'unavailable',
        summary: j['summary']?.toString() ?? '',
        latencyMs: _obsDbl(j['latencyMs']),
        errorRatePct: _obsDbl(j['errorRatePct']),
        totalExecutions24h: _obsInt(j['totalExecutions24h']),
        failedExecutions24h: _obsInt(j['failedExecutions24h']),
        details: _obsMap(j['details']),
      );
}

class ServiceHealthData {
  const ServiceHealthData({this.checkedAtUtc, required this.overallStatus, this.services = const []});
  final DateTime? checkedAtUtc;
  final String overallStatus;
  final List<ServiceHealthItem> services;

  factory ServiceHealthData.fromJson(Map<String, dynamic> j) => ServiceHealthData(
        checkedAtUtc: _obsDate(j['checkedAtUtc']),
        overallStatus: j['overallStatus']?.toString() ?? 'degraded',
        services: (j['services'] as List? ?? []).map((e) => ServiceHealthItem.fromJson(_obsMap(e))).toList(),
      );
}

class RecentExecutionSummary {
  const RecentExecutionSummary({
    required this.executionId,
    required this.serviceType,
    required this.name,
    required this.status,
    this.langfuseTraceId,
    this.startedAt,
    this.completedAt,
    this.durationMs,
    this.errorMessage,
  });

  final String executionId;
  final String serviceType;
  final String name;
  final String status;
  final String? langfuseTraceId;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final int? durationMs;
  final String? errorMessage;

  factory RecentExecutionSummary.fromJson(Map<String, dynamic> j) => RecentExecutionSummary(
        executionId: j['executionId']?.toString() ?? '',
        serviceType: j['serviceType']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        status: j['status']?.toString() ?? '',
        langfuseTraceId: j['langfuseTraceId']?.toString(),
        startedAt: _obsDate(j['startedAt']),
        completedAt: _obsDate(j['completedAt']),
        durationMs: _obsInt(j['durationMs']),
        errorMessage: j['errorMessage']?.toString(),
      );
}

class MlExecutionReportSummary {
  const MlExecutionReportSummary({
    required this.id,
    required this.reportName,
    required this.serviceType,
    required this.executionId,
    required this.executionStatus,
    this.langfuseTraceId,
    this.langfuseSessionId,
    this.langfuseTraceStatus,
    required this.status,
    this.generatedAt,
    this.availableFormats = const ['pdf'],
    this.durationMs,
    this.datasetId,
    this.errorMessage,
    this.createdAt,
  });

  final String id;
  final String reportName;
  final String serviceType;
  final String executionId;
  final String executionStatus;
  final String? langfuseTraceId;
  final String? langfuseSessionId;
  final String? langfuseTraceStatus;
  final String status; // Pending | Generating | Ready | Failed
  final DateTime? generatedAt;
  final List<String> availableFormats;
  final int? durationMs;
  final String? datasetId;
  final String? errorMessage;
  final DateTime? createdAt;

  bool get isReady => status == 'Ready';
  bool get isGenerating => status == 'Generating' || status == 'Pending';
  bool get isFailed => status == 'Failed';

  factory MlExecutionReportSummary.fromJson(Map<String, dynamic> j) => MlExecutionReportSummary(
        id: j['id']?.toString() ?? '',
        reportName: j['reportName']?.toString() ?? 'Execution Report',
        serviceType: j['serviceType']?.toString() ?? 'AutoML',
        executionId: j['executionId']?.toString() ?? '',
        executionStatus: j['executionStatus']?.toString() ?? 'Completed',
        langfuseTraceId: j['langfuseTraceId']?.toString(),
        langfuseSessionId: j['langfuseSessionId']?.toString(),
        langfuseTraceStatus: j['langfuseTraceStatus']?.toString(),
        status: j['status']?.toString() ?? 'Pending',
        generatedAt: _obsDate(j['generatedAt']),
        availableFormats: (j['availableFormats'] as List? ?? const ['pdf']).map((e) => e.toString()).toList(),
        durationMs: _obsInt(j['durationMs']),
        datasetId: j['datasetId']?.toString(),
        errorMessage: j['errorMessage']?.toString(),
        createdAt: _obsDate(j['createdAt']),
      );
}

class MlExecutionReportPreview {
  const MlExecutionReportPreview({
    required this.id,
    required this.reportName,
    required this.serviceType,
    required this.executionId,
    required this.executionStatus,
    required this.status,
    this.langfuseTraceId,
    this.langfuseSessionId,
    this.langfuseTraceStatus,
    this.generatedAt,
    this.availableFormats = const ['pdf'],
    this.errorMessage,
    this.structuredReport,
    this.markdownPreview,
  });

  final String id;
  final String reportName;
  final String serviceType;
  final String executionId;
  final String executionStatus;
  final String status;
  final String? langfuseTraceId;
  final String? langfuseSessionId;
  final String? langfuseTraceStatus;
  final DateTime? generatedAt;
  final List<String> availableFormats;
  final String? errorMessage;
  final Map<String, dynamic>? structuredReport;
  final String? markdownPreview;

  factory MlExecutionReportPreview.fromJson(Map<String, dynamic> j) => MlExecutionReportPreview(
        id: j['id']?.toString() ?? '',
        reportName: j['reportName']?.toString() ?? '',
        serviceType: j['serviceType']?.toString() ?? '',
        executionId: j['executionId']?.toString() ?? '',
        executionStatus: j['executionStatus']?.toString() ?? '',
        status: j['status']?.toString() ?? '',
        langfuseTraceId: j['langfuseTraceId']?.toString(),
        langfuseSessionId: j['langfuseSessionId']?.toString(),
        langfuseTraceStatus: j['langfuseTraceStatus']?.toString(),
        generatedAt: _obsDate(j['generatedAt']),
        availableFormats: (j['availableFormats'] as List? ?? const ['pdf']).map((e) => e.toString()).toList(),
        errorMessage: j['errorMessage']?.toString(),
        structuredReport: j['structuredReport'] is Map ? _obsMap(j['structuredReport']) : null,
        markdownPreview: j['markdownPreview']?.toString(),
      );
}

class ObservabilityOverviewData {
  const ObservabilityOverviewData({
    this.checkedAtUtc,
    required this.overallInfrastructureStatus,
    required this.prometheusHealthy,
    required this.healthyTargets,
    required this.totalTargets,
    required this.activeAlertsCount,
    required this.alertingConfigured,
    this.services = const [],
    this.recentExecutions = const [],
    this.failedExecutions = const [],
    this.recentReports = const [],
    this.activeAlerts = const [],
  });

  final DateTime? checkedAtUtc;
  final String overallInfrastructureStatus;
  final bool prometheusHealthy;
  final int healthyTargets;
  final int totalTargets;
  final int activeAlertsCount;
  final bool alertingConfigured;
  final List<ServiceHealthItem> services;
  final List<RecentExecutionSummary> recentExecutions;
  final List<RecentExecutionSummary> failedExecutions;
  final List<MlExecutionReportSummary> recentReports;
  final List<PrometheusAlertItem> activeAlerts;

  factory ObservabilityOverviewData.fromJson(Map<String, dynamic> j) => ObservabilityOverviewData(
        checkedAtUtc: _obsDate(j['checkedAtUtc']),
        overallInfrastructureStatus: j['overallInfrastructureStatus']?.toString() ?? 'degraded',
        prometheusHealthy: j['prometheusHealthy'] == true,
        healthyTargets: _obsInt(j['healthyTargets']) ?? 0,
        totalTargets: _obsInt(j['totalTargets']) ?? 0,
        activeAlertsCount: _obsInt(j['activeAlertsCount']) ?? 0,
        alertingConfigured: j['alertingConfigured'] == true,
        services: (j['services'] as List? ?? []).map((e) => ServiceHealthItem.fromJson(_obsMap(e))).toList(),
        recentExecutions: (j['recentExecutions'] as List? ?? []).map((e) => RecentExecutionSummary.fromJson(_obsMap(e))).toList(),
        failedExecutions: (j['failedExecutions'] as List? ?? []).map((e) => RecentExecutionSummary.fromJson(_obsMap(e))).toList(),
        recentReports: (j['recentReports'] as List? ?? []).map((e) => MlExecutionReportSummary.fromJson(_obsMap(e))).toList(),
        activeAlerts: (j['activeAlerts'] as List? ?? []).map((e) => PrometheusAlertItem.fromJson(_obsMap(e))).toList(),
      );
}
