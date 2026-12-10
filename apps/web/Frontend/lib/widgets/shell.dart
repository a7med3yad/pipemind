import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/modules.dart';
import '../core/theme.dart';
import 'common.dart';
import 'mobile.dart';

/// Sidebar + page header + scrollable content, as in every design artboard.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.breadcrumb, required this.title, required this.child, this.actions = const [], this.scroll = true, this.below, this.mobile});

  final String breadcrumb;
  final String title;
  final Widget child;
  final List<Widget> actions;
  final bool scroll;

  /// Rendered between the header and the content (workflow stepper).
  final Widget? below;

  /// Phone layout for this screen, used below [mobileBreakpoint].
  final MobileChrome? mobile;

  @override
  Widget build(BuildContext context) {
    if (mobile != null && isMobileLayout(context)) return MobileScaffold(chrome: mobile!);
    final z = context.z;
    return Scaffold(
      backgroundColor: z.bg,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const RedChrome(child: Sidebar()),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RedChrome(child: PageHeader(breadcrumb: breadcrumb, title: title, actions: actions)),
                if (below != null) below!,
                Expanded(
                  child: scroll
                      ? Scrollbar(
                          child: SingleChildScrollView(
                            child: Align(alignment: Alignment.topLeft, child: child),
                          ),
                        )
                      : child,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Max-width content column used by pages (`max-width: 1280px; padding: 28px 32px 40px`).
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.maxWidth = double.infinity, this.gap = 24, this.padding = const EdgeInsets.fromLTRB(32, 28, 32, 40)});
  final List<Widget> children;
  final double maxWidth;
  final double gap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap), children[i]],
          ],
        ),
      ),
    );
  }
}

class Sidebar extends StatelessWidget {
  const Sidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    final user = s.user;

    Widget section(String label) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
          child: Text(label, style: TextStyle(color: z.textFaint, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.9)),
        );

    bool isActive(AppRoute r, [AnalyticsModule? m]) => s.route == r && (m == null || s.module == m);

    return Container(
      width: 248,
      decoration: BoxDecoration(color: z.sidebar, border: Border(right: BorderSide(color: z.sidebarBorder))),
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => s.go(AppRoute.home),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Image.asset('assets/images/logo_light.png', height: 42, fit: BoxFit.contain, filterQuality: FilterQuality.medium),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                section('WORKSPACE'),
                _NavItem(icon: Icons.home_outlined, label: 'Home', active: isActive(AppRoute.home), onTap: () => s.go(AppRoute.home)),
                _NavItem(icon: Icons.upload_outlined, label: 'Upload dataset', active: isActive(AppRoute.upload), onTap: () => s.go(AppRoute.upload)),
                _NavItem(icon: Icons.fact_check_outlined, label: 'Profile & quality', active: isActive(AppRoute.profile), onTap: () => s.go(AppRoute.profile)),
                _NavItem(icon: Icons.compare_arrows_rounded, label: 'Column mapping', active: isActive(AppRoute.mapping), onTap: () => s.go(AppRoute.mapping)),
                section('DASHBOARDS'),
                for (final m in AnalyticsModule.values)
                  _NavItem(
                    icon: m.icon,
                    label: m.label,
                    dot: m.accent,
                    active: isActive(AppRoute.dashboard, m),
                    onTap: () => s.go(AppRoute.dashboard, module: m),
                  ),
                section('AUTOML PIPELINE'),
                _NavItem(icon: Icons.science_outlined, label: 'AutoML Experiments', active: isActive(AppRoute.experiments), onTap: () => s.go(AppRoute.experiments)),
                _NavItem(icon: Icons.model_training_outlined, label: 'Trained Models', active: isActive(AppRoute.models), onTap: () => s.go(AppRoute.models)),
                section('INSIGHTS'),
                _NavItem(icon: Icons.auto_awesome_outlined, label: 'AI Copilot', active: isActive(AppRoute.copilot), onTap: () => s.go(AppRoute.copilot)),
                _NavItem(icon: Icons.description_outlined, label: 'Reports', active: isActive(AppRoute.reports), onTap: () => s.go(AppRoute.reports)),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          _NavItem(icon: Icons.settings_outlined, label: 'Settings', active: isActive(AppRoute.settings), onTap: () => s.go(AppRoute.settings)),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: z.brand,
                child: Text(user?.initials ?? '?', style: TextStyle(color: z.onBrand, fontWeight: FontWeight.w600, fontSize: 14)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(user?.displayName ?? '', overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
                  Text(user?.email ?? '', overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textMuted, fontSize: 12)),
                ]),
              ),
              PopupMenuButton<String>(
                tooltip: 'Account',
                padding: EdgeInsets.zero,
                child: Padding(padding: const EdgeInsets.all(4), child: Icon(Icons.more_vert, size: 18, color: z.textMuted)),
                onSelected: (v) {
                  if (v == 'settings') s.go(AppRoute.settings);
                  if (v == 'signout') s.signOut();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'settings', child: Text('Settings', style: TextStyle(color: z.text))),
                  PopupMenuItem(value: 'signout', child: Text('Sign out', style: TextStyle(color: z.text))),
                ],
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.icon, required this.label, required this.active, required this.onTap, this.dot});
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color? dot;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: active ? z.brandSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                Icon(icon, size: 18, color: active ? z.text : z.navInactive),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(label, style: TextStyle(color: active ? z.text : z.navInactive, fontSize: 14, fontWeight: active ? FontWeight.w600 : FontWeight.w500)),
                ),
                if (dot != null) Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, border: z.onRed ? Border.all(color: Colors.white, width: 1.5) : null, shape: BoxShape.circle)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class PageHeader extends StatefulWidget {
  const PageHeader({super.key, required this.breadcrumb, required this.title, this.actions = const []});
  final String breadcrumb;
  final String title;
  final List<Widget> actions;

  @override
  State<PageHeader> createState() => _PageHeaderState();
}

