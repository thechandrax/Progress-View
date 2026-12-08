import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../core/notifications/technical_alert_service.dart';
import '../core/sync/central_server_client.dart';
import '../providers/portfolio_providers.dart';
import 'angel_one_settings_screen.dart';
import 'google_backup_screen.dart';

class CloudAccountScreen extends ConsumerStatefulWidget {
  const CloudAccountScreen({super.key});

  @override
  ConsumerState<CloudAccountScreen> createState() => _CloudAccountScreenState();
}

class _CloudAccountScreenState extends ConsumerState<CloudAccountScreen> {
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _isSignUpMode = false;
  bool _obscurePassword = true;
  bool _isSubmitting = false;
  bool _isSyncing = false;
  bool _isRestoring = false;
  String? _errorMsg;
  String? _statusMsg;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  void _invalidateAllProviders() {
    ref.invalidate(cloudAuthUserProvider);
    ref.invalidate(accountsProvider);
    ref.invalidate(holdingsProvider);
    ref.invalidate(portfolioSummaryProvider);
    ref.invalidate(quotesProvider);
    ref.invalidate(googleUserProvider);
    ref.invalidate(lastSyncTimeProvider);
    ref.invalidate(notificationConfigProvider);
    ref.invalidate(technicalAlertsProvider);
    ref.invalidate(stockGroupsProvider);
    ref.invalidate(technicalAlertHistoryProvider);
    ref.invalidate(alertDisplayConfigProvider);
  }

