import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/notifications/alert_notification_service.dart';
import '../data/nse_directory.dart';
import '../models/news_article.dart';
import '../providers/portfolio_providers.dart';
import '../widgets/confirm_delete_dialog.dart';

class NewsScreen extends ConsumerStatefulWidget {
  const NewsScreen({super.key});

  /// Formats dynamic relative age + exact local published time (newest news clarity).
  static String formatDynamicTime(DateTime publishedAt, {DateTime? now}) {
    final refNow = now ?? DateTime.now();
    final localDt = publishedAt.toLocal();
    final rawDiff = refNow.difference(localDt);
    final diff = rawDiff.isNegative ? Duration.zero : rawDiff;

    final String rel;
    if (diff.inSeconds < 45) {
      rel = 'Just now';
    } else if (diff.inMinutes < 60) {
      rel = '${diff.inMinutes}m ago';
    } else if (diff.inHours < 24) {
      final hrs = diff.inHours;
      final mins = diff.inMinutes % 60;
      rel = mins == 0 ? '${hrs}h ago' : '${hrs}h ${mins}m ago';
    } else {
      rel = '${diff.inDays}d ago';
    }

    final hour24 = localDt.hour;
    final period = hour24 >= 12 ? 'PM' : 'AM';
    final hour12 = (hour24 % 12 == 0) ? 12 : (hour24 % 12);
    final minStr = localDt.minute.toString().padLeft(2, '0');
    final clock = '$hour12:$minStr $period';

    final isToday = localDt.year == refNow.year &&
        localDt.month == refNow.month &&
        localDt.day == refNow.day;
    if (isToday) {
      return '$rel • $clock';
    }
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '$rel • ${localDt.day} ${months[localDt.month - 1]}, $clock';
  }

  @override
  ConsumerState<NewsScreen> createState() => _NewsScreenState();
}