class _PageHeaderState extends State<PageHeader> {
  late final TextEditingController _search;

  @override
  void initState() {
    super.initState();
    _search = TextEditingController(text: context.read<AppState>().searchQuery);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final s = context.read<AppState>();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 18),
      decoration: BoxDecoration(color: z.surface, border: Border(bottom: BorderSide(color: z.border))),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        runSpacing: 12,
        spacing: 16,
        children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(widget.breadcrumb, style: TextStyle(color: z.textMuted, fontSize: 12)),
            const SizedBox(height: 2),
            Text(widget.title, style: heading(24, color: z.text)),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 260,
              child: ZTextField(
                controller: _search,
                hint: 'Search datasets, KPIs…',
                prefixIcon: Icons.search_rounded,
                height: 40,
                onChanged: s.setSearch,
                onSubmitted: (q) {
                  s.setSearch(q);
                  if (s.route != AppRoute.home) s.go(AppRoute.home);
                },
              ),
            ),
            const SizedBox(width: 16),
            const _NotificationsButton(),
            for (final a in widget.actions) ...[const SizedBox(width: 16), a],
          ]),
        ],
      ),
    );
  }
}

/// The API has no notifications endpoint, so this lists dataset activity
/// derived from GET /datasets.
class _NotificationsButton extends StatelessWidget {
  const _NotificationsButton();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    final recent = s.datasets.take(6).toList();
    final attention = recent.any((d) => d.status == 'Failed' || d.status == 'Profiling');
    return MenuAnchor(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(z.surface2),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: z.border))),
      ),
      alignmentOffset: const Offset(-280, 8),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Text('Recent activity', style: heading(15, color: z.text)),
        ),
        if (recent.isEmpty)
          Padding(padding: const EdgeInsets.all(16), child: Text('No activity yet.', style: TextStyle(color: z.textMuted))),
        for (final d in recent)
          MenuItemButton(
            onPressed: () => s.openDataset(d.id, goTo: AppRoute.profile).catchError((_) => d),
            child: SizedBox(
              width: 320,
              child: Row(children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: s.moduleOf(d).accent, shape: BoxShape.circle)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(d.originalFileName, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 13, fontWeight: FontWeight.w600)),
                    Text('${s.sessionStatus(d).label} · ${fmtRelative(d.lastActivity)}', style: TextStyle(color: z.textMuted, fontSize: 12)),
                  ]),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 6),
      ],
      builder: (context, controller, _) => ZIconButton(
        icon: Icons.notifications_none_rounded,
        label: 'Notifications',
        badge: attention,
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}

