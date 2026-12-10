import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  bool _remember = true;
  bool _busy = false;
  bool _registering = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final s = context.read<AppState>();
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || !email.contains('@')) return setState(() => _error = 'Enter a valid work email.');
    if (password.isEmpty) return setState(() => _error = 'Enter your password.');
    if (_registering) {
      if (_name.text.trim().isEmpty) return setState(() => _error = 'Enter your name.');
      if (password.length < 8) return setState(() => _error = 'Use at least 8 characters for your password.');
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_registering) {
        await s.register(_name.text.trim(), email, password);
      } else {
        await s.signIn(email, password, remember: _remember);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final s = context.watch<AppState>();
    return Scaffold(
      backgroundColor: z.surface,
      body: LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < mobileBreakpoint) return _buildMobile(context, s);
        final wide = c.maxWidth >= 960;
        final hero = RedChrome(child: _Hero(wide: wide));
        final form = _buildForm(context, s);
        if (!wide) return SingleChildScrollView(child: Column(children: [hero, form]));
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: hero), Expanded(child: form)]);
      }),
    );
  }

  /// Phone layout (design: MobileSignIn): centered logo and a single column.
  Widget _buildMobile(BuildContext context, AppState s) {
    final z = context.z;
    return Container(
      color: z.bg,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight - 28),
              child: IntrinsicHeight(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const SizedBox(height: 36),
                  Center(
                    child: Image.asset(
                      Theme.of(context).brightness == Brightness.dark ? 'assets/images/logo_light.png' : 'assets/images/logo.png',
                      width: 190,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _registering ? 'Create your PipeMind account.' : 'AutoML & analytics\n— for any tabular dataset.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: z.textMuted, fontSize: 15, height: 1.5),
                  ),
                  const SizedBox(height: 24),
                  if (s.sessionExpired && !_registering) ...[
                    const ErrorBanner('Your session expired. Please sign in again.', tone: Tone.warn),
                    const SizedBox(height: 14),
                  ],
                  if (_registering) ...[
                    ZTextField(label: 'Full name', hint: 'Hazem M.', controller: _name, height: 52),
                    const SizedBox(height: 14),
                  ],
                  ZTextField(label: 'Work email', hint: 'name@company.com', controller: _email, keyboardType: TextInputType.emailAddress, height: 52),
                  const SizedBox(height: 14),
                  ZTextField(label: 'Password', hint: '••••••••', controller: _password, obscure: true, height: 52, onSubmitted: (_) => _submit()),
                  const SizedBox(height: 6),
                  if (!_registering)
                    Row(children: [
                      SizedBox(width: 18, height: 18, child: Checkbox(value: _remember, onChanged: (v) => setState(() => _remember = v ?? false))),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _remember = !_remember),
                          child: Text('Keep me signed in', style: TextStyle(color: z.textSecondary, fontSize: 14)),
                        ),
                      ),
                      Tooltip(
                        message: 'Password reset isn’t available from the server yet — ask a workspace owner.',
                        child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: ZLink('Forgot password?', onTap: null, size: 14)),
                      ),
                    ]),
                  if (_error != null) ...[const SizedBox(height: 10), ErrorBanner(_error!)],
                  const SizedBox(height: 14),
                  ZButton(label: _registering ? 'Create account' : 'Sign in', onPressed: _submit, loading: _busy, height: 52, expand: true),
                  const SizedBox(height: 8),
                  ZButton(
                    label: 'Continue with organization SSO',
                    style: ZButtonStyle.ghost,
                    height: 48,
                    expand: true,
                    tooltip: 'SSO isn’t supported by the PipeMind API yet.',
                    onPressed: null,
                  ),
                  const Spacer(),
                  const SizedBox(height: 16),
                  Wrap(alignment: WrapAlignment.center, children: [
                    Text(_registering ? 'Already have an account? ' : 'New to PipeMind? ', style: TextStyle(color: z.textMuted, fontSize: 13)),
                    ZLink(_registering ? 'Sign in' : 'Create an account', onTap: () => setState(() {
                          _registering = !_registering;
                          _error = null;
                        })),
                  ]),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context, AppState s) {
    final z = context.z;
    return Container(
      color: z.surface,
      padding: const EdgeInsets.symmetric(horizontal: 64, vertical: 56),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: AutofillGroup(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text(_registering ? 'Create your account' : 'Welcome back', style: heading(30, color: z.text)),
              const SizedBox(height: 6),
              Text(_registering ? 'Start analyzing your data in minutes.' : 'Sign in to your PipeMind workspace.', style: TextStyle(color: z.textMuted, fontSize: 15)),
              if (s.sessionExpired && !_registering) ...[
                const SizedBox(height: 16),
                const ErrorBanner('Your session expired. Please sign in again.', tone: Tone.warn),
              ],
              const SizedBox(height: 24),
              if (_registering) ...[
                ZTextField(label: 'Full name', hint: 'Hazem M.', controller: _name),
                const SizedBox(height: 20),
              ],
              ZTextField(label: 'Work email', hint: 'name@company.com', controller: _email, keyboardType: TextInputType.emailAddress, autofocus: true),
              const SizedBox(height: 20),
              ZTextField(label: 'Password', hint: '••••••••', controller: _password, obscure: true, onSubmitted: (_) => _submit()),
              const SizedBox(height: 16),
              if (!_registering)
                Row(children: [
                  SizedBox(width: 18, height: 18, child: Checkbox(value: _remember, onChanged: (v) => setState(() => _remember = v ?? false))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _remember = !_remember),
                      child: Text('Keep me signed in', overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textSecondary, fontSize: 14)),
                    ),
                  ),
                ]),
              if (_error != null) ...[const SizedBox(height: 16), ErrorBanner(_error!)],
              const SizedBox(height: 20),
              ZButton(label: _registering ? 'Create account' : 'Sign in', onPressed: _submit, loading: _busy, height: 48, expand: true),
              const SizedBox(height: 20),
              Wrap(alignment: WrapAlignment.center, children: [
                Text(_registering ? 'Already have an account? ' : 'New to PipeMind? ', style: TextStyle(color: z.textMuted, fontSize: 14)),
                ZLink(_registering ? 'Sign in' : 'Create an account', size: 14, onTap: () => setState(() {
                      _registering = !_registering;
                      _error = null;
                    })),
              ]),
              const SizedBox(height: 16),
              Text('Your datasets stay private to authorized users in your workspace.', textAlign: TextAlign.center, style: TextStyle(color: z.textMuted, fontSize: 12, height: 1.5)),
            ]),
          ),
        ),
      ),
    );
  }

}