class _NewsScreenState extends ConsumerState<NewsScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCategory = 'All';
  String _selectedSource = 'All';
  String _sentimentFilter = 'ALL';
  bool _onlyPortfolio = false;
  bool _onlyWatchlist = false;
  bool _forceRefresh = false;
  DateTime _now = DateTime.now();
  Timer? _clockTimer;
  Timer? _feedTimer;

  @override
  void initState() {
    super.initState();
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      // Tick every 15s so side timestamps ("Just now", "5m ago • 11:12 PM") stay dynamically updated
      _clockTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (mounted) {
          setState(() => _now = DateTime.now());
        }
      });
      // Auto-sync live market feeds every 2 minutes so newest headlines rise to top
      _feedTimer = Timer.periodic(const Duration(minutes: 2), (_) {
        if (mounted) {
          ref.invalidate(newsArticlesProvider);
        }
      });
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _feedTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Color _getSourceColor(String source) {
    final s = source.toLowerCase();
    if (s.contains('scanx')) return const Color(0xFF0D9488); // Teal
    if (s.contains('economic') || s.contains('et')) return const Color(0xFFDC2626); // Crimson
    if (s.contains('zee')) return const Color(0xFFEA580C); // Orange
    if (s.contains('moneycontrol')) return const Color(0xFF2563EB); // Royal Blue
    if (s.contains('livemint') || s.contains('mint')) return const Color(0xFFD97706); // Amber
    if (s.contains('business standard')) return const Color(0xFF1E3A8A); // Deep Blue
    if (s.contains('reuters') || s.contains('bloomberg')) return const Color(0xFF475569); // Slate
    if (s.contains('hindu') || s.contains('businessline')) return const Color(0xFF059669); // Emerald
    return const Color(0xFF4F46E5); // Indigo
  }

  void _openArticleDetail(BuildContext context, NewsArticle article) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final isBullish = article.sentiment == 'BULLISH';
        final isBearish = article.sentiment == 'BEARISH';
        final srcColor = _getSourceColor(article.source);

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: srcColor.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: srcColor.withOpacity(0.4)),
                    ),
                    child: Text(
                      article.source,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: srcColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      article.category,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: isBullish
                          ? const Color(0xFF10B981).withOpacity(0.15)
                          : isBearish
                              ? const Color(0xFFEF4444).withOpacity(0.15)
                              : const Color(0xFF94A3B8).withOpacity(0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      article.sentiment,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: isBullish
                            ? const Color(0xFF10B981)
                            : isBearish
                                ? const Color(0xFFEF4444)
                                : const Color(0xFF64748B),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                article.title,
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.bold,
                  height: 1.35,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.schedule_rounded, size: 13.5, color: Color(0xFF0D9488)),
                  const SizedBox(width: 5),
                  Text(
                    NewsScreen.formatDynamicTime(article.publishedAt, now: _now),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0D9488),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                article.description,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: Color(0xFF334155),
                ),
              ),
              if (article.relatedSymbols.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Impacted Stock Symbols:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: article.relatedSymbols.map((s) {
                    return Chip(
                      label: Text(s, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5)),
                      backgroundColor: const Color(0xFFE0F2FE),
                      side: const BorderSide(color: Color(0xFFBAE6FD)),
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWideShortSwitch({
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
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
                BoxShadow(
                  color: Color(0x28000000),
                  blurRadius: 2.5,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSettingToggleRow({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    double titleFontSize = 13.5,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: titleFontSize,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  if (subtitle != null && subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            _buildWideShortSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }

  void _openWatchlistManagerModal(BuildContext context, NotificationConfig initialConfig) {
    final stockSearchCtrl = TextEditingController();
    NotificationConfig liveConfig = initialConfig;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final q = stockSearchCtrl.text.trim().toUpperCase();
            final searchMatches = q.isEmpty
                ? <NseMasterStock>[]
                : kAllNseStocks
                    .where((s) => s.symbol.contains(q) || s.name.toUpperCase().contains(q))
                    .take(8)
                    .toList();

            final allWatchlist = liveConfig.allWatchlistSymbols.toList()..sort();

            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.76,
              maxChildSize: 0.94,
              minChildSize: 0.45,
              builder: (context, scrollCtrl) {
                return ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.bookmarks_rounded, color: Color(0xFF0D9488), size: 22),
                            SizedBox(width: 8),
                            Text(
                              'Watchlist Manager',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5),
                            ),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Search & Add Stock to Watchlist
                    const Text(
                      'Add Stock to Watchlist',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: stockSearchCtrl,
                      onChanged: (_) => setModalState(() {}),
                      textCapitalization: TextCapitalization.characters,
                      style: const TextStyle(fontSize: 13.5),
                      decoration: InputDecoration(
                        hintText: 'Search Stock Symbol or Company...',
                        hintStyle: TextStyle(fontSize: 12.5, color: Colors.grey.shade400),
                        prefixIcon: const Icon(Icons.search, size: 19, color: Color(0xFF0D9488)),
                        suffixIcon: q.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 17),
                                onPressed: () {
                                  stockSearchCtrl.clear();
                                  setModalState(() {});
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        contentPadding: const EdgeInsets.symmetric(vertical: 11),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                      ),
                    ),

                    if (q.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      if (searchMatches.isEmpty)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.add_circle_outline, color: Color(0xFF0D9488), size: 20),
                          title: Text('Add "$q" to Watchlist', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          onTap: () async {
                            await ref.read(alertNotificationServiceProvider).addToWatchlist(q);
                            final updatedWatch = Set<String>.from(liveConfig.allWatchlistSymbols)..add(q);
                            final updatedMon = Set<String>.from(liveConfig.monitoredSymbols)..add(q);
                            liveConfig = liveConfig.copyWith(monitoredSymbols: updatedMon, watchlistSymbols: updatedWatch);
                            ref.invalidate(notificationConfigProvider);
                            stockSearchCtrl.clear();
                            setModalState(() {});
                          },
                        )
                      else
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            children: searchMatches.map((s) {
                              final alreadyAdded = liveConfig.allWatchlistSymbols.contains(s.symbol);
                              return ListTile(
                                dense: true,
                                title: Text(s.symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                subtitle: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                                trailing: alreadyAdded
                                    ? TextButton.icon(
                                        onPressed: () async {
                                          await ref.read(alertNotificationServiceProvider).removeFromWatchlist(s.symbol);
                                          final updatedWatch = Set<String>.from(liveConfig.allWatchlistSymbols)..remove(s.symbol);
                                          final updatedMon = Set<String>.from(liveConfig.monitoredSymbols)..remove(s.symbol);
                                          liveConfig = liveConfig.copyWith(monitoredSymbols: updatedMon, watchlistSymbols: updatedWatch);
                                          ref.invalidate(notificationConfigProvider);
                                          setModalState(() {});
                                        },
                                        icon: const Icon(Icons.check_circle, size: 16, color: Color(0xFF0D9488)),
                                        label: const Text('Added', style: TextStyle(fontSize: 11.5, color: Color(0xFF0D9488), fontWeight: FontWeight.bold)),
                                      )
                                    : FilledButton.tonal(
                                        style: FilledButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          minimumSize: Size.zero,
                                        ),
                                        onPressed: () async {
                                          await ref.read(alertNotificationServiceProvider).addToWatchlist(s.symbol);
                                          final updatedWatch = Set<String>.from(liveConfig.allWatchlistSymbols)..add(s.symbol);
                                          final updatedMon = Set<String>.from(liveConfig.monitoredSymbols)..add(s.symbol);
                                          liveConfig = liveConfig.copyWith(monitoredSymbols: updatedMon, watchlistSymbols: updatedWatch);
                                          ref.invalidate(notificationConfigProvider);
                                          stockSearchCtrl.clear();
                                          setModalState(() {});
                                        },
                                        child: const Text('+ Add', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                                      ),
                              );
                            }).toList(),
                          ),
                        ),
                    ],

                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'All Watchlist Stocks (${allWatchlist.length})',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                        ),
                        if (allWatchlist.isNotEmpty)
                          TextButton(
                            onPressed: () async {
                              await ref.read(alertNotificationServiceProvider).clearWatchlist();
                              liveConfig = liveConfig.copyWith(monitoredSymbols: {}, watchlistSymbols: {});
                              ref.invalidate(notificationConfigProvider);
                              setModalState(() {});
                            },
                            child: const Text('Clear All', style: TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (allWatchlist.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: const Text(
                          'Watchlist is empty. Search and add stocks above.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      )
                    else
                      ...allWatchlist.map((sym) {
                        final isAlertOn = liveConfig.monitoredSymbols.contains(sym);
                        return Container(
                          margin: const EdgeInsets.symmetric(vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.only(left: 10, right: 4),
                            leading: CircleAvatar(
                              radius: 14,
                              backgroundColor: isAlertOn ? const Color(0xFFCCFBF1) : const Color(0xFFE2E8F0),
                              child: Text(
                                sym.substring(0, sym.length > 2 ? 2 : sym.length),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: isAlertOn ? const Color(0xFF0D9488) : const Color(0xFF64748B),
                                ),
                              ),
                            ),
                            title: Text(sym, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                            subtitle: Text(
                              !liveConfig.newsAlertsEnabled
                                  ? 'All Notifications OFF'
                                  : (!liveConfig.watchlistAlertsEnabled
                                      ? 'Watchlist Notifications OFF'
                                      : (isAlertOn ? 'Notification ON' : 'Notification OFF')),
                              style: TextStyle(
                                fontSize: 11,
                                color: (liveConfig.newsAlertsEnabled && liveConfig.watchlistAlertsEnabled && isAlertOn)
                                    ? const Color(0xFF0D9488)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildWideShortSwitch(
                                  value: isAlertOn,
                                  onChanged: (val) async {
                                    await ref.read(alertNotificationServiceProvider).toggleStockAlert(sym, val);
                                    final updatedMon = Set<String>.from(liveConfig.monitoredSymbols);
                                    if (val) {
                                      updatedMon.add(sym);
                                    } else {
                                      updatedMon.remove(sym);
                                    }
                                    liveConfig = liveConfig.copyWith(monitoredSymbols: updatedMon);
                                    ref.invalidate(notificationConfigProvider);
                                    setModalState(() {});
                                  },
                                ),
                                const SizedBox(width: 4),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 19, color: Color(0xFFDC2626)),
                                  tooltip: 'Delete from Watchlist',
                                  onPressed: () async {
                                    final ok = await showDeleteWarningDialog(
                                      context,
                                      title: 'Remove from Watchlist?',
                                      message: 'Stop tracking news alerts and remove "$sym" from your Watchlist?',
                                      confirmLabel: 'Remove',
                                    );
                                    if (!ok) return;
                                    await ref.read(alertNotificationServiceProvider).removeFromWatchlist(sym);
                                    final updatedWatch = Set<String>.from(liveConfig.allWatchlistSymbols)..remove(sym);
                                    final updatedMon = Set<String>.from(liveConfig.monitoredSymbols)..remove(sym);
                                    liveConfig = liveConfig.copyWith(monitoredSymbols: updatedMon, watchlistSymbols: updatedWatch);
                                    ref.invalidate(notificationConfigProvider);
                                    setModalState(() {});
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    const SizedBox(height: 12),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  void _openNotificationSettingsModal(
    BuildContext context,
    NotificationConfig initialConfig,
    List<String> portfolioSymbols,
  ) {
    NotificationConfig liveConfig = initialConfig;

    const categoryMeta = <String, (String, String)>{
      'Dividends': ('Dividends', 'Interim, final & special dividend payouts'),
      'Results': ('Quarterly Results', 'Q1–Q4 earnings, net profit & revenue'),
      'Order Win': ('Order Wins & Contracts', 'New projects, LoAs & work orders'),
      'Corporate Actions': ('Corporate Actions', 'Bonus, stock splits, buybacks & M&A'),
      'Breaking': ('Breaking Flashes', 'High-priority market & stock alerts'),
      'Market Buzz': ('Market Buzz', 'Index swings, FII/DII & sector rallies'),
      'Policy': ('Policy & Regulation', 'RBI, SEBI, tax & government updates'),
    };

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final activeCategories = liveConfig.enabledCategories;
            final activeSources = liveConfig.activeSources;

            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.82,
              maxChildSize: 0.94,
              minChildSize: 0.5,
              builder: (context, scrollCtrl) {
                return ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.settings_outlined, color: Color(0xFF0D9488), size: 22),
                            SizedBox(width: 8),
                            Text(
                              'News & Alert Settings',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5),
                            ),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    const Text(
                      'Notification Scope',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          _buildSettingToggleRow(
                            title: 'Master Notifications',
                            subtitle: liveConfig.newsAlertsEnabled
                                ? 'ON • Phone notifications active'
                                : 'OFF • All news notifications muted',
                            value: liveConfig.newsAlertsEnabled,
                            onChanged: (val) async {
                              await ref.read(alertNotificationServiceProvider).setGlobalAlerts(val);
                              liveConfig = liveConfig.copyWith(newsAlertsEnabled: val);
                              ref.invalidate(notificationConfigProvider);
                              setModalState(() {});
                            },
                          ),
                          const Divider(height: 1, color: Color(0xFFE2E8F0)),
                          _buildSettingToggleRow(
                            title: 'Watchlist Notifications',
                            subtitle: 'Alerts for stocks saved in Watchlist (${liveConfig.allWatchlistSymbols.length})',
                            value: liveConfig.watchlistAlertsEnabled,
                            onChanged: (val) async {
                              await ref.read(alertNotificationServiceProvider).setWatchlistAlertsEnabled(val);
                              liveConfig = liveConfig.copyWith(watchlistAlertsEnabled: val);
                              ref.invalidate(notificationConfigProvider);
                              setModalState(() {});
                            },
                          ),
                          const Divider(height: 1, color: Color(0xFFE2E8F0)),
                          _buildSettingToggleRow(
                            title: 'All News Notifications',
                            subtitle: 'Notify for all market news even outside Watchlist',
                            value: liveConfig.allNewsAlertsEnabled,
                            onChanged: (val) async {
                              await ref.read(alertNotificationServiceProvider).setAllNewsAlertsEnabled(val);
                              liveConfig = liveConfig.copyWith(allNewsAlertsEnabled: val);
                              ref.invalidate(notificationConfigProvider);
                              setModalState(() {});
                            },
                          ),
                          const Divider(height: 1, color: Color(0xFFE2E8F0)),
                          _buildSettingToggleRow(
                            title: 'My Portfolio Stocks',
                            subtitle: 'Auto-notify for your ${portfolioSymbols.length} portfolio holdings',
                            value: liveConfig.alertAllPortfolio,
                            onChanged: (val) async {
                              await ref.read(alertNotificationServiceProvider).setAllPortfolioAlert(val);
                              liveConfig = liveConfig.copyWith(alertAllPortfolio: val);
                              ref.invalidate(notificationConfigProvider);
                              setModalState(() {});
                            },
                          ),
                          const Divider(height: 1, color: Color(0xFFE2E8F0)),
                          _buildSettingToggleRow(
                            title: 'Breaking News Only',
                            subtitle: 'Only alert for urgent breaking headlines',
                            value: liveConfig.breakingOnly,
                            onChanged: (val) async {
                              await ref.read(alertNotificationServiceProvider).setBreakingOnly(val);
                              liveConfig = liveConfig.copyWith(breakingOnly: val);
                              ref.invalidate(notificationConfigProvider);
                              setModalState(() {});
                            },
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'News Types to Notify',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                        ),
                        if (activeCategories.length < AlertNotificationService.kAvailableAlertCategories.length)
                          TextButton(
                            onPressed: () async {
                              final allCats = AlertNotificationService.kAvailableAlertCategories.toSet();
                              await ref.read(alertNotificationServiceProvider).setAlertCategories(allCats);
                              liveConfig = liveConfig.copyWith(enabledCategories: allCats);
                              ref.invalidate(notificationConfigProvider);
                              setModalState(() {});
                            },
                            child: const Text('Select All', style: TextStyle(fontSize: 12, color: Color(0xFF0D9488))),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: AlertNotificationService.kAvailableAlertCategories.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final catKey = entry.value;
                          final meta = categoryMeta[catKey] ?? (catKey, '');
                          final enabled = activeCategories.contains(catKey);
                          return Column(
                            children: [
                              if (idx > 0) const Divider(height: 1, color: Color(0xFFE2E8F0)),
                              _buildSettingToggleRow(
                                title: meta.$1,
                                subtitle: meta.$2,
                                titleFontSize: 13,
                                value: enabled,
                                onChanged: (val) async {
                                  final updated = Set<String>.from(activeCategories);
                                  if (val) {
                                    updated.add(catKey);
                                  } else {
                                    updated.remove(catKey);
                                  }
                                  await ref.read(alertNotificationServiceProvider).setAlertCategories(updated);
                                  liveConfig = liveConfig.copyWith(enabledCategories: updated);
                                  ref.invalidate(notificationConfigProvider);
                                  setModalState(() {});
                                },
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),

                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Alert News Sources',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F172A)),
                        ),
                        if (activeSources.length < AlertNotificationService.kAvailableSources.length)
                          TextButton(
                            onPressed: () async {
                              final allSrc = AlertNotificationService.kAvailableSources.toSet();
                              await ref.read(alertNotificationServiceProvider).setActiveSources(allSrc);
                              liveConfig = liveConfig.copyWith(activeSources: allSrc);
                              ref.invalidate(notificationConfigProvider);
                              setModalState(() {});
                            },
                            child: const Text('Select All', style: TextStyle(fontSize: 12, color: Color(0xFF0D9488))),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: AlertNotificationService.kAvailableSources.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final src = entry.value;
                          final isSelected = activeSources.contains(src);
                          return Column(
                            children: [
                              if (idx > 0) const Divider(height: 1, color: Color(0xFFE2E8F0)),
                              _buildSettingToggleRow(
                                title: src,
                                titleFontSize: 13,
                                value: isSelected,
                                onChanged: (val) async {
                                  final updated = Set<String>.from(activeSources);
                                  if (val) {
                                    updated.add(src);
                                  } else if (updated.length > 1) {
                                    updated.remove(src);
                                  }
                                  await ref.read(alertNotificationServiceProvider).setActiveSources(updated);
                                  liveConfig = liveConfig.copyWith(activeSources: updated);
                                  ref.invalidate(notificationConfigProvider);
                                  setModalState(() {});
                                },
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),

                    const SizedBox(height: 16),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      icon: const Icon(Icons.notifications_active, size: 17),
                      label: const Text('Test Notification', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      onPressed: () {
                        Navigator.pop(ctx);
                        ref.read(alertNotificationServiceProvider).triggerSampleOrLiveAlert(context, portfolioSymbols);
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final holdings = ref.watch(holdingsProvider).valueOrNull ?? [];
    final portfolioSymbols = holdings.map((h) => h.symbol.toUpperCase()).toList();
    final config = ref.watch(notificationConfigProvider).valueOrNull ??
        const NotificationConfig(
          newsAlertsEnabled: true,
          alertAllPortfolio: false,
          monitoredSymbols: {},
          activeSources: {'ScanX', 'Economic Times', 'Zee Business', 'Moneycontrol', 'LiveMint'},
          breakingOnly: false,
        );

    final params = NewsFilterParams(
      source: _selectedSource,
      category: _selectedCategory,
      sentiment: _sentimentFilter,
      searchQuery: _searchCtrl.text.trim(),
      onlyPortfolio: _onlyPortfolio,
      onlyWatchlist: _onlyWatchlist,
      forceRefresh: _forceRefresh,
    );

    final newsAsync = ref.watch(newsArticlesProvider(params));
    final watchedList = config.allWatchlistSymbols.toList()..sort();
    final activeAlertCount = config.monitoredSymbols.intersection(config.allWatchlistSymbols).length;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.newspaper, color: Color(0xFF0D9488), size: 22),
            SizedBox(width: 8),
            Text(
              'Market News & Alerts',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, letterSpacing: -0.3),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.bookmarks_outlined, color: Color(0xFF0F172A)),
                if (watchedList.isNotEmpty)
                  Positioned(
                    top: -2,
                    right: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D9488),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${watchedList.length}',
                        style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
              ],
            ),
            tooltip: 'Watchlist Manager (Add / Delete)',
            onPressed: () => _openWatchlistManagerModal(context, config),
          ),
          IconButton(
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  Icons.settings_outlined,
                  color: config.newsAlertsEnabled ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                ),
                if (config.newsAlertsEnabled)
                  Positioned(
                    top: 0,
                    right: 0,
                    child: Container(
                      width: 7.5,
                      height: 7.5,
                      decoration: const BoxDecoration(
                        color: Color(0xFF0D9488),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
            tooltip: 'News & Notification Settings',
            onPressed: () => _openNotificationSettingsModal(context, config, portfolioSymbols),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Feeds',
            onPressed: () async {
              setState(() => _forceRefresh = true);
              ref.invalidate(newsArticlesProvider);
              await Future.delayed(const Duration(milliseconds: 300));
              setState(() => _forceRefresh = false);
              if (context.mounted) {
                final count = (newsAsync.valueOrNull ?? []).length;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Updated! $count live market headlines synced.'),
                    duration: const Duration(seconds: 2),
                    backgroundColor: const Color(0xFF0D9488),
                  ),
                );
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // 1. Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: TextField(
                controller: _searchCtrl,
                onSubmitted: (_) => setState(() {}),
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: 'Search Stock, Order Win, Results...',
                  hintStyle: TextStyle(fontSize: 12.5, color: Colors.grey.shade400),
                  prefixIcon: const Icon(Icons.search, size: 20, color: Color(0xFF0D9488)),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() {});
                          },
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
          ),

          // 2. Clickable Watchlist Bar (Tap to manage Watchlist Add / Delete / Per-stock alerts)
          Container(
            margin: const EdgeInsets.fromLTRB(14, 4, 14, 4),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: (config.newsAlertsEnabled && config.watchlistAlertsEnabled && activeAlertCount > 0)
                    ? const Color(0xFF0D9488).withOpacity(0.45)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _openWatchlistManagerModal(context, config),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      (config.newsAlertsEnabled && config.watchlistAlertsEnabled && activeAlertCount > 0)
                          ? Icons.notifications_rounded
                          : Icons.notifications_off_rounded,
                      size: 18,
                      color: (config.newsAlertsEnabled && config.watchlistAlertsEnabled && activeAlertCount > 0)
                          ? const Color(0xFF0D9488)
                          : const Color(0xFF64748B),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'Watchlist (${watchedList.length})',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: (config.newsAlertsEnabled && config.watchlistAlertsEnabled && activeAlertCount > 0)
                                      ? const Color(0xFFCCFBF1)
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  !config.newsAlertsEnabled
                                      ? 'All Alerts OFF'
                                      : (!config.watchlistAlertsEnabled
                                          ? 'Watchlist OFF'
                                          : (activeAlertCount == 0
                                              ? 'No Alerts Active'
                                              : '$activeAlertCount Notify Active')),
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                    color: (config.newsAlertsEnabled && config.watchlistAlertsEnabled && activeAlertCount > 0)
                                        ? const Color(0xFF0F766E)
                                        : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            watchedList.isEmpty
                                ? 'Tap to add stocks to Watchlist'
                                : '${watchedList.take(3).join(", ")}${watchedList.length > 3 ? " +${watchedList.length - 3} more" : ""} • Tap to add or delete',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    _buildWideShortSwitch(
                      value: config.newsAlertsEnabled && config.watchlistAlertsEnabled,
                      onChanged: (val) async {
                        final svc = ref.read(alertNotificationServiceProvider);
                        if (val && !config.newsAlertsEnabled) {
                          await svc.setGlobalAlerts(true);
                        }
                        await svc.setWatchlistAlertsEnabled(val);
                        ref.invalidate(notificationConfigProvider);
                      },
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF64748B)),
                  ],
                ),
              ),
            ),
          ),

          // 3. Category Filter Chips (All, Watchlist, My Stocks, Breaking, Results, Order Wins, Corporate, Policy)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Row(
              children: [
                _buildCategoryChip('All', 'All News'),
                const SizedBox(width: 6),
                FilterChip(
                  selected: _onlyWatchlist,
                  selectedColor: const Color(0xFFCCFBF1),
                  checkmarkColor: const Color(0xFF0D9488),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!_onlyWatchlist) ...[
                        const Icon(Icons.notifications_none_rounded, size: 15, color: Color(0xFF0D9488)),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        'Watchlist (${watchedList.length})',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  onSelected: (selected) {
                    setState(() {
                      _onlyWatchlist = selected;
                      if (selected) _onlyPortfolio = false;
                    });
                  },
                ),
                const SizedBox(width: 6),
                FilterChip(
                  selected: _onlyPortfolio,
                  selectedColor: const Color(0xFFCCFBF1),
                  checkmarkColor: const Color(0xFF0D9488),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!_onlyPortfolio) ...[
                        const Icon(Icons.star_outline_rounded, size: 15, color: Color(0xFF0D9488)),
                        const SizedBox(width: 4),
                      ],
                      const Text('My Stocks Only', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  onSelected: (selected) {
                    setState(() {
                      _onlyPortfolio = selected;
                      if (selected) _onlyWatchlist = false;
                    });
                  },
                ),
                const SizedBox(width: 6),
                _buildCategoryChip('Breaking', 'Breaking ⚡'),
                const SizedBox(width: 6),
                _buildCategoryChip('Results', 'Results 📊'),
                const SizedBox(width: 6),
                _buildCategoryChip('Order Win', 'Order Wins 🏆'),
                const SizedBox(width: 6),
                _buildCategoryChip('Corporate Actions', 'Corporate 🏢'),
                const SizedBox(width: 6),
                _buildCategoryChip('Market Buzz', 'Market Buzz 📈'),
                const SizedBox(width: 6),
                _buildCategoryChip('Policy', 'Policy 🏛️'),
              ],
            ),
          ),

          // 4. Source & Sentiment Quick Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                // Source Selector
                Expanded(
                  flex: 5,
                  child: Container(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _selectedSource,
                        isExpanded: true,
                        iconSize: 22,
                        style: const TextStyle(fontSize: 14, color: Color(0xFF0F172A), fontWeight: FontWeight.w700),
                        items: const [
                          DropdownMenuItem(value: 'All', child: Text('All Sources', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'Economic Times', child: Text('Economic Times', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'Moneycontrol', child: Text('Moneycontrol', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'LiveMint', child: Text('LiveMint', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'Zee Business', child: Text('Zee Business', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'Business Standard', child: Text('Business Standard', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'ScanX', child: Text('ScanX Filings', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'Reuters', child: Text('Reuters', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedSource = val);
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                // Sentiment Selector
                Expanded(
                  flex: 4,
                  child: Container(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _sentimentFilter,
                        isExpanded: true,
                        iconSize: 22,
                        style: const TextStyle(fontSize: 14, color: Color(0xFF0F172A), fontWeight: FontWeight.w700),
                        items: const [
                          DropdownMenuItem(value: 'ALL', child: Text('Sentiment: All', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'BULLISH', child: Text('Bullish 🟢', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'BEARISH', child: Text('Bearish 🔴', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'NEUTRAL', child: Text('Neutral ⚪', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _sentimentFilter = val);
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 4),

          // 5. News Articles List with Pull-To-Refresh
          Expanded(
            child: newsAsync.when(
              loading: () => const Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircularProgressIndicator(color: Color(0xFF0D9488)),
                    SizedBox(height: 12),
                    Text(
                      'Streaming live market feeds...',
                      style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              error: (e, _) => Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.cloud_off, size: 40, color: Colors.grey),
                    const SizedBox(height: 8),
                    Text('Error fetching feeds: $e'),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: () => ref.invalidate(newsArticlesProvider),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
              data: (articles) {
                if (articles.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.feed_outlined, size: 48, color: Colors.grey.shade400),
                        const SizedBox(height: 12),
                        Text(
                          'No news headlines found.',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.grey.shade600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _onlyWatchlist
                              ? 'No announcements yet for your Watchlist stocks.'
                              : (_onlyPortfolio
                                  ? 'No announcements yet for your portfolio stocks.'
                                  : 'Try searching with a different ticker or changing filter.'),
                          style: TextStyle(fontSize: 12.5, color: Colors.grey.shade500),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Reset Filters'),
                          onPressed: () {
                            setState(() {
                              _selectedCategory = 'All';
                              _selectedSource = 'All';
                              _sentimentFilter = 'ALL';
                              _onlyPortfolio = false;
                              _onlyWatchlist = false;
                              _searchCtrl.clear();
                            });
                          },
                        ),
                      ],
                    ),
                  );
                }

                final sortedArticles = List<NewsArticle>.from(articles)
                  ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));

                return RefreshIndicator(
                  color: const Color(0xFF0D9488),
                  onRefresh: () async {
                    setState(() {
                      _forceRefresh = true;
                      _now = DateTime.now();
                    });
                    ref.invalidate(newsArticlesProvider);
                    await Future.delayed(const Duration(milliseconds: 500));
                    if (mounted) {
                      setState(() {
                        _forceRefresh = false;
                        _now = DateTime.now();
                      });
                    }
                  },
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    itemCount: sortedArticles.length,
                    itemBuilder: (context, i) {
                      final item = sortedArticles[i];
                      return InkWell(
                        onTap: () => _openArticleDetail(context, item),
                        child: _NewsCard(
                          article: item,
                          now: _now,
                          sourceColor: _getSourceColor(item.source),
                          watchedSymbols: config.monitoredSymbols,
                          onStockTapped: (symbol) {
                            _searchCtrl.text = symbol;
                            setState(() {});
                          },
                          onToggleAlert: (symbol) async {
                            final isMon = config.monitoredSymbols.contains(symbol);
                            await ref.read(alertNotificationServiceProvider).toggleStockAlert(symbol, !isMon);
                            ref.invalidate(notificationConfigProvider);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    !isMon
                                        ? 'Notification ON for $symbol (Watchlist)'
                                        : 'Notification OFF for $symbol',
                                  ),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            }
                          },
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryChip(String categoryKey, String label) {
    final isSelected = _selectedCategory == categoryKey;
    return ChoiceChip(
      selected: isSelected,
      selectedColor: const Color(0xFFCCFBF1),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          color: isSelected ? const Color(0xFF0F766E) : Colors.black87,
        ),
      ),
      onSelected: (val) {
        if (val) setState(() => _selectedCategory = categoryKey);
      },
    );
  }
}

class _NewsCard extends StatelessWidget {
  final NewsArticle article;
  final DateTime now;
  final Color sourceColor;
  final Set<String> watchedSymbols;
  final ValueChanged<String> onStockTapped;
  final ValueChanged<String> onToggleAlert;

  const _NewsCard({
    required this.article,
    required this.now,
    required this.sourceColor,
    required this.watchedSymbols,
    required this.onStockTapped,
    required this.onToggleAlert,
  });

  @override
  Widget build(BuildContext context) {
    final isBullish = article.sentiment == 'BULLISH';
    final isBearish = article.sentiment == 'BEARISH';

    return Card(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 5),
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE2E8F0), width: 1.2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: Source badge, Sentiment tag, and Dynamic Time
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: sourceColor.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: sourceColor.withOpacity(0.35)),
                          ),
                          child: Text(
                            article.source,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: sourceColor,
                            ),
                          ),
                        ),
                      ),
                      if (article.isBreaking) ...[
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444).withOpacity(0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'BREAKING',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFEF4444),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isBullish)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withOpacity(0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.trending_up, size: 12, color: Color(0xFF10B981)),
                            SizedBox(width: 3),
                            Text('Bullish', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF10B981))),
                          ],
                        ),
                      )
                    else if (isBearish)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444).withOpacity(0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.trending_down, size: 12, color: Color(0xFFEF4444)),
                            SizedBox(width: 3),
                            Text('Bearish', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFFEF4444))),
                          ],
                        ),
                      ),
                    const SizedBox(width: 6),
                    Text(
                      NewsScreen.formatDynamicTime(article.publishedAt, now: now),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.grey.shade600),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Row 2: Headline
            Text(
              article.title,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                height: 1.35,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 5),

            // Row 3: Description summary
            Text(
              article.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: Colors.grey.shade700,
              ),
            ),
            const SizedBox(height: 10),

            // Row 4: Related stock symbols & Alert quick action
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Wrap(
                  spacing: 6,
                  children: article.relatedSymbols.map((sym) {
                    final isWatched = watchedSymbols.contains(sym.toUpperCase());
                    return InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => onStockTapped(sym),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: isWatched ? const Color(0xFFF0FDFA) : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isWatched ? const Color(0xFF0D9488) : const Color(0xFFCBD5E1),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              sym,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: isWatched ? const Color(0xFF0F766E) : const Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              onTap: () => onToggleAlert(sym),
                              child: Icon(
                                isWatched ? Icons.notifications_rounded : Icons.notifications_none_rounded,
                                size: 13,
                                color: const Color(0xFF0D9488),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
                Text(
                  article.category,
                  style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Colors.grey.shade500),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
