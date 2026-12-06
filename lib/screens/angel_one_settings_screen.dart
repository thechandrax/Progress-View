import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/security/totp_generator.dart';
import '../core/sync/central_server_client.dart';
import '../core/sync/fcm_push_service.dart';
import '../data/services/angel_one_service.dart';
import '../providers/portfolio_providers.dart';
import 'cloud_account_screen.dart';

class AngelOneSettingsScreen extends ConsumerStatefulWidget {
  const AngelOneSettingsScreen({super.key});

  @override
  ConsumerState<AngelOneSettingsScreen> createState() =>
      _AngelOneSettingsScreenState();
}

class _AngelOneSettingsScreenState extends ConsumerState<AngelOneSettingsScreen> {
  late TextEditingController _apiKeyCtrl;
  late TextEditingController _clientIdCtrl;
  late TextEditingController _passwordCtrl;
  late TextEditingController _totpSecretCtrl;
  late TextEditingController _serverUrlCtrl;
  late bool _isEnabled;

  bool _centralEnabled = false;
  bool _isTestingServer = false;
  bool _isPushingSync = false;
  bool _isPullingSync = false;
  bool _isSendingTestPush = false;
  CentralServerHealth? _serverHealth;

  bool _isTesting = false;
  bool _isSyncing = false;
  bool _batteryIgnored = true;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    final angel = ref.read(priceServiceProvider).angelOne;
    _apiKeyCtrl = TextEditingController(text: angel.config.apiKey);
    _clientIdCtrl = TextEditingController(text: angel.config.clientId);
    _passwordCtrl = TextEditingController(text: angel.config.password);
    _totpSecretCtrl = TextEditingController(text: angel.config.totpSecret);
    _serverUrlCtrl = TextEditingController();
    _isEnabled = angel.config.isEnabled;

