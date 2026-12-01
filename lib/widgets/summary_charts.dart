import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// A single time bucket for cash-flow graphing.
class CashFlowBucket {
  final String label;
  final double inflow;
  final double outflow;

  const CashFlowBucket({
    required this.label,
    required this.inflow,
    required this.outflow,
  });
}

/// Formats compact Indian rupee axis labels (e.g. ₹500, ₹12k, ₹1.5L).
String formatCompactRupees(double value) {
  final absVal = value.abs();
  final sign = value < 0 ? '-' : '';
  if (absVal >= 10000000) {
    return '$sign₹${(absVal / 10000000).toStringAsFixed(1)}Cr';
  }
  if (absVal >= 100000) {
    final l = absVal / 100000;
    return '$sign₹${l % 1 == 0 ? l.toInt() : l.toStringAsFixed(1)}L';
  }
  if (absVal >= 1000) {
    final k = absVal / 1000;
    return '$sign₹${k % 1 == 0 ? k.toInt() : k.toStringAsFixed(1)}k';
  }
  return '$sign₹${absVal.round()}';
}

/// Groups dated inflows and outflows into daily, weekly, or monthly buckets
/// spanning [startDate]..[endDate].
List<CashFlowBucket> buildCashFlowSeries({
  required DateTime startDate,
  required DateTime endDate,
  required List<Map<String, dynamic>> inflows,
  required List<Map<String, dynamic>> outflows,
}) {
  final startDay = DateTime(startDate.year, startDate.month, startDate.day);
  final endDay = DateTime(endDate.year, endDate.month, endDate.day);
  if (endDay.isBefore(startDay)) return const [];

  final totalDays = endDay.difference(startDay).inDays + 1;

  // Granularity: daily (<=14 days), weekly (<=90 days), monthly (>90 days)
  final List<DateTime> bucketStarts = [];
  final List<DateTime> bucketEnds = [];
  final List<String> labels = [];

  if (totalDays <= 14) {
    for (int i = 0; i < totalDays; i++) {
      final d = startDay.add(Duration(days: i));
      bucketStarts.add(d);
      bucketEnds.add(d);
      labels.add(DateFormat('d MMM').format(d));
    }
  } else if (totalDays <= 90) {
    DateTime cursor = startDay;
    while (!cursor.isAfter(endDay)) {
      final candidateEnd = cursor.add(const Duration(days: 6));
      final bEnd = candidateEnd.isAfter(endDay) ? endDay : candidateEnd;
      bucketStarts.add(cursor);
      bucketEnds.add(bEnd);
      labels.add(DateFormat('d MMM').format(cursor));
      cursor = bEnd.add(const Duration(days: 1));
    }
  } else {
    DateTime cursor = DateTime(startDay.year, startDay.month, 1);
    while (!cursor.isAfter(endDay)) {
      final monthEnd = DateTime(cursor.year, cursor.month + 1, 0);
      final bStart = cursor.isBefore(startDay) ? startDay : cursor;
      final bEnd = monthEnd.isAfter(endDay) ? endDay : monthEnd;
      bucketStarts.add(bStart);
      bucketEnds.add(bEnd);
      labels.add(DateFormat('MMM yy').format(cursor));
      cursor = DateTime(cursor.year, cursor.month + 1, 1);
    }
  }

  final inflowSums = List<double>.filled(bucketStarts.length, 0.0);
  final outflowSums = List<double>.filled(bucketStarts.length, 0.0);

  void accumulate(List<Map<String, dynamic>> rows, List<double> target) {
    for (final row in rows) {
      final rawDate = row['date']?.toString() ?? '';
      final parsed = DateTime.tryParse(rawDate);
      if (parsed == null) continue;
      final day = DateTime(parsed.year, parsed.month, parsed.day);
      final amt = (row['amount'] as num?)?.toDouble() ?? 0.0;
      if (amt <= 0) continue;

      for (int i = 0; i < bucketStarts.length; i++) {
        if (!day.isBefore(bucketStarts[i]) && !day.isAfter(bucketEnds[i])) {
          target[i] += amt;
          break;
        }
      }
    }
  }

  accumulate(inflows, inflowSums);
  accumulate(outflows, outflowSums);

  return [
    for (int i = 0; i < labels.length; i++)
      CashFlowBucket(
        label: labels[i],
        inflow: inflowSums[i],
        outflow: outflowSums[i],
      ),
  ];
}

