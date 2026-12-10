import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/modules.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';

const _maxUploadBytes = 25 * 1024 * 1024; // Storage:MaxUploadBytes default on the API
const _allowed = {'csv', 'xlsx', 'xls'};

class _PickedFile {
  _PickedFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;

  /// Real size of a dropped file that was too big to read.
  int? _tooBig;

  int get size => _tooBig ?? bytes.length;

  String get ext => name.contains('.') ? name.split('.').last.toLowerCase() : '';

  String? get problem {
    if (!_allowed.contains(ext)) return 'Unsupported file type. Export the data as CSV or XLSX and try again.';
    if (size == 0) return 'The file is empty.';
    if (size > _maxUploadBytes) return 'File exceeds the ${_maxUploadBytes ~/ (1024 * 1024)} MB limit.';
    return null;
  }
}

class UploadScreen extends StatefulWidget {
  const UploadScreen({super.key});

  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<UploadScreen> {
  final List<_PickedFile> _files = [];
  bool _dragging = false;
  bool _uploading = false;
  String? _error;

  _PickedFile? get _valid => _files.where((f) => f.problem == null).firstOrNull;

  void _add(Iterable<_PickedFile> items) {
    setState(() {
      _error = null;
      for (final i in items) {
        _files.removeWhere((x) => x.name == i.name);
        _files.add(i);
      }
    });
  }

  Future<void> _addDropped(List<DropItem> items) async {
    final picked = <_PickedFile>[];
    for (final f in items) {
      // Large files are rejected by size before reading them all into memory.
      final length = await f.length();
      picked.add(length > _maxUploadBytes ? (_PickedFile(f.name, Uint8List(0)).._tooBig = length) : _PickedFile(f.name, await f.readAsBytes()));
    }
    if (mounted) _add(picked);
  }

  Future<void> _browse() async {
    final r = await FilePicker.pickFiles(
      dialogTitle: 'Choose a CSV or Excel file',
      type: FileType.custom,
      allowedExtensions: const ['csv', 'xlsx', 'xls'],
      allowMultiple: true,
      withData: true,
      lockParentWindow: true,
    );
    if (r == null) return;
    _add(r.files.where((f) => f.bytes != null).map((f) => _PickedFile(f.name, f.bytes!)));
  }

  Future<void> _upload() async {
    final s = context.read<AppState>();
    final f = _valid;
    if (f == null) return;
    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      final name = f.name.contains('.') ? f.name.substring(0, f.name.lastIndexOf('.')) : f.name;
      final d = await s.api.uploadDataset(bytes: f.bytes, fileName: f.name, name: name, description: describeWithModule(s.module, null));
      s.selectDataset(d);
      if (!mounted) return;
      if (d.status == 'Failed') {
        toast(context, d.errorMessage ?? 'The file was uploaded but profiling failed.', error: true);
      }
      s.go(AppRoute.profile);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = s.module;
    return AppShell(
      breadcrumb: '${m.title} / New analysis',
      title: 'Upload your dataset',
      below: const WorkflowStepper(current: 2),
      mobile: MobileChrome(
        title: 'New analysis',
        leading: MobileLeading.close,
        onLeading: () => s.go(AppRoute.home),
        step: 1,
        stepLabel: 'Choose module & file',
        body: _mobileBody(context, s, m),
        bottomBar: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_uploading) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Uploading and profiling…', textAlign: TextAlign.center, style: TextStyle(color: context.z.textMuted, fontSize: 13))),
          MobileButton(label: 'Check data quality', loading: _uploading, onPressed: _valid == null ? null : _upload),
        ]),
      ),
      child: PageBody(children: [
        LayoutBuilder(builder: (context, c) {
          final main = _main(context, s, m);
          final aside = _aside(context, m);
          if (c.maxWidth < 900) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [main, const SizedBox(height: 20), aside]);
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 2, child: main), const SizedBox(width: 24), SizedBox(width: 340, child: aside)]);
        }),
      ]),
    );
  }

  Widget _main(BuildContext context, AppState s, AnalyticsModule m) {
    final z = context.z;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ZCard(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: m.soft(z), borderRadius: BorderRadius.circular(10)),
            child: Icon(m.icon, color: m.accent, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Selected module', style: TextStyle(color: z.textMuted, fontSize: 12)),
              Text(m.title, style: TextStyle(color: z.text, fontSize: 15, fontWeight: FontWeight.w600)),
            ]),
          ),
          PopupMenuButton<AnalyticsModule>(
            tooltip: 'Change module',
            onSelected: s.setModule,
            itemBuilder: (_) => [for (final x in AnalyticsModule.values) PopupMenuItem(value: x, child: Text(x.title, style: TextStyle(color: z.text)))],
            child: Padding(padding: const EdgeInsets.all(6), child: Text('Change module', style: TextStyle(color: z.link, fontSize: 13, fontWeight: FontWeight.w600))),
          ),
        ]),
      ),
      const SizedBox(height: 20),
      DropTarget(
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: (d) {
          setState(() => _dragging = false);
          _addDropped(d.files);
        },
        child: InkWell(
          onTap: _browse,
          borderRadius: BorderRadius.circular(16),
          child: CustomPaint(
            painter: _DashedBorder(color: _dragging ? z.brand : z.inputBorder),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 24),
              decoration: BoxDecoration(color: _dragging ? z.brandSoft : z.surface, borderRadius: BorderRadius.circular(16)),
              child: Column(children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.upload_file_rounded, color: z.link, size: 28),
                ),
                const SizedBox(height: 14),
                Text('Drag & drop your file here', style: heading(20, color: z.text)),
                const SizedBox(height: 6),
                Text('CSV or Excel (.xlsx) · one sheet per analysis', style: TextStyle(color: z.textMuted, fontSize: 14)),
                const SizedBox(height: 16),
                ZButton(label: 'Browse files', style: ZButtonStyle.outline, onPressed: _browse),
              ]),
            ),
          ),
        ),
      ),
      if (_files.isNotEmpty) ...[
        const SizedBox(height: 20),
        ZCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SectionHeader('Files', size: 16),
            const SizedBox(height: 12),
            for (final f in _files) _fileRow(context, f),
          ]),
        ),
      ],
      if (_error != null) ...[const SizedBox(height: 16), ErrorBanner(_error!)],
      const SizedBox(height: 24),
      Row(children: [
        ZButton(label: 'Back', style: ZButtonStyle.secondary, onPressed: () => s.go(AppRoute.home)),
        const Spacer(),
        if (_uploading) Padding(padding: const EdgeInsets.only(right: 14), child: Text('Uploading and profiling…', style: TextStyle(color: z.textMuted, fontSize: 13))),
        ZButton(label: 'Profile dataset →', loading: _uploading, onPressed: _valid == null ? null : _upload),
      ]),
    ]);
  }

  /// Phone layout (design: MobileUpload).
  Widget _mobileBody(BuildContext context, AppState s, AnalyticsModule m) {
    final z = context.z;
    Widget label(String t) => Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t, style: TextStyle(color: z.textMuted, fontSize: 14, fontWeight: FontWeight.w600)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      label('Module'),
      MobileSegmented<AnalyticsModule>(items: AnalyticsModule.values, selected: m, label: (x) => x.label, onSelect: s.setModule),
      const SizedBox(height: 16),
      label('Pick a CSV or Excel file'),
      MobileCard(
        onTap: _uploading ? null : _browse,
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 14),
        child: Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: z.outlineBg, borderRadius: BorderRadius.circular(12)),
            child: Icon(Icons.folder_open_rounded, color: z.link, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Browse files', style: TextStyle(color: z.text, fontSize: 15, fontWeight: FontWeight.w600)),
              Text('CSV or Excel (.xlsx) · up to 25 MB', style: TextStyle(color: z.textMuted, fontSize: 12.5)),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: z.textFaint),
        ]),
      ),
      for (final f in _files) ...[const SizedBox(height: 12), _mobileFileCard(context, f)],
      if (_error != null) ...[const SizedBox(height: 12), ErrorBanner(_error!)],
      const SizedBox(height: 16),
      Container(
        decoration: BoxDecoration(color: z.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: z.border)),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            title: Text('What makes a good file?', style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
            iconColor: z.textMuted,
            collapsedIconColor: z.textMuted,
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final t in [
                'One header row with column names',
                'One record per row',
                '${m.fields.where((f) => f.required).map((f) => f.label).join(', ')} for core KPIs',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('•  $t', style: TextStyle(color: z.textSecondary, fontSize: 13, height: 1.45)),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      const ZButton(label: 'Try a sample dataset', style: ZButtonStyle.outline, height: 48, expand: true, onPressed: null, tooltip: 'Sample datasets aren’t provided by the PipeMind API yet.'),
    ]);
  }

  Widget _mobileFileCard(BuildContext context, _PickedFile f) {
    final z = context.z;
    final problem = f.problem;
    final uploading = _uploading && identical(f, _valid);
    final badge = Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: problem == null ? z.successBg : z.errorBg, borderRadius: BorderRadius.circular(10)),
      child: Text(f.ext.toUpperCase(), style: TextStyle(color: problem == null ? z.successFg : z.errorFg, fontSize: 10, fontWeight: FontWeight.w700)),
    );
    return MobileCard(
      color: problem == null ? null : z.errorBg,
      borderColor: problem == null ? null : z.errorFg.withValues(alpha: 0.4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          badge,
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                problem ?? '${f.ext == 'csv' ? 'CSV' : 'Excel · first sheet'} · ${fmtBytes(f.size)}',
                style: TextStyle(color: problem == null ? z.textMuted : z.errorFg, fontSize: 12.5, height: 1.4),
              ),
            ]),
          ),
          if (problem == null)
            Padding(
              padding: const EdgeInsets.only(top: 10, left: 6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.check_rounded, size: 15, color: z.successFg),
                const SizedBox(width: 2),
                Text('Valid', style: TextStyle(color: z.successFg, fontSize: 12, fontWeight: FontWeight.w700)),
              ]),
            ),
          IconButton(
            tooltip: 'Remove',
            onPressed: _uploading ? null : () => setState(() => _files.remove(f)),
            icon: Icon(Icons.close_rounded, size: 18, color: z.textMuted),
          ),
        ]),
        if (problem == null) ...[
          const SizedBox(height: 10),
          uploading ? const LinearProgressIndicator(minHeight: 4) : Container(height: 4, decoration: BoxDecoration(color: z.successFg, borderRadius: BorderRadius.circular(2))),
        ],
      ]),
    );
  }

  Widget _fileRow(BuildContext context, _PickedFile f) {
    final z = context.z;
    final problem = f.problem;
    final isUploading = _uploading && identical(f, _valid);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: problem == null ? z.border : z.errorFg.withValues(alpha: 0.35))),
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: problem == null ? z.successBg : z.errorBg, borderRadius: BorderRadius.circular(10)),
          child: Text(f.ext.toUpperCase(), style: TextStyle(color: problem == null ? z.successFg : z.errorFg, fontSize: 11, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(f.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(
              problem ?? '${f.ext == 'csv' ? 'CSV' : 'Excel · first sheet is analyzed'} · ${fmtBytes(f.size)}',
              style: TextStyle(color: problem == null ? z.textMuted : z.errorFg, fontSize: 13),
            ),
            if (isUploading) ...[const SizedBox(height: 8), const LinearProgressIndicator(minHeight: 4)],
          ]),
        ),
        const SizedBox(width: 12),
        if (problem == null) const Pill('Valid file', tone: Tone.success, icon: '✓'),
        const SizedBox(width: 8),
        ZButton(label: 'Remove', style: ZButtonStyle.ghost, height: 36, onPressed: _uploading ? null : () => setState(() => _files.remove(f))),
      ]),
    );
  }

  Widget _aside(BuildContext context, AnalyticsModule m) {
    final z = context.z;
    Widget bullet(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.check_circle_outline_rounded, size: 16, color: z.successFg)),
            const SizedBox(width: 10),
            Expanded(child: Text(t, style: TextStyle(color: z.textSecondary, fontSize: 14, height: 1.45))),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ZCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHeader('What works best', size: 16),
          const SizedBox(height: 14),
          bullet('One header row with column names'),
          bullet('One record per row (e.g. one order line)'),
          bullet('A date column to unlock trends & growth'),
          bullet('Exports from ERP, HR or marketing tools are fine — no live connection needed'),
        ]),
      ),
      const SizedBox(height: 16),
      ZCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader(m.workflowHint, size: 16),
          const SizedBox(height: 14),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final f in m.fields) Tag(f.required ? '${f.label} *' : f.label)]),
          const SizedBox(height: 12),
          Text('* Required for core KPIs. Missing optional fields simply mark those KPIs unavailable.', style: TextStyle(color: z.textMuted, fontSize: 12.5, height: 1.45)),
        ]),
      ),
    ]);
  }
}

class _DashedBorder extends CustomPainter {
  _DashedBorder({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(16));
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 7), paint);
        d += 12;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorder old) => old.color != color;
}