  Future<void> _submitAuth() async {
    final email = _emailCtrl.text.trim();
    final pass = _passwordCtrl.text;
    final name = _nameCtrl.text.trim();

    if (email.isEmpty || !email.contains('@')) {
      setState(() => _errorMsg = 'Please enter a valid email address.');
      return;
    }
    if (pass.length < 6) {
      setState(() => _errorMsg = 'Password must be at least 6 characters.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMsg = null;
      _statusMsg = _isSignUpMode ? 'Creating your cloud account...' : 'Signing in & checking cloud data...';
    });

    final client = CentralServerClient.instance;
    final res = _isSignUpMode
        ? await client.signUp(email: email, password: pass, displayName: name)
        : await client.signIn(email: email, password: pass);

    if (!res.success) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _statusMsg = null;
        _errorMsg = res.message;
      });
      return;
    }

    final syncRes = await ref.read(cloudBackupServiceProvider).syncAfterAuth();
    await TechnicalAlertService.instance.syncToNative(
      angelOne: ref.read(priceServiceProvider).angelOne,
    );
    _invalidateAllProviders();

    if (!mounted) return;
    setState(() {
      _isSubmitting = false;
      _statusMsg = syncRes.message;
      _errorMsg = null;
      _passwordCtrl.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(syncRes.message),
        backgroundColor: const Color(0xFF0D9488),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _syncNow() async {
    setState(() {
      _isSyncing = true;
      _statusMsg = 'Uploading Profiles, Holdings, Demo Trading, Averages & Alerts...';
      _errorMsg = null;
    });

    final ok = await ref.read(cloudBackupServiceProvider).syncFullSnapshotToCloud();
    _invalidateAllProviders();

    if (!mounted) return;
    setState(() {
      _isSyncing = false;
      _statusMsg = ok
          ? 'All Profiles, Holdings, Demo Trading, Saved Averages & Alerts synced to Cloud!'
          : 'Cloud sync failed. Check internet connection & server URL.';
      _errorMsg = ok ? null : 'Could not reach Cloud Server.';
    });
  }

  Future<void> _restoreNow() async {
    setState(() {
      _isRestoring = true;
      _statusMsg = 'Downloading your full Cloud Vault...';
      _errorMsg = null;
    });

    final res = await ref.read(cloudBackupServiceProvider).restoreFromCloudAccount();
    if (res.success) {
      await TechnicalAlertService.instance.syncToNative(
        angelOne: ref.read(priceServiceProvider).angelOne,
      );
      _invalidateAllProviders();
    }

    if (!mounted) return;
    setState(() {
      _isRestoring = false;
      _statusMsg = res.success ? res.message : null;
      _errorMsg = res.success ? null : res.message;
    });
  }

  Future<void> _signOut() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign Out of Cloud Account?'),
        content: const Text(
          'Your local data stays cached on this phone, and live cloud notifications for this account will stop on this phone until you sign back in.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    await CentralServerClient.instance.signOut();
    _invalidateAllProviders();
    if (!mounted) return;
    setState(() {
      _statusMsg = 'Signed out cleanly.';
      _errorMsg = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final authUser = ref.watch(cloudAuthUserProvider).valueOrNull;
    final lastSync = ref.watch(lastSyncTimeProvider).valueOrNull;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Cloud Account & Sync'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (authUser == null) ...[
            _buildLoggedOutCard(),
          ] else ...[
            _buildLoggedInProfileCard(authUser, lastSync),
            const SizedBox(height: 14),
            _buildConnectedPhonesCard(),
            const SizedBox(height: 14),
            _buildVaultCountsCard(),
            const SizedBox(height: 14),
            _buildSyncActionsCard(),
          ],
          if (_errorMsg != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Text(
                _errorMsg!,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFB91C1C)),
              ),
            ),
          ],
          if (_statusMsg != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDFA),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF99F6E4)),
              ),
              child: Text(
                _statusMsg!,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF0F766E)),
              ),
            ),
          ],
          const SizedBox(height: 16),
          _buildCloudCapabilitiesCard(),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.tune_rounded, color: Color(0xFF4F46E5)),
                  title: const Text('Angel One SmartAPI & Server Settings', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                  subtitle: const Text('Configure Railway URL, notifications & SmartAPI', style: TextStyle(fontSize: 11.5)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AngelOneSettingsScreen()),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.folder_copy_outlined, color: Color(0xFF0D9488)),
                  title: const Text('Local File Backup & JSON Export', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                  subtitle: const Text('Optional offline JSON export & restore from Downloads', style: TextStyle(fontSize: 11.5)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const GoogleBackupScreen()),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoggedOutCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.verified_user_rounded, color: Color(0xFF0D9488), size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Personal Cloud Account',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A)),
                      ),
                      Text(
                        'Sign in once — sync Profiles, Demo Trading & Alerts across phones automatically.',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    selected: !_isSignUpMode,
                    selectedColor: const Color(0xFFCCFBF1),
                    label: const Center(
                      child: Text('Sign In', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                    onSelected: (_) => setState(() {
                      _isSignUpMode = false;
                      _errorMsg = null;
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    selected: _isSignUpMode,
                    selectedColor: const Color(0xFFCCFBF1),
                    label: const Center(
                      child: Text('Create Account', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                    onSelected: (_) => setState(() {
                      _isSignUpMode = true;
                      _errorMsg = null;
                    }),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_isSignUpMode) ...[
              TextField(
                controller: _nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'Full Name',
                  hintText: 'Enter Your Name',
                  prefixIcon: const Icon(Icons.person_outline_rounded),
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Email Address',
                hintText: 'name@example.com',
                prefixIcon: const Icon(Icons.email_outlined),
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _passwordCtrl,
              obscureText: _obscurePassword,
              onSubmitted: (_) => _isSubmitting ? null : _submitAuth(),
              decoration: InputDecoration(
                labelText: 'Password',
                hintText: 'Minimum 6 characters',
                prefixIcon: const Icon(Icons.lock_outline_rounded),
                suffixIcon: IconButton(
                  icon: Icon(_obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                ),
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              icon: _isSubmitting
                  ? const SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Icon(_isSignUpMode ? Icons.person_add_alt_1_rounded : Icons.login_rounded, size: 18),
              label: Text(
                _isSubmitting
                    ? 'Please Wait...'
                    : (_isSignUpMode ? 'Create Account & Save to Cloud' : 'Sign In & Sync Cloud'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              onPressed: _isSubmitting ? null : _submitAuth,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoggedInProfileCard(CloudAuthSession user, DateTime? lastSync) {
    final initial = user.displayName.trim().isNotEmpty
        ? user.displayName.trim().substring(0, 1).toUpperCase()
        : 'P';
    final syncLabel = lastSync != null
        ? 'Last Cloud Sync: ${DateFormat('dd MMM yyyy, hh:mm a').format(lastSync)}'
        : 'Auto-Sync Active on Every Change';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F766E), Color(0xFF0D9488)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 26,
            backgroundColor: Colors.white,
            child: Text(
              initial,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user.displayName,
                  style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                Text(
                  user.email,
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFFCCFBF1)),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    syncLabel,
                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectedPhonesCard() {
    final thisId = CentralServerClient.instance.rawDeviceId;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: CentralServerClient.instance.fetchActiveSessions(),
          builder: (context, snap) {
            final sessions = snap.data ?? const <Map<String, dynamic>>[];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.devices_rounded, size: 18, color: Color(0xFF0D9488)),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Login Devices',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0FDFA),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF99F6E4)),
                      ),
                      child: Text(
                        '${sessions.length} Active',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Both phones can add, edit, or delete alerts, groups & trades and sync automatically.',
                  style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                ),
                if (sessions.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  for (final s in sessions)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Icon(
                            s['install_id'] == thisId ? Icons.smartphone_rounded : Icons.phone_android_rounded,
                            size: 16,
                            color: s['install_id'] == thisId ? const Color(0xFF0D9488) : const Color(0xFF475569),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${s['label'] ?? 'Phone'}${s['install_id'] == thisId ? ' (This Phone)' : ''}',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
                            ),
                          ),
                          if (s['install_id'] != null && s['install_id'] != thisId)
                            TextButton(
                              onPressed: () async {
                                final ok = await CentralServerClient.instance.removeActiveSession(s['install_id'].toString());
                                if (ok && mounted) {
                                  setState(() {
                                    _statusMsg = 'Removed other phone session. A slot is now free.';
                                  });
                                }
                              },
                              child: const Text('Unlink', style: TextStyle(fontSize: 11.5, color: Color(0xFFDC2626))),
                            ),
                        ],
                      ),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildVaultCountsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: FutureBuilder<Map<String, dynamic>>(
          future: ref.read(cloudBackupServiceProvider).exportFullBackupMap(forCloud: true),
          builder: (context, snap) {
            final data = snap.data ?? const <String, dynamic>{};
            final accts = (data['accounts'] as List?)?.length ?? 0;
            final txs = (data['transactions'] as List?)?.length ?? 0;
            final demoMap = data['demo_trading'] as Map?;
            final algoMap = data['algo_trading'] as Map?;
            final demoOpen = (demoMap?['open_positions'] as List?)?.length ?? 0;
            final algoRules = (algoMap?['algo_rules'] as List?)?.length ?? 0;
            final avgs = (data['saved_averages'] as List?)?.length ?? 0;
            final alerts = (data['technical_alerts'] as List?)?.length ?? 0;
            final groups = (data['stock_groups'] as List?)?.length ?? 0;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.cloud_done_outlined, size: 18, color: Color(0xFF0D9488)),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Cloud Saved Data Summary',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                      ),
                    ),
                    Text(
                      '$avgs Avg Saved',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _statTile(
                        icon: Icons.account_balance_wallet_outlined,
                        label: 'Profiles',
                        count: accts,
                        color: const Color(0xFF0D9488),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _statTile(
                        icon: Icons.receipt_long_outlined,
                        label: 'Transactions',
                        count: txs,
                        color: const Color(0xFF0284C7),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _statTile(
                        icon: Icons.candlestick_chart_outlined,
                        label: 'Demo Open',
                        count: demoOpen,
                        color: const Color(0xFF7C3AED),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _statTile(
                        icon: Icons.bolt_rounded,
                        label: 'Algo Rules',
                        count: algoRules,
                        color: const Color(0xFF059669),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _statTile(
                        icon: Icons.notifications_active_outlined,
                        label: 'Alerts',
                        count: alerts,
                        color: const Color(0xFFDC2626),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _statTile(
                        icon: Icons.workspaces_outline,
                        label: 'Groups',
                        count: groups,
                        color: const Color(0xFF4F46E5),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _statTile({
    required IconData icon,
    required String label,
    required int count,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: color),
              const Spacer(),
              Text(
                '$count',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
          ),
        ],
      ),
    );
  }

  Widget _buildSyncActionsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              icon: _isSyncing
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.cloud_upload_outlined, size: 18),
              label: Text(_isSyncing ? 'Syncing to Cloud...' : 'Save & Sync All to Cloud Now'),
              onPressed: (_isSyncing || _isRestoring) ? null : _syncNow,
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: _isRestoring
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.cloud_download_outlined, size: 18),
              label: Text(_isRestoring ? 'Restoring...' : 'Restore Latest from Cloud'),
              onPressed: (_isSyncing || _isRestoring) ? null : _restoreNow,
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: const Text('Sign Out'),
              onPressed: _signOut,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCloudCapabilitiesCard() {
    const items = [
      'Portfolio Profiles, Holdings, Transactions & Tax Lots',
      'Demo Trading Capital, Open Positions & Closed Trades',
      'Average Calculator Saved Positions & News Watchlist',
      'Stock Groups, Technical Alerts, Format & Alert History',
      'Multi-Phone Live Sync & Alerts',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'What Saves Automatically in Supabase Cloud',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 8),
            for (final line in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.check_circle_rounded, size: 15, color: Color(0xFF0D9488)),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(line, style: const TextStyle(fontSize: 12, color: Color(0xFF334155))),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