/// Top 4 KPI metric cards for Business Summary.
class SummaryKpiGrid extends StatelessWidget {
  final double netBilled;
  final double cashCollected;
  final double workerPayouts;
  final double pendingDues;

  const SummaryKpiGrid({
    super.key,
    required this.netBilled,
    required this.cashCollected,
    required this.workerPayouts,
    required this.pendingDues,
  });

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    );
    final isWide = MediaQuery.of(context).size.width >= 850;
    final collectionPct = netBilled > 0
        ? ((cashCollected / netBilled) * 100).clamp(0, 999).round()
        : 0;

    final cards = [
      _KpiItem(
        title: 'Net Revenue',
        value: fmt.format(netBilled),
        subtitle: 'After discounts & scrap',
        icon: Icons.receipt_long_rounded,
        color: const Color(0xFF1A237E),
      ),
      _KpiItem(
        title: 'Cash Collected',
        value: fmt.format(cashCollected),
        subtitle: netBilled > 0
            ? '$collectionPct% of net revenue'
            : 'Payments + advances',
        icon: Icons.south_west_rounded,
        color: const Color(0xFF16A34A),
      ),
      _KpiItem(
        title: 'Worker Payouts',
        value: fmt.format(workerPayouts),
        subtitle: 'Wages & advances paid',
        icon: Icons.north_east_rounded,
        color: const Color(0xFFDC2626),
      ),
      _KpiItem(
        title: 'Pending Dues',
        value: fmt.format(pendingDues),
        subtitle: 'Unsettled client balances',
        icon: Icons.account_balance_wallet_outlined,
        color: const Color(0xFFD97706),
      ),
    ];

    if (isWide) {
      return Row(
        children: [
          for (int i = 0; i < cards.length; i++) ...[
            Expanded(child: _buildKpiCard(cards[i])),
            if (i != cards.length - 1) const SizedBox(width: 12),
          ],
        ],
      );
    }

    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 10,
      mainAxisSpacing: 10,
      childAspectRatio: 1.55,
      children: cards.map(_buildKpiCard).toList(),
    );
  }

  Widget _buildKpiCard(_KpiItem item) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: item.color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(item.icon, size: 15, color: item.color),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              item.value,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: item.color,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            item.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
          ),
        ],
      ),
    );
  }
}

class _KpiItem {
  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;

  const _KpiItem({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.color,
  });
}

/// Grouped bar chart comparing Cash Inflow vs Worker Payouts over time.
class CashFlowTrendCard extends StatelessWidget {
  final List<CashFlowBucket> buckets;