/// The 5-step guided workflow bar under the header.
class WorkflowStepper extends StatelessWidget {
  const WorkflowStepper({super.key, required this.current});

  /// 1-based index of the current step.
  final int current;

  static const steps = ['Select module', 'Upload', 'Profile & quality', 'Map columns', 'Analyze'];

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final s = context.read<AppState>();
    final routes = [AppRoute.home, AppRoute.upload, AppRoute.profile, AppRoute.mapping, AppRoute.dashboard];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
      decoration: BoxDecoration(color: z.bg, border: Border(bottom: BorderSide(color: z.border))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0) Container(width: 40, height: 1.5, margin: const EdgeInsets.symmetric(horizontal: 10), color: i < current ? z.brand : z.border),
            InkWell(
              onTap: i + 1 < current ? () => s.go(routes[i]) : null,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i + 1 < current ? z.brand : (i + 1 == current ? z.brandSoft : Colors.transparent),
                      shape: BoxShape.circle,
                      border: Border.all(color: i + 1 <= current ? z.brand : z.inputBorder, width: 1.5),
                    ),
                    child: i + 1 < current
                        ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                        : Text('${i + 1}', style: TextStyle(color: i + 1 == current ? z.text : z.textMuted, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 8),
                  Text(steps[i], style: TextStyle(color: i + 1 <= current ? z.text : z.textMuted, fontSize: 13, fontWeight: i + 1 == current ? FontWeight.w600 : FontWeight.w500)),
                ]),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Banner shown on pages that need a dataset when none is selected.
class NoDatasetState extends StatelessWidget {
  const NoDatasetState({super.key, this.message = 'Upload a CSV or Excel file, or open one from Recent analysis sessions on Home.'});
  final String message;

  @override
  Widget build(BuildContext context) {
    final s = context.read<AppState>();
    return EmptyState(
      icon: Icons.table_chart_outlined,
      title: 'No dataset selected',
      message: message,
      action: Wrap(spacing: 12, children: [
        ZButton(label: 'Upload dataset', icon: Icons.upload_rounded, onPressed: () => s.go(AppRoute.upload)),
        ZButton(label: 'Go to Home', style: ZButtonStyle.secondary, onPressed: () => s.go(AppRoute.home)),
      ]),
    );
  }
}

/// Lets the user switch the active dataset (GET /datasets).
class DatasetPicker extends StatelessWidget {
  const DatasetPicker({super.key, this.filter});
  final AnalyticsModule? filter;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    final list = s.datasets.where((d) => filter == null || s.moduleOf(d) == filter).toList();
    final current = s.currentDataset;
    return PopupMenuButton<String>(
      tooltip: 'Change dataset',
      onSelected: (id) => s.openDataset(id).catchError((e) {
        if (context.mounted) toast(context, e.toString(), error: true);
        return s.currentDataset!;
      }),
      itemBuilder: (_) => [
        if (list.isEmpty) PopupMenuItem(enabled: false, child: Text('No ${filter?.label ?? ''} datasets yet', style: TextStyle(color: z.textMuted))),
        for (final d in list)
          PopupMenuItem(
            value: d.id,
            child: Row(children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: s.moduleOf(d).accent, shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Text(d.originalFileName, style: TextStyle(color: z.text, fontWeight: d.id == current?.id ? FontWeight.w700 : FontWeight.w400)),
            ]),
          ),
      ],
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('Dataset: ', style: TextStyle(color: z.textMuted, fontSize: 13)),
        Flexible(child: Text(current?.originalFileName ?? 'none', overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 13, fontWeight: FontWeight.w700))),
        Icon(Icons.expand_more_rounded, size: 16, color: z.textMuted),
      ]),
    );
  }
}
