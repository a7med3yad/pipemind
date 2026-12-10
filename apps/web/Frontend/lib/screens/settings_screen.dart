import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _nameCtrl = TextEditingController();
  bool _refreshingMe = false;
  bool _savingProfile = false;
  bool _deleting = false;
  int _deleted = 0;

  @override
  void initState() {
    super.initState();
    _refreshMe();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshMe() async {
    final s = context.read<AppState>();
    setState(() => _refreshingMe = true);
    try {
      final profile = await s.api.getUserProfile();
      s.user = profile.toUserDto();
      _nameCtrl.text = profile.displayName;
    } on ApiException catch (e) {
      if (mounted && !e.isUnauthorized) {
        _nameCtrl.text = s.user?.displayName ?? '';
        toast(context, e.message, error: true);
      }
    } finally {
      if (mounted) setState(() => _refreshingMe = false);
    }
  }

  Future<void> _saveProfile() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      toast(context, 'Display name cannot be empty.', error: true);
      return;
    }
    final s = context.read<AppState>();
    setState(() => _savingProfile = true);
    try {
      final updated = await s.api.updateUserProfile(
        displayName: name,
        preferences: {
          'currency': s.currency,
          'theme': s.themeMode.name,
          'language': s.language,
          'shareKpis': s.pref('shareKpis', true),
          'markGeneral': s.pref('markGeneral', true),
        },
      );
      s.user = updated.toUserDto();
      if (mounted) toast(context, 'Profile saved.');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _deleteAll() async {
    final s = context.read<AppState>();
    await s.refreshDatasets();
    if (!mounted) return;
    final count = s.datasets.length;
    if (count == 0) {
      toast(context, 'You have no datasets.');
      return;
    }
    final ok = await confirm(
      context,
      title: 'Delete all $count datasets?',
      message: 'Every dataset you uploaded will be removed from your workspace, along with its dashboards. This can’t be undone from the app.',
      confirmLabel: 'Delete all',
      danger: true,
    );
    if (!ok) return;
    setState(() {
      _deleting = true;
      _deleted = 0;
    });
    final ids = s.datasets.map((d) => d.id).toList();
    var failed = 0;
    for (final id in ids) {
      try {
        await s.api.deleteDataset(id);
        s.forgetDataset(id);
        if (mounted) setState(() => _deleted++);
      } on ApiException {
        failed++;
      }
    }
    if (mounted) {
      setState(() => _deleting = false);
      toast(context, failed == 0 ? 'All datasets deleted.' : '$_deleted deleted, $failed couldn’t be deleted.', error: failed > 0);
    }
  }

  Widget _section(BuildContext context, String title, String subtitle, List<Widget> children) {
    final z = context.z;
    return ZCard(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: heading(18, color: z.text)),
        const SizedBox(height: 4),
        Text(subtitle, style: TextStyle(color: z.textMuted, fontSize: 13.5)),
        const SizedBox(height: 18),
        ...children,
      ]),
    );
  }

  // ───────── Phone layout (design: MobileMore) ─────────

  Widget _mobileBody(BuildContext context, AppState s) {
    final z = context.z;
    final u = s.user;
    Widget group(String title, List<Widget> rows) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(title.toUpperCase(), style: TextStyle(color: z.textFaint, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
          ),
          Container(
            decoration: BoxDecoration(color: z.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: z.border)),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [for (var i = 0; i < rows.length; i++) i == 0 ? rows[i] : DecoratedBox(decoration: BoxDecoration(border: Border(top: BorderSide(color: z.border))), child: rows[i])]),
          ),
        ]);
    Widget toggle(String title, String subtitle, bool value, ValueChanged<bool>? onChanged) =>
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: ToggleRow(title: title, subtitle: subtitle, value: value, onChanged: onChanged));
    Widget select<T>(String title, T value, List<T> items, String Function(T) label, ValueChanged<T> onChanged) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(children: [
            Expanded(child: Text(title, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600))),
            ZSelect<T>(value: value, items: items, itemLabel: label, onChanged: onChanged),
          ]),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      MobileCard(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          CircleAvatar(radius: 26, backgroundColor: z.brand, child: Text(u?.initials ?? '?', style: TextStyle(color: z.onBrand, fontWeight: FontWeight.w700, fontSize: 17))),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(u?.displayName ?? '', style: TextStyle(color: z.text, fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(u?.email ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textMuted, fontSize: 13)),
            ]),
          ),
          if (_refreshingMe) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
      ),
      const SizedBox(height: 20),
      group('Workspace', [
        MobileListRow(
          leading: Icon(Icons.home_outlined, color: z.textSecondary),
          title: 'Overview',
          chevron: true,
          onTap: () => s.go(AppRoute.home),
        ),
        MobileListRow(
          leading: Icon(Icons.history_rounded, color: z.textSecondary),
          title: 'Experiments',
          chevron: true,
          onTap: () => s.go(AppRoute.experiments),
        ),
        MobileListRow(
          divider: false,
          leading: Icon(Icons.description_outlined, color: z.textSecondary),
          title: 'Reports',
          subtitle: s.currentDataset == null ? 'Open a dataset to see its reports' : 'For ${s.currentDataset!.originalFileName}',
          chevron: true,
          onTap: () => s.go(AppRoute.reports),
        ),
        MobileListRow(
          divider: false,
          leading: Icon(Icons.folder_outlined, color: z.textSecondary),
          title: 'Datasets',
          subtitle: '${s.datasets.length} uploaded · kept until you delete them',
          chevron: true,
          onTap: () => s.go(AppRoute.datasets),
        ),
        MobileListRow(
          divider: false,
          leading: Icon(Icons.fact_check_outlined, color: z.textSecondary),
          title: 'Profile & quality',
          subtitle: s.currentDataset?.originalFileName ?? 'No dataset open',
          chevron: true,
          onTap: () => s.go(AppRoute.profile),
        ),
      ]),
      const SizedBox(height: 20),
      group('AI Copilot & privacy', [
        toggle('Share calculated KPIs', 'Needed for grounded explanations', s.pref('shareKpis', true), (v) => s.setPref('shareKpis', v)),
        toggle('Allow raw rows in context', 'Off. Chat context uses dataset metadata and aggregate results.', false, null),
        toggle('Mark general explanations', 'Separates figures from general advice', s.pref('markGeneral', true), (v) => s.setPref('markGeneral', v)),
      ]),
      const SizedBox(height: 20),
      group('App', [
        select<ThemeMode>('Theme', s.themeMode, const [ThemeMode.light, ThemeMode.dark, ThemeMode.system],
            (m) => switch (m) { ThemeMode.light => 'Light', ThemeMode.dark => 'Dark', _ => 'System' }, s.setThemeMode),
        select<String>('Currency', s.currency, const ['EGP', 'USD', 'EUR'], (c) => c, s.setCurrency),
        select<String>('Language', s.language, const ['English', 'العربية (Arabic)'], (l) => l, (v) {
          s.setLanguage(v);
          if (v != 'English') toast(context, 'Arabic translations aren’t included yet — the app stays in English.');
        }),
      ]),
      const SizedBox(height: 20),
      MobileButton(
        label: _deleting ? 'Deleting… ($_deleted)' : 'Delete all my datasets',
        style: ZButtonStyle.danger,
        loading: _deleting,
        onPressed: _deleting ? null : _deleteAll,
      ),
      const SizedBox(height: 10),
      MobileButton(label: 'Sign out', style: ZButtonStyle.outline, icon: Icons.logout_rounded, onPressed: s.signOut),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    final u = s.user;
    return AppShell(
      breadcrumb: 'Settings',
      title: 'Settings & privacy',
      mobile: MobileChrome(title: 'More', body: _mobileBody(context, s), tabBar: true),
      child: PageBody(maxWidth: 1100, gap: 20, children: [
        _section(context, 'Profile', 'How you appear in your workspace.', [
          Row(children: [
            CircleAvatar(radius: 26, backgroundColor: z.brand, child: Text(u?.initials ?? '?', style: TextStyle(color: z.onBrand, fontWeight: FontWeight.w700, fontSize: 17))),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(u?.displayName ?? '', style: TextStyle(color: z.text, fontSize: 16, fontWeight: FontWeight.w600)),
                Text('${u?.email ?? ''}${u?.createdAt != null ? ' · member since ${fmtDate(u!.createdAt)}' : ''}', style: TextStyle(color: z.textMuted, fontSize: 13)),
              ]),
            ),
            if (_refreshingMe) const Padding(padding: EdgeInsets.only(right: 12), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
          ]),
          const SizedBox(height: 16),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(child: ZTextField(label: 'Display name', controller: _nameCtrl, hint: 'Your name')),
            const SizedBox(width: 12),
            ZButton(label: 'Save Profile', loading: _savingProfile, onPressed: _savingProfile ? null : _saveProfile),
          ]),
          const SizedBox(height: 20),
          Wrap(spacing: 16, runSpacing: 16, children: [
            ZSelect<String>(
              label: 'Language',
              width: 250,
              value: s.language,
              items: const ['English', 'العربية (Arabic)'],
              onChanged: (v) {
                s.setLanguage(v);
                if (v != 'English') toast(context, 'Arabic translations aren’t included yet — the app stays in English.');
              },
            ),
            ZSelect<String>(
              label: 'Currency format',
              width: 250,
              value: s.currency,
              items: const ['EGP', 'USD', 'EUR'],
              itemLabel: (c) => switch (c) { 'EGP' => 'EGP — Egyptian pound', 'USD' => 'USD — US dollar', _ => 'EUR — Euro' },
              onChanged: s.setCurrency,
            ),
            ZSelect<ThemeMode>(
              label: 'Theme',
              width: 250,
              value: s.themeMode,
              items: const [ThemeMode.light, ThemeMode.dark, ThemeMode.system],
              itemLabel: (m) => switch (m) { ThemeMode.light => 'Light', ThemeMode.dark => 'Dark', _ => 'Match system' },
              onChanged: s.setThemeMode,
            ),
          ]),
        ]),
        _section(context, 'Roles & access', 'Roles decide which dashboards and data you can open.', [
          for (final r in const [('Sales Manager', 'Sales dashboard and reports'), ('Marketing Manager', 'Marketing dashboard and reports'), ('HR Manager', 'HR dashboard · individual records')])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.$1, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
                    Text(r.$2, style: TextStyle(color: z.textMuted, fontSize: 13)),
                  ]),
                ),
                const Tooltip(message: 'Roles aren’t managed by the PipeMind API yet.', child: Pill('Not managed by server')),
              ]),
            ),
          const SizedBox(height: 6),
          Text('Your account can open every dashboard for the datasets you uploaded.', style: TextStyle(color: z.textMuted, fontSize: 12.5)),
        ]),
        _section(context, 'AI Copilot & privacy', 'Control what the Copilot can see.', [
          ToggleRow(
            title: 'Share calculated KPIs with the Copilot',
            subtitle: 'Required for grounded explanations, summaries and recommendations.',
            value: s.pref('shareKpis', true),
            onChanged: (v) => s.setPref('shareKpis', v),
          ),
          ToggleRow(
            title: 'Include column names as context',
            subtitle: 'The server always includes the dataset profile (column names and statistics).',
            value: true,
            onChanged: null,
          ),
          ToggleRow(
            title: 'Allow raw rows in Copilot context',
            subtitle: 'Off. The server never sends raw rows or personal HR data to the AI.',
            value: false,
            onChanged: null,
          ),
          ToggleRow(
            title: 'Mark general explanations in answers',
            subtitle: 'Separates calculated figures from general advice.',
            value: s.pref('markGeneral', true),
            onChanged: (v) => s.setPref('markGeneral', v),
          ),
        ]),
        _section(context, 'Data & storage', 'How long uploaded datasets are kept.', [
          Row(children: [
            ZSelect<String>(
              label: 'Keep uploaded datasets for',
              width: 260,
              value: 'Until I delete them',
              items: const ['30 days', '90 days', '1 year', 'Until I delete them'],
              onChanged: null,
              tooltip: 'Retention periods aren’t configurable through the API yet — datasets are kept until you delete them.',
            ),
          ]),
          const SizedBox(height: 8),
          const ToggleRow(
            title: 'Delete raw files after analysis',
            subtitle: 'Not supported by the server yet — raw files are needed to recalculate KPIs.',
            value: false,
            onChanged: null,
          ),
          const SizedBox(height: 12),
          Row(children: [
            ZButton(
              label: _deleting ? 'Deleting… ($_deleted)' : 'Delete all my datasets',
              style: ZButtonStyle.danger,
              loading: _deleting,
              onPressed: _deleting ? null : _deleteAll,
            ),
            const Spacer(),
            ZButton(label: 'Sign out', style: ZButtonStyle.secondary, icon: Icons.logout_rounded, onPressed: s.signOut),
          ]),
        ]),
      ]),
    );
  }
}