    angel.loadConfigFromPrefs().then((_) {
      if (mounted) {
        setState(() {
          _apiKeyCtrl.text = angel.config.apiKey;
          _clientIdCtrl.text = angel.config.clientId;
          _passwordCtrl.text = angel.config.password;
          _totpSecretCtrl.text = angel.config.totpSecret;
          _isEnabled = angel.config.isEnabled;
        });
      }
    });
    CentralServerClient.instance.ensureLoaded().then((_) {
      if (mounted) {
        setState(() {
          _centralEnabled = CentralServerClient.instance.isEnabled;
          _serverUrlCtrl.text = CentralServerClient.instance.serverUrl;
        });
      }
    });
    _refreshBatteryStatus();
  }

  Future<void> _refreshBatteryStatus() async {
    final ignored = await ref.read(technicalAlertServiceProvider).isBatteryOptimizationIgnored();
    if (mounted) {
      setState(() => _batteryIgnored = ignored);
    }
  }

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _clientIdCtrl.dispose();
    _passwordCtrl.dispose();
    _totpSecretCtrl.dispose();
    _serverUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveCentralServerSettings({
    bool showToast = true,
    bool syncNative = false,
  }) async {
    await CentralServerClient.instance.saveSettings(
      enabled: _centralEnabled,
      url: _serverUrlCtrl.text,
    );
    if (syncNative) {
      await ref.read(technicalAlertServiceProvider).syncToNative(
            angelOne: ref.read(priceServiceProvider).angelOne,
          );
    }
    if (mounted) {
      setState(() {
        _serverUrlCtrl.text = CentralServerClient.instance.serverUrl;
      });
      if (showToast) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _centralEnabled
                  ? 'Central Server enabled (${CentralServerClient.instance.serverUrl})'
                  : 'Central Server disabled — using direct device feeds',
            ),
            backgroundColor: const Color(0xFF4F46E5),
          ),
        );
      }
    }
  }

  Future<void> _testCentralServer() async {
    await _saveCentralServerSettings(showToast: false);
    if (CentralServerClient.instance.fcmToken.isEmpty) {
      await FcmPushService.instance.refreshToken();
    }
    setState(() => _isTestingServer = true);
    final health = await CentralServerClient.instance.testHealth(_serverUrlCtrl.text);
    if (mounted) {
      setState(() {
        _isTestingServer = false;
        _serverHealth = health;
      });
    }
  }

  Future<void> _pushSyncToServer() async {
    await _saveCentralServerSettings(showToast: false);
    if (CentralServerClient.instance.fcmToken.isEmpty) {
      await FcmPushService.instance.refreshToken();
    }
    setState(() => _isPushingSync = true);
    final ok = CentralServerClient.instance.isLoggedIn
        ? await ref.read(cloudBackupServiceProvider).syncFullSnapshotToCloud()
        : await ref.read(technicalAlertServiceProvider).syncToCentralServer(
              angelOne: ref.read(priceServiceProvider).angelOne,
            );
    if (mounted) {
      setState(() => _isPushingSync = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Groups, Alerts & Settings synced to Central Server!'
                : 'Sync failed — check Server URL and toggle ON.',
          ),
          backgroundColor: ok ? const Color(0xFF0D9488) : const Color(0xFFDC2626),
        ),
      );
    }
  }

  Future<void> _sendTestPush() async {
    await _saveCentralServerSettings(showToast: false);
    if (CentralServerClient.instance.fcmToken.isEmpty) {
      await FcmPushService.instance.refreshToken();
    }
    setState(() => _isSendingTestPush = true);
    await ref.read(technicalAlertServiceProvider).syncToCentralServer(
          angelOne: ref.read(priceServiceProvider).angelOne,
        );
    final res = await CentralServerClient.instance.sendTestPush(_serverUrlCtrl.text);
    if (mounted) {
      setState(() => _isSendingTestPush = false);
      final ok = res['ok'] == true;
      final fcmSent = res['fcm_push_sent'] == true;
      final hasTok = res['has_fcm_token'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? (fcmSent
                    ? 'Test FCM Push & Live Alert sent! Check notification bar.'
                    : hasTok
                        ? 'Live WS Alert sent (FCM returned false — check Firebase key).'
                        : 'Live WS Alert sent (Phone FCM token still pending).')
                : 'Test Push failed: ${res['error'] ?? 'Check server connection'}',
          ),
          backgroundColor: ok
              ? (fcmSent ? const Color(0xFF0D9488) : const Color(0xFFD97706))
              : const Color(0xFFDC2626),
        ),
      );
    }
  }

  Future<void> _pullFromServer() async {
    await _saveCentralServerSettings(showToast: false);
    setState(() => _isPullingSync = true);
    final ok = await ref.read(technicalAlertServiceProvider).pullFromCentralServer(
          angelOne: ref.read(priceServiceProvider).angelOne,
        );
    if (ok) {
      ref.invalidate(technicalAlertsProvider);
      ref.invalidate(stockGroupsProvider);
      ref.invalidate(technicalAlertHistoryProvider);
      ref.invalidate(technicalBgMonitorEnabledProvider);
      ref.invalidate(technicalMarketHoursOnlyProvider);
      ref.invalidate(technicalZeroFakeGuardEnabledProvider);
    }
    if (mounted) {
      setState(() => _isPullingSync = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Restored Groups, Alerts & History from Central Server!'
                : 'No cloud backup found for this Device ID yet.',
          ),
          backgroundColor: ok ? const Color(0xFF0D9488) : const Color(0xFFD97706),
        ),
      );
    }
  }

  Future<void> _saveConfig() async {
    final newConfig = AngelOneConfig(
      apiKey: _apiKeyCtrl.text.trim(),
      clientId: _clientIdCtrl.text.trim(),
      password: _passwordCtrl.text.trim(),
      totpSecret: _totpSecretCtrl.text.trim(),
      isEnabled: _isEnabled,
    );
    final angel = ref.read(priceServiceProvider).angelOne;
    await angel.saveConfigToPrefs(newConfig);
    await ref.read(technicalAlertServiceProvider).syncToNative(angelOne: angel);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Angel One configuration saved locally!'),
          backgroundColor: Color(0xFF0D9488),
        ),
      );
    }
  }

  Future<void> _testLogin() async {
    await _saveConfig();
    setState(() {
      _isTesting = true;
      _statusMsg = 'Generating TOTP and testing session...';
    });

    final angel = ref.read(priceServiceProvider).angelOne;
    final ok = await angel.login();

    setState(() {
      _isTesting = false;
      if (ok) {
        final totp = TotpGenerator.generate(angel.config.totpSecret);
        _statusMsg = 'SUCCESS: Authenticated with Angel One!\nCurrent TOTP: $totp';
      } else {
        _statusMsg = 'ERROR: Angel One login failed. Please check credentials.';
      }
    });
  }

  Future<void> _syncAngelTokens() async {
    setState(() {
      _isSyncing = true;
      _statusMsg = 'Downloading official Angel One Scrip Master JSON...';
    });

    try {
      final instruments = await ref.read(priceServiceProvider).syncAngelOneScripMaster();
      if (instruments.isNotEmpty) {
        final count = await ref.read(repoProvider).bulkUpsertInstruments(instruments);
        setState(() {
          _isSyncing = false;
          _statusMsg = 'SUCCESS: Synced $count Indian stocks & Angel tokens into database!';
        });
      } else {
        setState(() {
          _isSyncing = false;
          _statusMsg = 'Failed to download Angel One Scrip Master.';
        });
      }
    } catch (e) {
      setState(() {
        _isSyncing = false;
        _statusMsg = 'Error during sync: $e';
      });
    }
  }

  Widget _buildToggleSwitch({required bool value, required ValueChanged<bool> onChanged}) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeInOut,
        width: 44,
        height: 24,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: value ? const Color(0xFF0D9488) : const Color(0xFFCBD5E1),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 18,
            height: 18,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(color: Color(0x28000000), blurRadius: 2.5, offset: Offset(0, 1)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final alerts = ref.watch(technicalAlertsProvider).valueOrNull ?? [];
    final activeCount = alerts.where((a) => a.enabled).length;
    final bgEnabled = ref.watch(technicalBgMonitorEnabledProvider).valueOrNull ?? true;
    final localScannerEnabled = ref.watch(technicalLocalScannerEnabledProvider).valueOrNull ?? false;
    final marketHoursOnly = ref.watch(technicalMarketHoursOnlyProvider).valueOrNull ?? true;
    final zeroFakeGuard = ref.watch(technicalZeroFakeGuardEnabledProvider).valueOrNull ?? true;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Angel One SmartAPI', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Moved from Premium Alert top banner: Background Alert Monitor & Market Hours Controls
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDFA),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF0D9488).withValues(alpha: 0.35)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  color: const Color(0xFF0F766E),
                  child: Row(
                    children: [
                      const Icon(Icons.sensors_rounded, color: Colors.white, size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Angel One 1m Alert Monitor',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '$activeCount Active',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Background Alerts & Group Scanner (App Closed)',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F172A)),
                                ),
                                Text(
                                  _centralEnabled
                                      ? 'Cloud 24/7 scanner on Railway + FCM push'
                                      : (_isEnabled
                                          ? 'SmartAPI live 1m/3m/1D multi-TF scanner'
                                          : 'SmartAPI disabled — using fallback feed'),
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          _buildToggleSwitch(
                            value: bgEnabled,
                            onChanged: (val) async {
                              await ref.read(technicalAlertServiceProvider).setBackgroundMonitorEnabled(
                                    val,
                                    angelOne: ref.read(priceServiceProvider).angelOne,
                                  );
                              ref.invalidate(technicalBgMonitorEnabledProvider);
                            },
                          ),
                        ],
                      ),
                      const Divider(height: 16, color: Color(0xFFCCFBF1)),
                      Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Local Phone Scanner (On-Device Angel One)',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F172A)),
                                ),
                                Text(
                                  'Keep OFF when Central Server is ON to avoid duplicate alerts',
                                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          _buildToggleSwitch(
                            value: localScannerEnabled,
                            onChanged: (val) async {
                              await ref.read(technicalAlertServiceProvider).setLocalPhoneScannerEnabled(
                                    val,
                                    angelOne: ref.read(priceServiceProvider).angelOne,
                                  );
                              ref.invalidate(technicalLocalScannerEnabledProvider);
                            },
                          ),
                        ],
                      ),
                      const Divider(height: 16, color: Color(0xFFCCFBF1)),
                      Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'NSE Market Hours Only',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F172A)),
                                ),
                                Text(
                                  'Auto-runs Mon–Fri 09:15 AM – 03:30 PM IST',
                                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          _buildToggleSwitch(
                            value: marketHoursOnly,
                            onChanged: (val) async {
                              await ref.read(technicalAlertServiceProvider).setMarketHoursOnly(
                                    val,
                                    angelOne: ref.read(priceServiceProvider).angelOne,
                                  );
                              ref.invalidate(technicalMarketHoursOnlyProvider);
                            },
                          ),
                        ],
                      ),
                      const Divider(height: 16, color: Color(0xFFCCFBF1)),
                      Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Zero Fake Alert Guard (Candle Close)',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F172A)),
                                ),
                                Text(
                                  'Waits for confirmed candle close & warmup so mid-bar wick spikes never fake-trigger',
                                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          _buildToggleSwitch(
                            value: zeroFakeGuard,
                            onChanged: (val) async {
                              await ref.read(technicalAlertServiceProvider).setZeroFakeGuardEnabled(
                                    val,
                                    angelOne: ref.read(priceServiceProvider).angelOne,
                                  );
                              ref.invalidate(technicalZeroFakeGuardEnabledProvider);
                              ref.invalidate(technicalAlertsProvider);
                            },
                          ),
                        ],
                      ),
                      if (bgEnabled && !_batteryIgnored) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: const Color(0xFFD97706),
                              side: const BorderSide(color: Color(0xFFF59E0B)),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.battery_saver_rounded, size: 16),
                            label: const Text(
                              'Allow Unrestricted Battery for Background Scanner',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                            ),
                            onPressed: () async {
                              await ref.read(technicalAlertServiceProvider).requestIgnoreBatteryOptimizations();
                              await Future.delayed(const Duration(seconds: 1));
                              _refreshBatteryStatus();
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Central Market & Alert Server Card (FastAPI + Binance WS + SmartAPI + Supabase/FCM)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF4F46E5).withValues(alpha: 0.3)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  color: const Color(0xFF4338CA),
                  child: Row(
                    children: [
                      const Icon(Icons.cloud_sync_rounded, color: Colors.white, size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Central Market & Alert Server',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          _centralEnabled ? 'Enabled' : 'Local Mode',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Use Central Server Feed & Cloud Sync',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F172A)),
                                ),
                                Text(
                                  'Binance WS + SmartAPI + US Cache + Supabase/FCM',
                                  style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                ),
                              ],
                            ),
                          ),
                          _buildToggleSwitch(
                            value: _centralEnabled,
                            onChanged: (val) {
                              setState(() => _centralEnabled = val);
                              _saveCentralServerSettings(syncNative: true);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Consumer(
                        builder: (context, ref, _) {
                          final authUser = ref.watch(cloudAuthUserProvider).valueOrNull;
                          return InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const CloudAccountScreen()),
                            ),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: authUser != null ? const Color(0xFF0D9488) : const Color(0xFFC7D2FE),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    authUser != null ? Icons.verified_user_rounded : Icons.login_rounded,
                                    size: 16,
                                    color: authUser != null ? const Color(0xFF0D9488) : const Color(0xFF4F46E5),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      authUser != null
                                          ? 'Signed in: ${authUser.displayName} (${authUser.email})'
                                          : 'Sign In / Create Cloud Account (Sync Across Phones)',
                                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                                    ),
                                  ),
                                  const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF64748B)),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _serverUrlCtrl,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: 'FastAPI Server URL',
                          hintText: 'http://192.168.1.10:8000 or Render URL',
                          filled: true,
                          fillColor: Colors.white,
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      if (_serverHealth != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: _serverHealth!.reachable ? const Color(0xFFECFDF5) : const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _serverHealth!.reachable ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                            ),
                          ),
                          child: Text(
                            _serverHealth!.reachable
                                ? 'Connected • Storage: ${_serverHealth!.storage} • Binance WS: ${_serverHealth!.binanceWsConnected ? 'Live (${_serverHealth!.binancePairsCount})' : 'Warming'} • SmartAPI: ${_serverHealth!.angelAuthenticated ? 'Active' : 'Fallback'} • FCM Server: ${_serverHealth!.fcmConfigured ? 'Ready' : 'WS Only'} • Phone Token: ${CentralServerClient.instance.fcmToken.isNotEmpty ? 'Active' : 'Pending'}'
                                : 'Unreachable: ${_serverHealth!.error ?? 'Check Wi-Fi & server port'}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _serverHealth!.reachable ? const Color(0xFF065F46) : const Color(0xFF991B1B),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: _isTestingServer
                                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.wifi_tethering_rounded, size: 16),
                              label: const Text('Test', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              onPressed: _isTestingServer ? null : _testCentralServer,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF4F46E5)),
                              icon: _isPushingSync
                                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Icon(Icons.cloud_upload_outlined, size: 16),
                              label: const Text('Push Sync', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              onPressed: _isPushingSync ? null : _pushSyncToServer,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: _isPullingSync
                                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.cloud_download_outlined, size: 16),
                              label: const Text('Pull', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              onPressed: _isPullingSync ? null : _pullFromServer,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF0F766E),
                            side: const BorderSide(color: Color(0xFF99F6E4)),
                            backgroundColor: const Color(0xFFF0FDFA),
                          ),
                          icon: _isSendingTestPush
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.notifications_active_outlined, size: 16),
                          label: const Text(
                            'Send Test Alert Notification (Verify Push + WS)',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                          onPressed: _isSendingTestPush ? null : _sendTestPush,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Banner
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.2)),
            ),
            child: Row(
              children: [
                Icon(Icons.flash_on, color: Theme.of(context).colorScheme.primary, size: 28),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Connects directly to your Angel One account for real-time NSE/BSE institutional quotes.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          SwitchListTile(
            title: const Text('Enable Angel One SmartAPI Feed', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: const Text('Uses Angel One as primary live quote source'),
            value: _isEnabled,
            onChanged: (v) {
              setState(() => _isEnabled = v);
              _saveConfig();
            },
          ),

          const Divider(),

          TextField(
            controller: _clientIdCtrl,
            decoration: const InputDecoration(
              labelText: 'Client ID',
              hintText: 'e.g. AAAH381600',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),

          TextField(
            controller: _apiKeyCtrl,
            decoration: const InputDecoration(
              labelText: 'SmartAPI Key',
              hintText: 'e.g. ogfeqDfe',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),

          TextField(
            controller: _passwordCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Trading PIN / Password',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),

          TextField(
            controller: _totpSecretCtrl,
            decoration: const InputDecoration(
              labelText: 'TOTP Secret Key',
              hintText: 'e.g. P7HUOXRDLEXJMXXRYDMXFBOB6I',
              border: OutlineInputBorder(),
            ),
          ),

          const SizedBox(height: 16),

          if (_statusMsg != null)
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _statusMsg!.contains('SUCCESS')
                    ? Colors.green.withValues(alpha: 0.1)
                    : Colors.red.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _statusMsg!.contains('SUCCESS') ? Colors.green : Colors.red,
                ),
              ),
              child: Text(
                _statusMsg!,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _statusMsg!.contains('SUCCESS') ? Colors.green.shade800 : Colors.red.shade800,
                ),
              ),
            ),

          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  icon: _isTesting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.check_circle_outline, size: 18),
                  label: Text(_isTesting ? 'Testing...' : 'Test Login'),
                  onPressed: _isTesting ? null : _testLogin,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  icon: _isSyncing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync, size: 18),
                  label: Text(_isSyncing ? 'Syncing...' : 'Sync Tokens'),
                  onPressed: _isSyncing ? null : _syncAngelTokens,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