class _Hero extends StatelessWidget {
  const _Hero({required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    Widget feature(IconData icon, String title, String body) => Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: z.heroSoft, borderRadius: BorderRadius.circular(8)),
              child: Icon(icon, size: 18, color: z.heroText),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(color: z.heroText, fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(body, style: TextStyle(color: z.heroTextMuted, fontSize: 14, height: 1.45)),
              ]),
            ),
          ]),
        );
    Widget chip(String l, Color bg, Color fg) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999), border: Border.all(color: ZColors.gold.withValues(alpha: 0.45), width: 1)),
          child: Text(l, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
        );

    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Image.asset('assets/images/logo_light.png', width: 260, height: 64, fit: BoxFit.contain, filterQuality: FilterQuality.medium),
      const SizedBox(height: 44),
      Text('From spreadsheet\nto decision,\nno analyst required.', style: heading(48, color: z.heroText).copyWith(height: 1.08)),
      const SizedBox(height: 16),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Text('The unified AutoML & analytics platform for any tabular dataset.', style: TextStyle(color: z.heroTextMuted, fontSize: 17, height: 1.55)),
      ),
      const SizedBox(height: 40),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(children: [
          feature(Icons.upload_rounded, 'Upload once, analyze instantly', 'CSV and Excel files are profiled and quality-checked automatically.'),
          feature(Icons.science_outlined, 'Autonomous ML pipelines', 'Train, validate, critique, and export fitted pipelines safely in E2B.'),
          feature(Icons.auto_awesome_outlined, 'Grounded AI Copilot', 'Plain-language explanations grounded strictly in your calculated results.'),
        ]),
      ),
    ]);
    final chips = Wrap(spacing: 8, children: [
      chip('AutoML', ZColors.gold, ZColors.carbon),
      chip('Trained Models', ZColors.midnight, ZColors.palePeach),
      chip('Dashboard', ZColors.konjou, ZColors.palePeach),
      chip('AI Copilot', ZColors.palePeach, ZColors.carbon),
    ]);

    const pad = EdgeInsets.symmetric(horizontal: 64, vertical: 56);
    if (!wide) {
      return Container(
        color: z.hero,
        padding: pad,
        width: double.infinity,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [content, const SizedBox(height: 24), chips]),
      );
    }
    return Container(
      color: z.hero,
      child: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          padding: pad,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight - pad.vertical),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [content, Padding(padding: const EdgeInsets.only(top: 24), child: chips)],
            ),
          ),
        ),
      ),
    );
  }
}
