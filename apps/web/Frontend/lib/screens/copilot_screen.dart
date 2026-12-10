import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';

/// Marker separating what the user typed from the KPI context appended to
/// the message, so the stored message can be shown without the context.
const _ctxMarker = '\n\n---\n[PipeMind calculated results]\n';

String cleanAiText(String s) => s.trim();

String _visible(String content) {
  final i = content.indexOf(_ctxMarker);
  return i < 0 ? content : content.substring(0, i);
}

class CopilotScreen extends StatefulWidget {
  const CopilotScreen({super.key});

  @override
  State<CopilotScreen> createState() => _CopilotScreenState();
}

class _CopilotScreenState extends State<CopilotScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  List<Conversation> _conversations = [];
  bool _loadingList = true;
  Conversation? _active;
  List<ChatMessage> _messages = [];
  bool _loadingMessages = false;
  bool _sending = false;
  String? _error;
  final Map<String, List<ToolExecution>> _tools = {};
  final Map<String, AgentRun> _runs = {};
  DatasetInsights? _insights;

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>();
    if (s.copilotDraft != null) {
      _input.text = s.copilotDraft!;
      s.copilotDraft = null;
    }
    _loadConversations(selectFirst: true);
    _loadInsights();
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadConversations({bool selectFirst = false}) async {
    final s = context.read<AppState>();
    setState(() => _loadingList = true);
    try {
      final r = await s.api.listConversations(pageSize: 100);
      _conversations = r.items.where((c) => c.isActive).toList()..sort((a, b) => (b.lastActivity ?? DateTime(0)).compareTo(a.lastActivity ?? DateTime(0)));
      if (selectFirst && _active == null && _conversations.isNotEmpty && _input.text.isEmpty) await _open(_conversations.first);
    } on ApiException catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _loadingList = false);
    }
  }

  Future<void> _loadInsights() async {
    final s = context.read<AppState>();
    final id = s.currentDatasetId;
    if (id == null) return;
    try {
      final r = await s.api.insights(id);
      if (mounted) setState(() => _insights = r);
    } on ApiException {
      // Context panel just shows less detail.
    }
  }

  Future<void> _open(Conversation c) async {
    if (_sending) return;
    final s = context.read<AppState>();
    setState(() {
      _active = c;
      _loadingMessages = true;
      _error = null;
      _messages = [];
    });
    try {
      final fresh = await s.api.getConversation(c.id);
      final msgs = await s.api.messages(c.id);
      if (!mounted || _active?.id != c.id) return;
      setState(() {
        _active = fresh;
        _messages = msgs..sort((a, b) => (a.createdAt ?? DateTime(0)).compareTo(b.createdAt ?? DateTime(0)));
      });
      if (fresh.datasetId != null && fresh.datasetId != s.currentDatasetId) {
        try {
          await s.openDataset(fresh.datasetId!);
          if (mounted && _active?.id == c.id) await _loadInsights();
        } on ApiException {
          // A conversation remains readable if its dataset was deleted.
        }
      }
      _toBottom();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted && _active?.id == c.id) setState(() => _loadingMessages = false);
    }
  }

  void _newConversation() {
    if (_sending) return;
    setState(() {
      _active = null;
      _loadingMessages = false;
      _messages = [];
      _error = null;
    });
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  String _withContext(AppState s, String question, String? id) {
    final dash = id == null ? null : s.dashboards[id];
    if (dash == null || !s.pref('shareKpis', true)) return question;
    return '$question$_ctxMarker${dash.context}';
  }

  Future<void> _send([String? preset]) async {
    final s = context.read<AppState>();
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || _sending || _loadingMessages) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      var conv = _active;
      if (conv == null) {
        final title = text.length > 60 ? '${text.substring(0, 57)}…' : text;
        conv = await s.api.createConversation(title: title, datasetId: s.currentDatasetId);
        if (!mounted) return;
        _active = conv;
        _conversations.insert(0, conv);
      }
      final local = ChatMessage(id: 'local-${DateTime.now().microsecondsSinceEpoch}', role: 'User', content: text, createdAt: DateTime.now());
      setState(() {
        _messages = [..._messages, local];
        _input.clear();
      });
      _toBottom();
      final datasetId = conv.datasetId;
      final content = _withContext(s, text, datasetId);
      final asksForAnalysis = RegExp(
        r'\b(analy[sz]e|anomal(?:y|ies)|correlation|profile|summari[sz]e|forecast|distribution|missing values|data quality)\b',
        caseSensitive: false,
      ).hasMatch(text);
      if (datasetId == null || !asksForAnalysis) {
        final reply = await s.api.sendMessage(conv.id, content);
        if (!mounted) return;
        setState(() => _messages = [..._messages, reply]);
      } else {
        var run = await s.api.createAgentRun(conversationId: conv.id, query: content, datasetId: datasetId);
        // The run completes synchronously today; poll briefly in case it doesn't.
        for (var i = 0; i < 20 && (run.status == 'Running' || run.status == 'Pending' || run.status == 'WaitingForTool'); i++) {
          await Future.delayed(const Duration(milliseconds: 1500));
          run = await s.api.getAgentRun(run.id);
        }
        if (!mounted) return;
        final tools = await s.api.agentRunTools(run.id);
        if (!mounted) return;
        final reply = ChatMessage(
          id: 'run-${run.id}',
          role: 'Assistant',
          content: run.finalResponse ?? run.errorMessage ?? 'The agent finished without an answer.',
          createdAt: run.completedAt ?? DateTime.now(),
          agentRunId: run.id,
        );
        setState(() {
          _runs[run.id] = run;
          _tools[run.id] = tools;
          _messages = [..._messages, reply];
        });
      }
      _toBottom();
      _loadConversations();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _rename(Conversation c) async {
    final s = context.read<AppState>();
    final z = context.z;
    final ctrl = TextEditingController(text: c.title);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Rename conversation', style: heading(20, color: z.text)),
        content: SizedBox(width: 400, child: ZTextField(controller: ctrl, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v))),
        actions: [
          ZButton(label: 'Cancel', style: ZButtonStyle.secondary, height: 40, onPressed: () => Navigator.pop(ctx)),
          ZButton(label: 'Save', height: 40, onPressed: () => Navigator.pop(ctx, ctrl.text)),
        ],
      ),
    );
    if (title == null || title.trim().isEmpty) return;
    try {
      await s.api.renameConversation(c.id, title.trim());
      await _loadConversations();
      if (_active?.id == c.id) _active = _conversations.firstWhere((x) => x.id == c.id, orElse: () => c);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _delete(Conversation c) async {
    final s = context.read<AppState>();
    final ok = await confirm(context, title: 'Delete conversation?', message: '“${c.title}” will be removed from your conversation list.', confirmLabel: 'Delete', danger: true);
    if (!ok) return;
    try {
      await s.api.deleteConversation(c.id);
      if (_active?.id == c.id) _newConversation();
      await _loadConversations();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _exportConversation() async {
    final s = context.read<AppState>();
    final b = StringBuffer('# ${_active?.title ?? 'Copilot conversation'}\n\n');
    b.writeln('Dataset: ${s.currentDataset?.originalFileName ?? '—'}  ');
    b.writeln('Exported: ${fmtDateTime(DateTime.now())}\n');
    for (final m in _messages) {
      b.writeln('**${m.isUser ? (s.user?.displayName ?? 'You') : 'PipeMind Copilot'}** · ${fmtDateTime(m.createdAt)}\n');
      b.writeln('${_visible(m.content)}\n');
    }
    await saveBytes(context, Uint8List.fromList(utf8.encode(b.toString())), '${(_active?.title ?? 'conversation').replaceAll(RegExp(r'[^\w\- ]'), '').trim()}.md', extensions: ['md']);
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return AppShell(
      breadcrumb: 'Insights / Chat',
      title: 'Chat',
      scroll: false,
      actions: [
        ZButton(label: 'Dataset context', style: ZButtonStyle.outline, onPressed: () => _contextSheet(context)),
      ],
      mobile: MobileChrome(
        title: 'Chat',
        actions: [
          MobileIconButton(icon: Icons.forum_outlined, label: 'Conversations', onPressed: () => _conversationsSheet(context)),
          PopupMenuButton<String>(
            tooltip: 'Conversation options',
            onSelected: (v) {
              switch (v) {
                case 'new':
                  _newConversation();
                case 'rename':
                  if (_active != null) _rename(_active!);
                case 'delete':
                  if (_active != null) _delete(_active!);
                case 'export':
                  if (_messages.isNotEmpty) _exportConversation();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'new', child: Text('New conversation', style: TextStyle(color: z.text))),
              if (_active != null) PopupMenuItem(value: 'rename', child: Text('Rename', style: TextStyle(color: z.text))),
              if (_messages.isNotEmpty) PopupMenuItem(value: 'export', child: Text('Export conversation', style: TextStyle(color: z.text))),
              if (_active != null) PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: z.errorFg))),
            ],
            child: const IgnorePointer(child: MobileIconButton(icon: Icons.more_horiz_rounded, label: 'Conversation options', onPressed: _noop)),
          ),
        ],
        below: _mobileContextBar(context),
        body: _conversation(context),
        scroll: false,
        tabBar: true,
      ),
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 1100;
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: wide ? 260 : 220, child: _conversationList(context)),
          Expanded(child: _conversation(context)),
          if (wide) SizedBox(width: 320, child: _contextPanel(context)),
        ]);
      }),
    );
  }

  Widget _conversationList(BuildContext context) {
    final z = context.z;
    return Container(
      decoration: BoxDecoration(color: z.surface, border: Border(right: BorderSide(color: z.border))),
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ZButton(label: '+ New conversation', style: ZButtonStyle.outline, height: 40, onPressed: _newConversation),
        const SizedBox(height: 12),
        if (_loadingList && _conversations.isEmpty) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView(children: [
            if (!_loadingList && _conversations.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text('No conversations yet.', style: TextStyle(color: z.textMuted, fontSize: 13))),
            for (final c in _conversations) _conversationTile(context, c),
          ]),
        ),
      ]),
    );
  }

  Widget _conversationTile(BuildContext context, Conversation c) {
    final z = context.z;
    final s = context.read<AppState>();
    final active = _active?.id == c.id;
    final ds = c.datasetId == null ? null : s.datasets.where((d) => d.id == c.datasetId).firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: active ? z.brandSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _open(c),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 2, 8),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: active ? FontWeight.w600 : FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text('${ds?.name ?? 'General'} · ${fmtRelative(c.lastActivity).toLowerCase()}', style: TextStyle(color: z.textMuted, fontSize: 12)),
                ]),
              ),
              PopupMenuButton<String>(
                tooltip: 'Conversation options',
                icon: Icon(Icons.more_horiz, size: 16, color: z.textMuted),
                onSelected: (v) => v == 'rename' ? _rename(c) : _delete(c),
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'rename', child: Text('Rename', style: TextStyle(color: z.text))),
                  PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: z.errorFg))),
                ],
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _conversation(BuildContext context) {
    final z = context.z;
    final s = context.watch<AppState>();
    const suggestions = ['Summarize this dataset', 'Check for missing values', 'Explain an ML metric'];
    final mobile = isMobileLayout(context);
    final side = mobile ? 16.0 : 32.0;
    final chips = [
      for (final q in suggestions)
        ActionChip(
          label: Text(q == suggestions.first ? '✦ $q' : q, style: TextStyle(color: z.textSecondary, fontSize: 13)),
          backgroundColor: z.surface2,
          side: BorderSide(color: z.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
          onPressed: _sending ? null : () => _send(q),
        ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: _loadingMessages
            ? const LoadingBox(label: 'Loading conversation…')
            : ListView(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(side, mobile ? 12 : 24, side, 16),
                children: [
                  if (_messages.isEmpty)
                    EmptyState(
                      icon: Icons.auto_awesome_outlined,
                      title: 'How can PipeMind help?',
                      message: s.currentDataset == null
                          ? 'Ask a question or select a dataset for context.'
                          : 'Current dataset: ${s.currentDataset!.originalFileName}.',
                    ),
                  for (final m in _messages) _bubble(context, m),
                  if (_sending)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(children: [
                        const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        const SizedBox(width: 10),
                        Text('Thinking…', style: TextStyle(color: z.textMuted, fontSize: 13)),
                      ]),
                    ),
                  if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: ErrorBanner(_error!)),
                ],
              ),
      ),
      Container(
        padding: EdgeInsets.fromLTRB(side, 12, side, mobile ? 12 : 18),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: z.border))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (mobile)
            SizedBox(
              height: 40,
              child: ListView.separated(scrollDirection: Axis.horizontal, itemCount: chips.length, separatorBuilder: (_, _) => const SizedBox(width: 8), itemBuilder: (_, i) => chips[i]),
            )
          else
            Wrap(spacing: 8, runSpacing: 8, children: chips),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: ZTextField(
                controller: _input,
                hint: 'Message PipeMind…',
                onSubmitted: (_) => _send(),
                enabled: !_sending,
              ),
            ),
            const SizedBox(width: 10),
            Tooltip(
              message: 'Send',
              child: Material(
                color: z.brand,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: _sending ? null : _send,
                  child: SizedBox(width: 46, height: 46, child: Icon(Icons.send_rounded, color: z.onBrand, size: 20)),
                ),
              ),
            ),
          ]),
        ]),
      ),
    ]);
  }

  Widget _bubble(BuildContext context, ChatMessage m) {
    final z = context.z;
    final s = context.read<AppState>();
    final text = _visible(m.content);
    if (m.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          margin: EdgeInsets.only(bottom: 16, left: isMobileLayout(context) ? 40 : 80),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(color: z.brand, borderRadius: BorderRadius.circular(14).copyWith(bottomRight: const Radius.circular(4))),
          child: SelectableText(text, style: TextStyle(color: z.onBrand, fontSize: 14.5, height: 1.45)),
        ),
      );
    }
    final tools = m.agentRunId == null ? null : _tools[m.agentRunId];
    final run = m.agentRunId == null ? null : _runs[m.agentRunId];
    return Container(
      margin: EdgeInsets.only(bottom: 18, right: isMobileLayout(context) ? 0 : 80),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(9)),
          child: Icon(Icons.auto_awesome, size: 16, color: z.link),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: z.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: z.border)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              RichAnswer(text),
              if (run != null || tools != null) ...[
                const SizedBox(height: 12),
                Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (run != null) Pill('Agent · ${run.status} · ${run.toolCallCount}/${run.maxToolCalls} tools', tone: run.status == 'Completed' ? Tone.success : Tone.warn),
                  for (final t in tools ?? <ToolExecution>[]) SourceTag('${t.toolName}${t.durationMs != null ? ' · ${t.durationMs} ms' : ''}'),
                ]),
              ],
              const SizedBox(height: 12),
              Wrap(spacing: 14, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (s.currentDatasetId != null) ZLink('Open dataset →', onTap: () => s.go(AppRoute.profile)),
                ZLink('Copy', onTap: () {
                  Clipboard.setData(ClipboardData(text: text));
                  toast(context, 'Copied to clipboard');
                }),
                if (m.createdAt != null) Text(fmtRelative(m.createdAt), style: TextStyle(color: z.textFaint, fontSize: 12)),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }

  static void _noop() {}

  /// "Context: Sales · sales_q3_orders.xlsx" picker under the mobile header.
  Widget _mobileContextBar(BuildContext context) {
    final s = context.watch<AppState>();
    final d = s.currentDataset;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(children: [
        Flexible(
          child: MobileChip(
            icon: Icons.dataset_outlined,
            label: d == null ? 'Context: no dataset' : 'Context: ${d.originalFileName}',
            dropdown: true,
            onTap: () => _contextSheet(context),
          ),
        ),
        const SizedBox(width: 8),
      ]),
    );
  }

  void _conversationsSheet(BuildContext context) {
    showMobileSheet(
      context,
      title: 'Conversations',
      builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        MobileButton(
          label: 'New conversation',
          style: ZButtonStyle.outline,
          icon: Icons.add_rounded,
          onPressed: () {
            Navigator.pop(ctx);
            _newConversation();
          },
        ),
        const SizedBox(height: 8),
        if (_conversations.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('No conversations yet.', style: TextStyle(color: ctx.z.textMuted))),
        for (final c in _conversations)
          MobileListRow(
            title: c.title,
            subtitle: fmtRelative(c.lastActivity),
            trailing: _active?.id == c.id ? Icon(Icons.check_rounded, color: ctx.z.successFg) : null,
            onTap: () {
              Navigator.pop(ctx);
              _open(c);
            },
          ),
      ]),
    );
  }

  void _contextSheet(BuildContext context) {
    if (_sending || _loadingMessages) return;
    final s = context.read<AppState>();
    final d = s.currentDataset;
    final dash = d == null ? null : s.dashboards[d.id];
    showMobileSheet(
      context,
      title: 'Context in use',
      subtitle: 'Only aggregated results are sent — never your raw rows or personal data.',
      builder: (ctx) {
        final z = ctx.z;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('DATASET', style: TextStyle(color: z.textFaint, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
          for (final x in s.datasets.take(10))
            MobileListRow(
              dot: z.link,
              title: x.originalFileName,
              subtitle: x.status,
              trailing: x.id == d?.id ? Icon(Icons.check_rounded, color: z.successFg) : null,
              onTap: () async {
                Navigator.pop(ctx);
                try {
                  await s.openDataset(x.id);
                  if (!mounted) return;
                  if (_active != null && _active?.datasetId != x.id) _newConversation();
                  await _loadInsights();
                } on ApiException catch (e) {
                  if (mounted) setState(() => _error = e.message);
                }
              },
            ),
          const SizedBox(height: 14),
          Text('CALCULATED RESULTS SHARED', style: TextStyle(color: z.textFaint, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
          const SizedBox(height: 8),
          if (dash == null) Text('Select a dataset to give the chat data context.', style: TextStyle(color: z.textMuted, fontSize: 13)),
          for (final r in dash?.sharedResults ?? <String>[])
            Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('✓  $r', style: TextStyle(color: z.textSecondary, fontSize: 13.5))),
        ]);
      },
    );
  }

  Widget _contextPanel(BuildContext context) {
    final z = context.z;
    final s = context.watch<AppState>();
    final d = s.currentDataset;
    final dash = d == null ? null : s.dashboards[d.id];
    final shared = <String>[
      ...?dash?.sharedResults,
      if (dash == null && _insights != null) ...[
        if (_insights!.hasProfile) 'Dataset profile',
        if (_insights!.hasQuality) 'Data quality report',
        if (_insights!.hasMetrics) 'Stored metrics',
        if (_insights!.hasAnomalies) 'Outlier analysis',
      ],
    ];
    return Container(
      decoration: BoxDecoration(color: z.surface, border: Border(left: BorderSide(color: z.border))),
      padding: const EdgeInsets.all(20),
      child: ListView(children: [
        Text('Context in use', style: heading(17, color: z.text)),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: d == null ? z.textFaint : z.link, shape: BoxShape.circle)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d == null ? 'No dataset' : d.name, style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                Text(d?.originalFileName ?? 'Open a dataset to ground answers', overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textMuted, fontSize: 12.5)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        const DatasetPicker(),
        const SizedBox(height: 18),
        Text('CALCULATED RESULTS SHARED', style: TextStyle(color: z.textFaint, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
        const SizedBox(height: 10),
        if (shared.isEmpty) Text('Select a dataset to give the chat data context.', style: TextStyle(color: z.textMuted, fontSize: 13, height: 1.45)),
        for (final r in shared)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Text('✓', style: TextStyle(color: z.successFg, fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              Expanded(child: Text(r, style: TextStyle(color: z.textSecondary, fontSize: 13.5))),
            ]),
          ),
        if (dash != null && !s.pref('shareKpis', true))
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('KPI sharing is off in Settings.', style: TextStyle(color: z.warnFg, fontSize: 12.5))),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: z.hrSoft, borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.shield_outlined, size: 16, color: ZColors.hr),
              const SizedBox(width: 6),
              Text('Privacy', style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 6),
            Text('Only aggregated results are sent — never your raw rows or personal data.', style: TextStyle(color: z.textSecondary, fontSize: 13, height: 1.45)),
          ]),
        ),
        const SizedBox(height: 16),
        ZButton(label: 'Export conversation', style: ZButtonStyle.secondary, icon: Icons.download_rounded, expand: true, onPressed: _messages.isEmpty ? null : _exportConversation),
      ]),
    );
  }
}

