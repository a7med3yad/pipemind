import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../models/models.dart';

class ForecastDialog extends StatefulWidget {
  const ForecastDialog({super.key, required this.api, required this.datasetId});

  final ZAnalystApi api;
  final String datasetId;

  @override
  State<ForecastDialog> createState() => _ForecastDialogState();
}

class _ForecastDialogState extends State<ForecastDialog> {
  late final Future<DatasetProfile> _profile;
  String? _dateColumn;
  String? _targetColumn;
  int _horizon = 6;
  String _aggregation = 'sum';
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _result;

  @override
  void initState() {
    super.initState();
    _profile = widget.api.getProfile(widget.datasetId);
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final result = await widget.api.forecast(
        widget.datasetId,
        dateColumn: _dateColumn!,
        targetColumn: _targetColumn!,
        horizonMonths: _horizon,
        aggregation: _aggregation,
      );
      if (mounted) setState(() => _result = result);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _input<T>(
    String label,
    T? value,
    List<T> choices,
    ValueChanged<T?> changed,
  ) =>
      DropdownButtonFormField<T>(
        isExpanded: true,
        initialValue: value,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final item in choices)
            DropdownMenuItem(value: item, child: Text(item.toString())),
        ],
        onChanged: _busy ? null : (next) => setState(() {
          changed(next);
          _result = null;
          _error = null;
        }),
      );

  Widget _forecastTable(Map<String, dynamic> result) {
    final model = result['selected_model'];
    final rows = (result['forecast'] as List).cast<Map<String, dynamic>>();
    final scores = (result['backtest'] as List).cast<Map<String, dynamic>>();
    final patterns = (result['patterns'] as List).cast<Map<String, dynamic>>();
    final terminalScores = scores.where((row) => row['lead_months'] == _horizon);
    String format(dynamic value) => value is num ? value.toStringAsFixed(2) : 'Unavailable';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Selected model: $model'),
        const Text('90% nominal prediction intervals'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Month')),
              DataColumn(label: Text('Forecast'), numeric: true),
              DataColumn(label: Text('Lower'), numeric: true),
              DataColumn(label: Text('Upper'), numeric: true),
            ],
            rows: [
              for (final row in rows)
                DataRow(cells: [
                  DataCell(Text(row['month'].toString())),
                  for (final key in ['value', 'lower', 'upper'])
                    DataCell(Text(format(row[key]))),
                ]),
            ],
          ),
        ),
        Text('Held-out results at month $_horizon'),
        for (final row in terminalScores)
          Text("${row['model']}: MAE ${format(row['mae'])}, "
              "coverage ${row['covered']}/${row['origins']}"),
        const SizedBox(height: 12),
        const Text('Exploratory patterns in historical data'),
        if (patterns.isEmpty) const Text('No trend, annual cycle, or level shift met the evidence threshold.'),
        for (final pattern in patterns)
          Text(switch (pattern['kind']) {
            'linear_trend' => "Trend: ${format(pattern['effect'])} per month",
            'annual_seasonality' => "Annual cycle amplitude: ${format(pattern['effect'])}",
            _ => "Level shift in ${pattern['month']}: ${format(pattern['effect'])}",
          }),
        for (final warning in (result['warnings'] as List)) Text(warning.toString()),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Monthly forecast'),
        content: SizedBox(
          width: 540,
          child: FutureBuilder<DatasetProfile>(
            future: _profile,
            builder: (context, snapshot) {
              if (snapshot.hasError) return const Text('The dataset profile could not be loaded.');
              final profile = snapshot.data;
              if (profile == null) return const LinearProgressIndicator();
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Use complete monthly history and ISO dates such as 2024-01-31.'),
                    _input('Date column', _dateColumn, [
                      for (final col in profile.columns) col.name,
                    ], (value) => _dateColumn = value),
                    _input('Target column', _targetColumn, [
                      for (final col in profile.columns.where((col) => col.isNumeric)) col.name,
                    ], (value) => _targetColumn = value),
                    _input('Forecast months', _horizon, [1, 3, 5, 6, 9, 12, 18],
                        (value) => _horizon = value ?? _horizon),
                    _input('Monthly aggregation', _aggregation, ['sum', 'mean'],
                        (value) => _aggregation = value ?? _aggregation),
                    if (_busy) const LinearProgressIndicator(),
                    if (_error case final error?) Text(error),
                    if (_result case final result?) _forecastTable(result),
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          FilledButton(
            onPressed: _busy || _dateColumn == null || _targetColumn == null ||
                    _dateColumn == _targetColumn
                ? null
                : _run,
            child: const Text('Run forecast'),
          ),
        ],
      );
}
