import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/sync/cloud_backup_service.dart';
import '../providers/portfolio_providers.dart';
import 'angel_one_settings_screen.dart';

class GoogleBackupScreen extends ConsumerStatefulWidget {
  const GoogleBackupScreen({super.key});

  @override
  ConsumerState<GoogleBackupScreen> createState() => _GoogleBackupScreenState();
}

class _GoogleBackupScreenState extends ConsumerState<GoogleBackupScreen> {
  bool _isBackingUp = false;
  bool _isRestoring = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final restored = await ref.read(cloudBackupServiceProvider).checkAndRestoreIfEmpty();
      if (restored && mounted) {
        _invalidateAllProviders();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Old backup detected! Auto-connected & synced all data.'),
            backgroundColor: Color(0xFF0D9488),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    });
  }

  void _invalidateAllProviders() {
    ref.invalidate(accountsProvider);
    ref.invalidate(holdingsProvider);
    ref.invalidate(portfolioSummaryProvider);
    ref.invalidate(quotesProvider);
    ref.invalidate(googleUserProvider);
    ref.invalidate(lastSyncTimeProvider);
    ref.invalidate(notificationConfigProvider);
  }

  Future<void> _linkGoogleAccountDialog() async {
    final emailCtrl = TextEditingController(text: 'investor@gmail.com');
    final nameCtrl = TextEditingController(text: 'Alpha Trader');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.cloud_done, color: Color(0xFF818CF8)),
            SizedBox(width: 8),
            Text('Connect Google Account', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Link your Google Account to automatically sync and safeguard your portfolios, MTF holdings, and transactions.',
              style: TextStyle(fontSize: 13.5),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Display Name',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.person),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: emailCtrl,
              decoration: const InputDecoration(
                labelText: 'Google Email ID',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.email),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.check),
            label: const Text('Connect & Sync'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );

    if (confirmed == true && emailCtrl.text.trim().isNotEmpty) {
      final syncService = ref.read(cloudBackupServiceProvider);
      await syncService.linkGoogleAccount(emailCtrl.text.trim(), nameCtrl.text.trim());
      await syncService.syncToGoogleCloud();
      ref.invalidate(googleUserProvider);
      ref.invalidate(lastSyncTimeProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Connected to Google Account (${emailCtrl.text.trim()})')),
        );
      }
    }
  }

  Future<void> _backupNow() async {
    setState(() {
      _isBackingUp = true;
      _statusMessage = 'Securing accounts, stocks, demo trading, and averages...';
    });

    final syncService = ref.read(cloudBackupServiceProvider);
    final filePath = await syncService.saveBackupToFile();
    await syncService.syncToGoogleCloud();

    ref.invalidate(lastSyncTimeProvider);

    setState(() {
      _isBackingUp = false;
      _statusMessage = filePath != null
          ? 'Backup saved to Downloads/Progress Plus/progress_plus.json (Accounts, Holdings, Demo Trading & Averages secured!)'
          : 'Backup snapshot saved locally on device.';
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_statusMessage!),
          duration: const Duration(seconds: 5),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF0D9488),
        ),
      );
    }
  }

  Future<void> _restoreNow() async {
    final syncService = ref.read(cloudBackupServiceProvider);

    // 1. Check storage permission first
    final hasPerm = await syncService.hasStoragePermission();
    if (!hasPerm) {
      if (!mounted) return;
      final accept = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.folder_special_rounded, color: Color(0xFF0D9488), size: 24),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Storage Permission Required',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          content: const Text(
            'Progress View requires storage permission to locate and restore your backup files from your device Downloads folder.\n\nPlease accept and grant storage permission to continue.',
            style: TextStyle(fontSize: 14, color: Color(0xFF334155), height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0D9488)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Accept & Grant'),
            ),
          ],
        ),
      );

      if (accept != true) return;
      await syncService.requestStoragePermission();
    }

    if (!mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.cloud_download_rounded, color: Color(0xFF0D9488), size: 24),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Restore Portfolio',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
        content: const Text(
          'This will restore your trading accounts, stock holdings, demo trading (positions & history), and average calculations from your latest backup file or snapshot.',
          style: TextStyle(fontSize: 14, color: Color(0xFF334155)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Restore Portfolio'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() {
      _isRestoring = true;
      _statusMessage = 'Checking device backup vault and Downloads...';
    });

    var result = await syncService.restoreFromLocalBackup();

    // If automatic MediaStore/File restore found nothing (e.g., permission denied on Android 11+), open native File Picker (SAF)
    if (!result.success && mounted) {
      final pickRes = await syncService.pickAndRestoreFromFile();
      if (pickRes.success) {
        result = pickRes;
      }
    }

    if (result.success) {
      // Save fresh MediaStore backup owned by this install so future auto-sync stays connected
      await syncService.saveBackupToFile();
    }

    _invalidateAllProviders();

    setState(() {
      _isRestoring = false;
      _statusMessage = result.message;
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message),
          duration: const Duration(seconds: 5),
          behavior: SnackBarBehavior.floating,
          backgroundColor: result.success ? const Color(0xFF0D9488) : const Color(0xFFEF4444),
        ),
      );
    }
  }

  Future<void> _showJsonExportDialog() async {
    final syncService = ref.read(cloudBackupServiceProvider);
    final jsonStr = await syncService.exportBackupJson();

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Offline JSON Backup', style: TextStyle(fontWeight: FontWeight.bold)),
        content: SizedBox(
          width: double.maxFinite,
          height: 250,
          child: SingleChildScrollView(
            child: SelectableText(
              jsonStr,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copy JSON'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: jsonStr));
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Backup JSON copied to clipboard!')),
              );
            },
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showJsonImportDialog() async {
    final textCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.file_download_outlined, color: Color(0xFF0D9488), size: 22),
            SizedBox(width: 8),
            Text('Import JSON Backup', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Paste your progress_plus.json content below to restore all accounts, stocks, demo trading & averages:',
              style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: textCtrl,
              maxLines: 7,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: const InputDecoration(
                hintText: 'Paste progress_plus.json content here...',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0D9488)),
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Restore Now'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );

    if (confirmed == true && textCtrl.text.trim().isNotEmpty) {
      final syncService = ref.read(cloudBackupServiceProvider);
      final result = await syncService.importBackupJson(textCtrl.text.trim());

      ref.invalidate(accountsProvider);
      ref.invalidate(holdingsProvider);
      ref.invalidate(portfolioSummaryProvider);
      ref.invalidate(quotesProvider);
      ref.invalidate(lastSyncTimeProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.message),
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            backgroundColor: result.success ? const Color(0xFF0D9488) : const Color(0xFFEF4444),
          ),
        );
      }
    }
  }

  String _maskWithStars(String str) {
    if (str.isEmpty) return '****';
    if (str.length <= 4) return '****';
    final visiblePrefix = str.length >= 6 ? 4 : 2;
    return '${str.substring(0, visiblePrefix)}****${str.substring(str.length - 2)}';
  }

  @override
  Widget build(BuildContext context) {
    final googleUserAsync = ref.watch(googleUserProvider);
    final lastSyncAsync = ref.watch(lastSyncTimeProvider);
    final angelConfig = ref.watch(priceServiceProvider).angelOne.config;

    final user = googleUserAsync.valueOrNull;
    final lastSync = lastSyncAsync.valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Google Cloud Backup & Sync', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1. Unified Google Drive Cloud Sync Card (Top - Colored Header, Single-Line Title)
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFFF5F7FF),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: user != null
                    ? const Color(0xFF059669).withValues(alpha: 0.35)
                    : const Color(0xFF4F46E5).withValues(alpha: 0.38),
                width: 1.2,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
                  decoration: BoxDecoration(
                    color: user != null ? const Color(0xFF047857) : const Color(0xFF4338CA),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        user != null ? Icons.cloud_done_rounded : Icons.cloud_sync_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Google Drive Cloud Sync',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          user != null ? 'Connected' : '1h Auto',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (user != null) ...[
                        Text(
                          user.email.contains('@') ? '${user.displayName} (${user.email})' : user.email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF047857),
                          ),
                        ),
                        const SizedBox(height: 5),
                      ],
                      const Text(
                        'Automatically backs up your trading accounts, holdings, demo trades & averages every hour for instant restore on any phone.',
                        style: TextStyle(fontSize: 12.8, color: Color(0xFF475569), height: 1.4),
                      ),
                      const SizedBox(height: 12),
                      if (user == null)
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF4338CA),
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                icon: const Icon(Icons.login_rounded, size: 18),
                                label: const Text('Connect Drive', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                onPressed: _linkGoogleAccountDialog,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: const Color(0xFF4338CA),
                                  side: const BorderSide(color: Color(0xFF4338CA), width: 1.1),
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                icon: const Icon(Icons.sync_rounded, size: 17),
                                label: const Text('Sync', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                onPressed: _isBackingUp ? null : _backupNow,
                              ),
                            ),
                          ],
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF047857),
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                icon: const Icon(Icons.sync_rounded, size: 18),
                                label: const Text('Sync Now', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                onPressed: _isBackingUp ? null : _backupNow,
                              ),
                            ),
                            const SizedBox(width: 10),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                backgroundColor: Colors.white,
                                side: const BorderSide(color: Color(0xFFFCA5A5)),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              onPressed: () async {
                                await ref.read(cloudBackupServiceProvider).unlinkGoogleAccount();
                                ref.invalidate(googleUserProvider);
                              },
                              child: const Text('Disconnect', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold, fontSize: 12.5)),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 2. Local Device Backup Card (Middle - Distinct Style)
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDFA),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF0D9488).withValues(alpha: 0.38), width: 1.2),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  decoration: const BoxDecoration(
                    color: Color(0xFF0F766E),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.save_alt_rounded, color: Colors.white, size: 20),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Local Device Backup',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Never Lost',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFCCFBF1)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.history_rounded, size: 16, color: Color(0xFF0D9488)),
                            const SizedBox(width: 6),
                            const Text(
                              'Last Sync',
                              style: TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                '➔',
                                style: TextStyle(fontSize: 13, color: Color(0xFF0D9488), fontWeight: FontWeight.bold),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                lastSync != null
                                    ? '${lastSync.day.toString().padLeft(2, '0')}-${lastSync.month.toString().padLeft(2, '0')}-${lastSync.year}  ${lastSync.hour.toString().padLeft(2, '0')}:${lastSync.minute.toString().padLeft(2, '0')}'
                                    : 'Auto-saved every 1 hour',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF0D9488),
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              icon: _isBackingUp
                                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Icon(Icons.cloud_upload_outlined, size: 18),
                              label: const Text('Backup', style: TextStyle(fontWeight: FontWeight.bold)),
                              onPressed: _isBackingUp ? null : _backupNow,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: const Color(0xFF0F766E),
                                side: const BorderSide(color: Color(0xFF0D9488), width: 1.2),
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              icon: _isRestoring
                                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.cloud_download_outlined, size: 18),
                              label: const Text('Restore', style: TextStyle(fontWeight: FontWeight.bold)),
                              onPressed: _isRestoring ? null : _restoreNow,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 3. Angel One SmartAPI Details (Last - Colored Header Bar Matching Above Cards)
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFFFFF7ED),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFEA580C).withValues(alpha: 0.35), width: 1.2),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
                  decoration: const BoxDecoration(
                    color: Color(0xFFD84315),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.account_balance_outlined, color: Colors.white, size: 20),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Angel One SmartAPI',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.white),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check_circle, size: 11.5, color: Colors.white),
                            SizedBox(width: 4),
                            Text(
                              'Active',
                              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFED7AA)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Client ID', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                                  const SizedBox(height: 2),
                                  Text(
                                    _maskWithStars(angelConfig.clientId),
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A), letterSpacing: 0.5),
                                  ),
                                ],
                              ),
                            ),
                            Container(width: 1, height: 28, color: const Color(0xFFCBD5E1)),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('API Key', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                                  const SizedBox(height: 2),
                                  Text(
                                    _maskWithStars(angelConfig.apiKey),
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A), letterSpacing: 0.5),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 11),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFFD84315),
                            side: const BorderSide(color: Color(0xFFD84315), width: 1.1),
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.settings_outlined, size: 16),
                          label: const Text('Configure Angel One SmartAPI', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const AngelOneSettingsScreen()),
                            ).then((_) {
                              if (mounted) setState(() {});
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
