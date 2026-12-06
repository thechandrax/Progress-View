import 'package:flutter_test/flutter_test.dart';
import 'package:stock_tracker/models/holding_summary.dart';
import 'package:stock_tracker/models/quote.dart';

void main() {
  group('Multi-Account Holding and Profile Consolidation Tests', () {
    test('AccountHoldingAllocation holds broker, individual qty and avgPrice', () {
      const alloc1 = AccountHoldingAllocation(
        accountId: 1,
        accountName: 'dgh',
        broker: 'DHAN',
        qty: 10,
        avgPrice: 850.0,
        invested: 8500.0,
        productType: 'CASH',
      );

      const alloc2 = AccountHoldingAllocation(
        accountId: 2,
        accountName: 'tuui',
        broker: 'ANGEL',
        qty: 10,
        avgPrice: 840.0,
        invested: 8400.0,
        productType: 'CASH',
      );

      expect(alloc1.broker, 'DHAN');
      expect(alloc1.accountName, 'dgh');
      expect(alloc1.qty, 10);
      expect(alloc1.avgPrice, 850.0);
      expect(alloc1.invested, 8500.0);

      expect(alloc2.broker, 'ANGEL');
      expect(alloc2.accountName, 'tuui');
      expect(alloc2.qty, 10);
      expect(alloc2.avgPrice, 840.0);
      expect(alloc2.invested, 8400.0);

      final combinedHolding = HoldingSummary(
        symbol: 'HDFCBANK',
        yahooSymbol: 'HDFCBANK.NS',
        companyName: 'HDFC Bank Limited',
        totalQty: alloc1.qty + alloc2.qty,
        avgPrice: (alloc1.invested + alloc2.invested) / (alloc1.qty + alloc2.qty),
        totalInvested: alloc1.invested + alloc2.invested,
        accountAllocations: [alloc1, alloc2],
      );

      // Verify consolidation without discarding profile independence
      expect(combinedHolding.accountAllocations.length, 2);
      expect(combinedHolding.totalQty, 20);
      expect(combinedHolding.totalInvested, 16900.0);
      expect(combinedHolding.avgPrice, 845.0);

      // Live price calculation at LTP = 857.25
      const ltp = 857.25;
      expect(combinedHolding.getCurrentValue(ltp), 20 * 857.25);
      expect(combinedHolding.getUnrealizedPnl(ltp), (20 * 857.25) - 16900.0);

      // Individual profile P&L check
      final p1Val = alloc1.qty * ltp;
      final p1Pnl = p1Val - alloc1.invested;
      expect(p1Pnl, closeTo(72.50, 0.01));

      final p2Val = alloc2.qty * ltp;
      final p2Pnl = p2Val - alloc2.invested;
      expect(p2Pnl, closeTo(172.50, 0.01));
    });

    test('Quote toMap and fromMap supports all extended cache fields', () {
      final now = DateTime.now();
      final q = Quote(
        symbol: 'HDFCBANK.NS',
        ltp: 857.25,
        prevClose: 850.0,
        open: 852.0,
        dayHigh: 860.0,
        dayLow: 849.0,
        yearHigh: 1157.30,
        yearLow: 617.20,
        volume: 1776071,
        lowerCircuit: 685.80,
        upperCircuit: 1028.70,
        avgPrice: 858.60,
        fetchedAt: now,
      );

      final map = q.toMap();
      expect(map['open'], 852.0);
      expect(map['volume'], 1776071);
      expect(map['lower_circuit'], 685.80);
      expect(map['upper_circuit'], 1028.70);
      expect(map['avg_price'], 858.60);

      final reconstructed = Quote.fromMap(map);
      expect(reconstructed.symbol, 'HDFCBANK.NS');
      expect(reconstructed.ltp, 857.25);
      expect(reconstructed.open, 852.0);
      expect(reconstructed.volume, 1776071);
    });

    test('Editing holding position updates quantity and average price', () {
      final original = HoldingSummary(
        symbol: 'HDFCBANK',
        yahooSymbol: 'HDFCBANK.NS',
        companyName: 'HDFC Bank Limited',
        totalQty: 10,
        avgPrice: 874.30,
        totalInvested: 8743.0,
      );

      expect(original.totalQty, 10);
      expect(original.avgPrice, 874.30);
      expect(original.totalInvested, 8743.0);

      // Edit to 25 shares @ ₹860.00
      final edited = HoldingSummary(
        symbol: original.symbol,
        yahooSymbol: original.yahooSymbol,
        companyName: original.companyName,
        totalQty: 25,
        avgPrice: 860.00,
        totalInvested: 25 * 860.00,
      );

      expect(edited.totalQty, 25);
      expect(edited.avgPrice, 860.00);
      expect(edited.totalInvested, 21500.0);
      expect(edited.getCurrentValue(900.0), 22500.0);
      expect(edited.getUnrealizedPnl(900.0), 1000.0);
    });
  });
}
