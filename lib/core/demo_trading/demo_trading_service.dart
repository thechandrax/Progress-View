import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/demo_trade.dart';
import '../sync/local_storage_sync.dart';
import 'virtual_portfolio_ledger.dart';

export 'virtual_portfolio_ledger.dart' show DemoTradingSummary;

/// Manual Demo Trading Service (100% isolated from Algo Trading Service).
class DemoTradingService extends ChangeNotifier {
  DemoTradingService._() {
    _ledger = VirtualPortfolioLedger(
      cashKey: _kCashKey,
      initialCapitalKey: _kInitialCapitalKey,
      openTradesKey: _kOpenTradesKey,
      closedTradesKey: _kClosedTradesKey,
      averageSameStockKey: _kAverageSameStockKey,
      onChanged: notifyListeners,
      defaultCapital: kDefaultCapital,
    );
  }

  static final DemoTradingService instance = DemoTradingService._();

  static const double kDefaultCapital = 1000000.0; // ₹10,00,000.00
  static const String _kInitialCapitalKey = 'progressplus_demo_init_cap_v1';
  static const String _kCashKey = 'progressplus_demo_cash_v2';
  static const String _kOpenTradesKey = 'progressplus_demo_open_trades_v2';
  static const String _kClosedTradesKey = 'progressplus_demo_closed_trades_v2';
  static const String _kAverageSameStockKey = 'progressplus_demo_average_same_stock_v1';

  late final VirtualPortfolioLedger _ledger;

  double get initialCapital => _ledger.initialCapital;
  double get availableCash => _ledger.availableCash;
  double get usdInitialCapital => _ledger.initialUsdCapital;
  double get availableUsdCash => _ledger.availableUsdCash;
  List<DemoTrade> get openPositions => List.unmodifiable(_ledger.openPositions);
  List<DemoTrade> get closedTrades => List.unmodifiable(_ledger.closedTrades);
  bool get averageSameStock => _ledger.averageSameStock;
  bool get isLoaded => _ledger.isLoaded;

  Future<void> setAverageSameStock(bool enabled) async {
    await ensureLoaded();
    if (_ledger.averageSameStock == enabled) return;
    _ledger.averageSameStock = enabled;
    await _persistState();
    notifyListeners();
  }

  Future<void> setInitialCapital(double newCapital) async {
    await ensureLoaded();
    _ledger.setInitialCapitalSync(newCapital);
    await _persistState();
    notifyListeners();
  }

  Future<void> setInitialUsdCapital(double newUsdCapital) async {
    await ensureLoaded();
    _ledger.setInitialUsdCapitalSync(newUsdCapital);
    await _persistState();
    notifyListeners();
  }

  Future<void> ensureLoaded() async {
    if (_ledger.isLoaded) return;
    await reloadFromPrefs();
  }

  Future<void> reloadFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _ledger.loadFromPrefs(prefs);
      notifyListeners();
    } catch (e) {
      debugPrint('Error loading demo trading state: $e');
      _ledger.isLoaded = true;
    }
  }

  Future<void> _persistState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await _ledger.persistToPrefs(prefs);
      LocalStorageSync.notifyDataChanged();
    } catch (e) {
      debugPrint('Error persisting demo trading state: $e');
    }
  }

  Map<String, dynamic> exportState() => _ledger.exportMap();

  Future<void> restoreState(Map<String, dynamic> map) async {
    try {
      _ledger.restoreFromMap(map);
      await _persistState();
      notifyListeners();
    } catch (e) {
      debugPrint('Error restoring demo trading state: $e');
    }
  }

  double calculateRequiredMargin({
    required DemoAssetClass assetClass,
    required DemoTradeType tradeType,
    required DemoProductType productType,
    required num qty,
    required double price,
  }) {
    return _ledger.calculateRequiredMargin(
      assetClass: assetClass,
      tradeType: tradeType,
      productType: productType,
      qty: qty,
      price: price,
    );
  }

  Future<DemoTrade> executeOrder({
    required String symbol,
    required String displayName,
    required DemoAssetClass assetClass,
    required DemoTradeType tradeType,
    required DemoProductType productType,
    DemoOptionType? optionType,
    double? strikePrice,
    String? expiry,
    required num qty,
    required int lots,
    required int lotSize,
    required double entryPrice,
    double? targetPrice,
    double? stopLossPrice,
    bool? mergeSameSide,
    String? currency,
    String? algoRuleId,
    String? algoNote,
  }) async {
    await ensureLoaded();
    final trade = _ledger.executeOrderSync(
      symbol: symbol,
      displayName: displayName,
      assetClass: assetClass,
      tradeType: tradeType,
      productType: productType,
      optionType: optionType,
      strikePrice: strikePrice,
      expiry: expiry,
      qty: qty,
      lots: lots,
      lotSize: lotSize,
      entryPrice: entryPrice,
      targetPrice: targetPrice,
      stopLossPrice: stopLossPrice,
      mergeSameSide: mergeSameSide,
      currency: currency,
      algoRuleId: algoRuleId,
      algoNote: algoNote,
    );
    await _persistState();
    notifyListeners();
    return trade;
  }

  Future<void> squareOffPosition(String tradeId, {double? exitLtp, String? closeNote}) async {
    await ensureLoaded();
    if (!_ledger.squareOffPositionSync(tradeId, exitLtp: exitLtp, closeNote: closeNote)) return;
    await _persistState();
    notifyListeners();
  }

  Future<int> squareOffAllPositions({bool onlyOpenMarkets = false, DateTime? nowUtc}) async {
    await ensureLoaded();
    final count = _ledger.squareOffAllPositionsSync(
      onlyOpenMarkets: onlyOpenMarkets,
      nowUtc: nowUtc,
    );
    if (count > 0) {
      await _persistState();
      notifyListeners();
    }
    return count;
  }

  Future<void> resetDemoAccount() async {
    await ensureLoaded();
    _ledger.resetAccountSync();
    await _persistState();
    notifyListeners();
  }

  /// Resets all local Demo Trading state to fresh empty defaults on Cloud Sign Out.
  Future<void> clearAllForSignOut() async {
    await ensureLoaded();
    _ledger.initialCapital = kDefaultCapital;
    _ledger.initialUsdCapital = 10000.0;
    _ledger.averageSameStock = false;
    _ledger.resetAccountSync();
    await _persistState();
    notifyListeners();
  }

  void updatePrices(Map<String, double> priceMap) {
    if (_ledger.updatePricesSync(priceMap)) {
      notifyListeners();
    }
  }

  DemoTradingSummary getSummary() => _ledger.getSummary();
}