  const CashFlowTrendCard({super.key, required this.buckets});

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    );
    final hasAnyValue = buckets.any((b) => b.inflow > 0 || b.outflow > 0);
    double maxVal = 0.0;
    for (final b in buckets) {
      maxVal = math.max(maxVal, math.max(b.inflow, b.outflow));
    }
    final double chartMaxY = maxVal <= 0 ? 1000.0 : (maxVal * 1.2);
    final double labelInterval = buckets.length > 8
        ? (buckets.length / 6).ceilToDouble()
        : 1.0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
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
                      'Cash Flow Trend',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Cash collected vs worker payouts over selected period',
                      style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              _legendDot(const Color(0xFF16A34A), 'In'),
              const SizedBox(width: 10),
              _legendDot(const Color(0xFFDC2626), 'Out'),
            ],
          ),
          const SizedBox(height: 18),
          if (!hasAnyValue || buckets.isEmpty)
            _emptyChartBox('No cash inflow or payout transactions in this period.')
          else
            SizedBox(
              height: 220,
              child: BarChart(
                BarChartData(
                  maxY: chartMaxY,
                  minY: 0,
                  barTouchData: BarTouchData(
                    enabled: true,
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipColor: (_) => const Color(0xFF0F172A),
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        final bucket = buckets[group.x];
                        final kind = rodIndex == 0 ? 'Cash In' : 'Wages Out';
                        return BarTooltipItem(
                          '${bucket.label}\n$kind: ${fmt.format(rod.toY)}',
                          const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        );
                      },
                    ),
                  ),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: chartMaxY / 4,
                    getDrawingHorizontalLine: (_) => const FlLine(
                      color: Color(0xFFE2E8F0),
                      strokeWidth: 1,
                      dashArray: [4, 4],
                    ),
                  ),
                  borderData: FlBorderData(
                    show: true,
                    border: const Border(
                      bottom: BorderSide(color: Color(0xFFCBD5E1), width: 1),
                    ),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 52,
                        interval: chartMaxY / 4,
                        getTitlesWidget: (val, meta) {
                          if (val == meta.max && maxVal > 0) {
                            return const SizedBox.shrink();
                          }
                          return SideTitleWidget(
                            meta: meta,
                            child: Text(
                              formatCompactRupees(val),
                              style: const TextStyle(
                                fontSize: 10,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28,
                        getTitlesWidget: (val, meta) {
                          final idx = val.toInt();
                          if (idx < 0 || idx >= buckets.length) {
                            return const SizedBox.shrink();
                          }
                          if (idx % labelInterval.toInt() != 0 &&
                              idx != buckets.length - 1) {
                            return const SizedBox.shrink();
                          }
                          return SideTitleWidget(
                            meta: meta,
                            child: Text(
                              buckets[idx].label,
                              style: const TextStyle(
                                fontSize: 10,
                                color: Color(0xFF475569),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barGroups: [
                    for (int i = 0; i < buckets.length; i++)
                      BarChartGroupData(
                        x: i,
                        barsSpace: 3,
                        barRods: [
                          BarChartRodData(
                            toY: buckets[i].inflow,
                            color: const Color(0xFF16A34A),
                            width: buckets.length > 10 ? 6 : 10,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                          ),
                          BarChartRodData(
                            toY: buckets[i].outflow,
                            color: const Color(0xFFDC2626),
                            width: buckets.length > 10 ? 6 : 10,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Donut chart breaking down Billing Collection, Pending Dues, Discounts, and Scrap.
class BillingBreakdownDonutCard extends StatelessWidget {
  final double collected;
  final double pendingDues;
  final double discounts;
  final double scrap;
  final double netBilled;

  const BillingBreakdownDonutCard({
    super.key,
    required this.collected,
    required this.pendingDues,
    required this.discounts,
    required this.scrap,
    required this.netBilled,
  });

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    );

    final segments = [
      _DonutSegment('Collected', collected, const Color(0xFF16A34A)),
      _DonutSegment('Pending Dues', pendingDues, const Color(0xFFDC2626)),
      _DonutSegment('Discounts', discounts, const Color(0xFFEA580C)),
      _DonutSegment('Scrap Credit', scrap, const Color(0xFF78350F)),
    ].where((s) => s.value > 0).toList();

    final totalSum = segments.fold<double>(0.0, (acc, s) => acc + s.value);
    final collectedRate = netBilled > 0
        ? ((collected / netBilled) * 100).clamp(0, 100).round()
        : 0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Billing & Collection Mix',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Share of collected revenue, dues & adjustments',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          if (totalSum <= 0)
            _emptyChartBox('No billing or adjustment records in this period.')
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final sideBySide = constraints.maxWidth >= 430;
                final donut = SizedBox(
                  height: 170,
                  width: 170,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      PieChart(
                        PieChartData(
                          centerSpaceRadius: 48,
                          sectionsSpace: 2,
                          sections: segments.map((s) {
                            final pct = (s.value / totalSum) * 100;
                            return PieChartSectionData(
                              value: s.value,
                              color: s.color,
                              radius: 28,
                              showTitle: pct >= 8,
                              title: '${pct.round()}%',
                              titleStyle: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$collectedRate%',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const Text(
                            'Collected',
                            style: TextStyle(
                              fontSize: 10,
                              color: Color(0xFF64748B),
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );

                final legend = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: segments.map((s) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: s.color,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              s.label,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155),
                              ),
                            ),
                          ),
                          Text(
                            fmt.format(s.value),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: s.color,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                );

                if (sideBySide) {
                  return Row(
                    children: [
                      donut,
                      const SizedBox(width: 20),
                      Expanded(child: legend),
                    ],
                  );
                }

                return Column(
                  children: [
                    Center(child: donut),
                    const SizedBox(height: 16),
                    legend,
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

class _DonutSegment {
  final String label;
  final double value;
  final Color color;

  const _DonutSegment(this.label, this.value, this.color);
}

/// Visual pipeline breakdown of jobs created in the selected period.
class JobStatusDistributionCard extends StatelessWidget {
  final Map<String, int> statusCounts;

  const JobStatusDistributionCard({super.key, required this.statusCounts});

  @override
  Widget build(BuildContext context) {
    final entries = [
      _StatusBarItem(
        'Queued (Nothing)',
        statusCounts['Nothing'] ?? 0,
        const Color(0xFF64748B),
      ),
      _StatusBarItem(
        'Ongoing',
        statusCounts['Ongoing'] ?? 0,
        const Color(0xFFD97706),
      ),
      _StatusBarItem(
        'Ready',
        statusCounts['Ready'] ?? 0,
        const Color(0xFF0284C7),
      ),
      _StatusBarItem(
        'Completed (Done)',
        statusCounts['Done'] ?? 0,
        const Color(0xFF16A34A),
      ),
    ];

    final total = entries.fold<int>(0, (sum, e) => sum + e.count);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Order Status Pipeline',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Stage breakdown for jobs created in this period',
                    style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFE0E7FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$total Jobs',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF1A237E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (total == 0)
            _emptyChartBox('No jobs created in this date range.')
          else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    for (final item in entries)
                      if (item.count > 0)
                        Expanded(
                          flex: item.count,
                          child: Container(color: item.color),
                        ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            for (final item in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: item.color,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        item.label,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                    Text(
                      '${item.count}  (${((item.count / total) * 100).round()}%)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: item.color,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _StatusBarItem {
  final String label;
  final int count;
  final Color color;

  const _StatusBarItem(this.label, this.count, this.color);
}

/// Top Materials In & Top Products Out visual bar comparison card.
class MaterialVsProductChartCard extends StatelessWidget {
  final Map<String, int> materialsIn;
  final Map<String, int> productsOut;

  const MaterialVsProductChartCard({
    super.key,
    required this.materialsIn,
    required this.productsOut,
  });

  @override
  Widget build(BuildContext context) {
    final topIn = materialsIn.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topOut = productsOut.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final visibleIn = topIn.take(5).toList();
    final visibleOut = topOut.take(5).toList();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Top Materials & Dispatched Output',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Highest-volume raw materials received vs finished deliveries',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          if (visibleIn.isEmpty && visibleOut.isEmpty)
            _emptyChartBox('No materials or dispatched products recorded.')
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final twoCols = constraints.maxWidth >= 600;
                final inSection = _buildRankBars(
                  title: 'Materials Received (IN)',
                  items: visibleIn,
                  color: const Color(0xFFEA580C),
                );
                final outSection = _buildRankBars(
                  title: 'Products Dispatched (OUT)',
                  items: visibleOut,
                  color: const Color(0xFF2563EB),
                );
                if (twoCols) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: inSection),
                      const SizedBox(width: 24),
                      Expanded(child: outSection),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    inSection,
                    const SizedBox(height: 16),
                    outSection,
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildRankBars({
    required String title,
    required List<MapEntry<String, int>> items,
    required Color color,
  }) {
    final int maxQty = items.isEmpty
        ? 1
        : items.map((e) => e.value).reduce(math.max).clamp(1, 1 << 30);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        const SizedBox(height: 10),
        if (items.isEmpty)
          const Text(
            'No records',
            style: TextStyle(
              fontSize: 12,
              color: Color(0xFF94A3B8),
              fontStyle: FontStyle.italic,
            ),
          )
        else
          for (final entry in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          entry.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        entry.value.toString(),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: color,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (entry.value / maxQty).clamp(0.0, 1.0),
                      minHeight: 7,
                      backgroundColor: color.withValues(alpha: 0.12),
                      valueColor: AlwaysStoppedAnimation<Color>(color),
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

Widget _legendDot(Color color, String label) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 4),
      Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: Color(0xFF475569),
        ),
      ),
    ],
  );
}

Widget _emptyChartBox(String message) {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
    decoration: BoxDecoration(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFE2E8F0)),
    ),
    child: Column(
      children: [
        const Icon(
          Icons.bar_chart_rounded,
          size: 30,
          color: Color(0xFFCBD5E1),
        ),
        const SizedBox(height: 6),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 12,
            color: Color(0xFF64748B),
            fontStyle: FontStyle.italic,
          ),
        ),
      ],
    ),
  );
}