/// Renders the light markdown the model returns: paragraphs, bullets,
/// numbered lists, headings and **bold**.
class RichAnswer extends StatelessWidget {
  const RichAnswer(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  List<TextSpan> _spans(String line, TextStyle base) {
    final out = <TextSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*');
    var i = 0;
    for (final m in re.allMatches(line)) {
      if (m.start > i) out.add(TextSpan(text: line.substring(i, m.start)));
      out.add(TextSpan(text: m.group(1), style: base.copyWith(fontWeight: FontWeight.w700)));
      i = m.end;
    }
    if (i < line.length) out.add(TextSpan(text: line.substring(i)));
    return out;
  }

  List<String> _cells(String line) =>
      line.trim().replaceFirst(RegExp(r'^\|'), '').replaceFirst(RegExp(r'\|$'), '')
          .split('|').map((cell) => cell.trim()).toList();

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final base = TextStyle(color: color ?? z.text, fontSize: 14.5, height: 1.55);
    final blocks = <Widget>[];
    final lines = text.split('\n');
    final fence = RegExp(r'^\s*(`{3,}|~{3,})');
    final divider = RegExp(r'^:?-{3,}:?$');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trimRight();
      final marker = fence.firstMatch(line)?.group(1);
      if (marker != null) {
        final code = <String>[];
        while (++i < lines.length && !lines[i].trim().startsWith(marker)) {
          code.add(lines[i]);
        }
        blocks.add(Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: z.bg, borderRadius: BorderRadius.circular(8)),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText(code.join('\n'), style: base.copyWith(fontFamily: 'monospace')),
          ),
        ));
        continue;
      }
      if (line.contains('|') && i + 1 < lines.length) {
        final labels = _cells(line);
        final separators = _cells(lines[i + 1]);
        if (labels.length >= 2 && separators.length == labels.length && separators.every(divider.hasMatch)) {
          i++;
          final rows = <List<String>>[];
          while (i + 1 < lines.length && lines[i + 1].contains('|')) {
            final cells = _cells(lines[i + 1]);
            if (cells.length != labels.length) break;
            rows.add(cells);
            i++;
          }
          blocks.add(SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 20,
              columns: [for (final label in labels) DataColumn(label: Text(label))],
              rows: [
                for (final row in rows)
                  DataRow(cells: [for (final cell in row) DataCell(
                    SelectableText.rich(TextSpan(style: base, children: _spans(cell, base))),
                  )]),
              ],
            ),
          ));
          continue;
        }
      }
      if (line.trim().isEmpty) {
        blocks.add(const SizedBox(height: 6));
        continue;
      }
      final h = RegExp(r'^#{1,6}\s+(.*)').firstMatch(line);
      final b = RegExp(r'^\s*[-*•]\s+(.*)').firstMatch(line);
      final n = RegExp(r'^\s*(\d+)[.)]\s+(.*)').firstMatch(line);
      if (h != null) {
        blocks.add(Padding(padding: const EdgeInsets.only(top: 6, bottom: 2), child: Text(h.group(1)!.replaceAll('**', ''), style: heading(15.5, color: color ?? z.text))));
      } else if (b != null || n != null) {
        blocks.add(Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 22, child: Text(n != null ? '${n.group(1)}.' : '•', style: base.copyWith(color: z.link, fontWeight: FontWeight.w700))),
            Expanded(child: SelectableText.rich(TextSpan(style: base, children: _spans(n?.group(2) ?? b!.group(1)!, base)))),
          ]),
        ));
      } else {
        blocks.add(SelectableText.rich(TextSpan(style: base, children: _spans(line, base))));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: blocks);
  }
}
