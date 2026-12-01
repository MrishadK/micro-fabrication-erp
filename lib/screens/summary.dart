import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../database_helper.dart';
import '../widgets/summary_charts.dart';

class SummaryView extends StatefulWidget {
  const SummaryView({super.key});

  @override
  State<SummaryView> createState() => _SummaryViewState();
}

class _SummaryViewState extends State<SummaryView> {
  bool _isLoading = true;
  String _selectedPreset = 'this_month';

  // Default to current month
  DateTime _startDate = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime _endDate = DateTime(
    DateTime.now().year,
    DateTime.now().month + 1,
    0,
    23,
    59,
    59,
  );

  // --- Aggregated Financial Data ---
  double _grossBilled = 0.0; // Original Total Cost without deductions
  double _totalDiscount = 0.0; // Total Discounts Given
  double _totalScrap = 0.0; // Total Scrap Adjustments
  double _netBilled = 0.0; // Gross - Discount - Scrap

  double _totalIncome = 0.0; // Actual cash received (Ledger)
  double _totalAdvancesOnJobs = 0.0; // Advances logged directly on job creation
  double _totalWages = 0.0; // Cash given to workers (wages + advance)
  double _totalPendingDues = 0.0; // Unsettled balance across jobs in period

  // --- Detailed Data Lists ---
  List<Map<String, dynamic>> _clientPaymentsList = [];
  List<Map<String, dynamic>> _workerPaymentsList = [];
  List<Map<String, dynamic>> _clientDues = [];
  List<Map<String, dynamic>> _leftoverMaterials = [];

  // 🔥 EXPLICIT DEDUCTION LISTS
  final List<Map<String, dynamic>> _discountsList = [];
  final List<Map<String, dynamic>> _scrapList = [];

  Map<String, int> _materialsIn = {};
  Map<String, int> _productsOut = {};
  Map<String, int> _statusCounts = {};
  List<CashFlowBucket> _cashFlowBuckets = const [];

  final Color _primaryColor = const Color(0xFF1A237E);

  @override
  void initState() {
    super.initState();
    _fetchSummaryData();
  }

  void _applyPreset(String preset) {
    final now = DateTime.now();
    late DateTime start;
    late DateTime end;

    switch (preset) {
      case '7d':
        start = DateTime(now.year, now.month, now.day)
            .subtract(const Duration(days: 6));
        end = DateTime(now.year, now.month, now.day, 23, 59, 59);
        break;
      case 'last_month':
        final prevMonth = DateTime(now.year, now.month - 1, 1);
        start = prevMonth;
        end = DateTime(now.year, now.month, 0, 23, 59, 59);
        break;
      case '3m':
        start = DateTime(now.year, now.month - 2, 1);
        end = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
        break;
      case 'year':
        start = DateTime(now.year, 1, 1);
        end = DateTime(now.year, 12, 31, 23, 59, 59);
        break;
      case 'this_month':
      default:
        start = DateTime(now.year, now.month, 1);
        end = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
        break;
    }

    setState(() {
      _selectedPreset = preset;
      _startDate = start;
      _endDate = end;
    });
    _fetchSummaryData();
  }

  Future<void> _selectDateRange(BuildContext context) async {
    final DateTimeRange? picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: _primaryColor,
              onPrimary: Colors.white,
              onSurface: Colors.black,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _selectedPreset = 'custom';
        _startDate = picked.start;
        _endDate = DateTime(
          picked.end.year,
          picked.end.month,
          picked.end.day,
          23,
          59,
          59,
        );
      });
      _fetchSummaryData();
    }
  }

  Future<void> _fetchSummaryData() async {
    setState(() => _isLoading = true);
    try {
      final db = await DatabaseHelper.instance.database;
      String sDate = _startDate.toIso8601String();
      String eDate = _endDate.toIso8601String();

      // 1. FINANCIAL TRANSACTIONS (REVENUE, SCRAP, DISCOUNT)
      var revRes = await db.rawQuery(
        '''
        SELECT p.id as payment_id, p.amount, p.payment_date AS transaction_date, p.notes, j.client_name, j.bill_no, j.created_at AS bill_date 
        FROM payments p 
        JOIN jobs j ON p.job_id = j.id 
        WHERE p.payment_date >= ? AND p.payment_date <= ?
        ORDER BY p.payment_date DESC
      ''',
        [sDate, eDate],
      );

      _totalIncome = 0.0;
      _totalDiscount = 0.0;
      _totalScrap = 0.0;
      _clientPaymentsList = [];
      _discountsList.clear();
      _scrapList.clear();

      for (var row in revRes) {
        var p = Map<String, dynamic>.from(row);
        String note = (p['notes'] ?? '').toString().toLowerCase();

        if (note.contains('discount') || note.contains('disc')) {
          double amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
          if (amt == 0.0) {
            final match = RegExp(r'[\d\.]+').firstMatch(note);
            if (match != null) amt = double.tryParse(match.group(0)!) ?? 0.0;
          }
          _totalDiscount += amt;
          _discountsList.add({
            'payment_id': p['payment_id'],
            'client_name': p['client_name'] ?? 'Unknown',
            'bill_no': p['bill_no']?.toString() ?? '',
            'amount': amt,
            'transaction_date': p['transaction_date'],
            'bill_date': p['bill_date'],
          });
        } else if (note.contains('scrap')) {
          double amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
          if (amt == 0.0) {
            final match = RegExp(r'[\d\.]+').firstMatch(note);
            if (match != null) amt = double.tryParse(match.group(0)!) ?? 0.0;
          }
          _totalScrap += amt;
          _scrapList.add({
            'payment_id': p['payment_id'],
            'client_name': p['client_name'] ?? 'Unknown',
            'bill_no': p['bill_no']?.toString() ?? '',
            'amount': amt,
            'transaction_date': p['transaction_date'],
            'bill_date': p['bill_date'],
          });
        } else {
          _totalIncome += (p['amount'] as num?)?.toDouble() ?? 0.0;
          p['payment_date'] = p['transaction_date'];
          _clientPaymentsList.add(p);
        }
      }

      // 2. EXPENSES / CASH OUTFLOW
      var wageRes = await db.rawQuery(
        '''
        SELECT wph.amount, wph.paid_date, w.name as worker_name 
        FROM worker_payment_history wph 
        JOIN workers w ON wph.worker_id = w.id 
        WHERE wph.paid_date >= ? AND wph.paid_date <= ?
        ORDER BY wph.paid_date DESC
      ''',
        [sDate, eDate],
      );

      _totalWages = 0.0;
      _workerPaymentsList = List<Map<String, dynamic>>.from(wageRes);
      for (var w in _workerPaymentsList) {
        _totalWages += (w['amount'] as num?)?.toDouble() ?? 0.0;
      }

      // 3. FETCH JOBS CREATED IN THIS PERIOD + BATCH PAYMENT TOTALS
      var jobs = await db.rawQuery(
        "SELECT * FROM jobs WHERE created_at >= ? AND created_at <= ? ORDER BY created_at DESC",
        [sDate, eDate],
      );
      final payTotalsRows = await db.rawQuery(
        "SELECT job_id, COALESCE(SUM(amount), 0) as total FROM payments GROUP BY job_id",
      );
      final Map<int, double> paidByJobId = {
        for (final r in payTotalsRows)
          if (r['job_id'] != null)
            (r['job_id'] as num).toInt():
                (r['total'] as num?)?.toDouble() ?? 0.0,
      };

      _grossBilled = 0.0;
      _netBilled = 0.0;
      _totalAdvancesOnJobs = 0.0;
      _totalPendingDues = 0.0;

      _clientDues.clear();
      _leftoverMaterials.clear();
      final Map<String, int> tempMatIn = {};
      final Map<String, int> tempStatusCounts = {
        'Nothing': 0,
        'Ongoing': 0,
        'Ready': 0,
        'Done': 0,
      };
      final List<Map<String, dynamic>> inflowEvents = [
        for (final p in _clientPaymentsList)
          {'date': p['payment_date'], 'amount': p['amount']},
      ];

      for (var job in jobs) {
        final String status = (job['status'] ?? 'Nothing').toString();
        tempStatusCounts[status] = (tempStatusCounts[status] ?? 0) + 1;

        int jobId = job['id'] as int;
        double grossCost = (job['total_cost'] as num?)?.toDouble() ?? 0.0;

        // 🔥 EXTRACTING SCRAP AND DISCOUNT SECURELY 🔥
        double discount = 0.0;
        double scrapValue = 0.0;
        double advancePaid = 0.0;

        if (job.containsKey('discount') && job['discount'] != null) {
          discount = (job['discount'] as num).toDouble();
        }
        if (job.containsKey('scrap_value') && job['scrap_value'] != null) {
          scrapValue = (job['scrap_value'] as num).toDouble();
        }
        if (job.containsKey('advance_paid') && job['advance_paid'] != null) {
          advancePaid = (job['advance_paid'] as num).toDouble();
        }

        List<dynamic> inList = [];
        List<dynamic> outList = [];

        try {
          final data = jsonDecode(job['items'].toString());
          inList = data['in'] ?? [];
          outList = data['out'] ?? [];

          if (discount == 0.0) {
            discount = (data['discount'] as num?)?.toDouble() ?? 0.0;
          }
          if (scrapValue == 0.0) {
            scrapValue = (data['scrap_value'] as num?)?.toDouble() ?? 0.0;
          }
          if (advancePaid == 0.0) {
            advancePaid = (data['advance'] as num?)?.toDouble() ?? 0.0;
          }
        } catch (_) {}

        // CALCULATE NET BILL
        double netJobCost = grossCost - discount - scrapValue;

        _grossBilled += grossCost;
        _totalAdvancesOnJobs += advancePaid;
        if (advancePaid > 0) {
          inflowEvents.add({
            'date': job['created_at'],
            'amount': advancePaid,
          });
        }

        // Calculate exact due: Net Cost - (Ledger Payments + Job Advance)
        double paidFromLedger = paidByJobId[jobId] ?? 0.0;
        double totalPaidForJob = paidFromLedger + advancePaid;
        double due = netJobCost - totalPaidForJob;

        if (due >= 1.0) {
          _totalPendingDues += due;
          _clientDues.add({
            'client_name': job['client_name'] ?? 'Unknown',
            'bill_no': job['bill_no']?.toString() ?? jobId.toString(),
            'due': due,
            'date': job['created_at'],
            'phone': job['client_phone'],
          });
        }

        // --- Materials In & Out Logic ---
        if (inList.isEmpty &&
            job['material_brought'] != null &&
            job['material_brought'].toString().isNotEmpty) {
          inList.add({
            'name': job['material_brought'],
            'qty': job['qty_given'],
            'id': 'legacy_in',
          });
        }
        if (outList.isEmpty &&
            job['product_type'] != null &&
            job['product_type'].toString().isNotEmpty) {
          outList.add({
            'name': job['product_type'],
            'qty': job['target_qty'],
            'linked_materials': [],
          });
        }

        for (var m in inList) {
          String n = m['name']?.toString() ?? 'Unknown';
          int q = (m['qty'] as num?)?.toInt() ?? 0;
          tempMatIn[n] = (tempMatIn[n] ?? 0) + q;
        }

        List<String> leftovers = [];
        for (var mat in inList) {
          String matId = mat['id']?.toString() ?? '';
          String mName = mat['name']?.toString() ?? 'Unknown';
          int totalQty = (mat['qty'] as num?)?.toInt() ?? 0;
          int usedQty = 0;

          for (var prod in outList) {
            List links = prod['linked_materials'] ?? [];
            if (links.isEmpty && prod['linked_ids'] != null) {
              links = (prod['linked_ids'] as List)
                  .map((id) => {'id': id, 'used_qty': 1})
                  .toList();
            }
            for (var link in links) {
              if (link['id'] == matId) {
                usedQty += (link['used_qty'] as num?)?.toInt() ?? 0;
              }
            }
          }

          int rem = totalQty - usedQty;
          if (rem > 0) leftovers.add("$mName: $rem remaining");
        }

        if (leftovers.isNotEmpty) {
          _leftoverMaterials.add({
            'client_name': job['client_name'] ?? 'Unknown',
            'bill_no': job['bill_no']?.toString() ?? jobId.toString(),
            'date': job['created_at'],
            'status': job['status'] ?? 'Ongoing',
            'leftovers': leftovers,
          });
        }
      }
      _materialsIn = tempMatIn;

      _netBilled = _grossBilled - _totalDiscount - _totalScrap;

      // 4. PRODUCTS OUT
      var delRes = await db.rawQuery(
        "SELECT item_name, SUM(qty_delivered) as total FROM deliveries WHERE delivery_date >= ? AND delivery_date <= ? GROUP BY item_name",
        [sDate, eDate],
      );
      Map<String, int> tempProdOut = {};
      for (var row in delRes) {
        tempProdOut[row['item_name'].toString()] = (row['total'] as num)
            .toInt();
      }
      _productsOut = tempProdOut;
      _statusCounts = tempStatusCounts;

      final List<Map<String, dynamic>> outflowEvents = [
        for (final w in _workerPaymentsList)
          {'date': w['paid_date'], 'amount': w['amount']},
      ];
      _cashFlowBuckets = buildCashFlowSeries(
        startDate: _startDate,
        endDate: _endDate,
        inflows: inflowEvents,
        outflows: outflowEvents,
      );
    } catch (e) {
      debugPrint("Summary Error: $e");
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final formatCurrency = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    );

    double totalCashInHand = _totalIncome + _totalAdvancesOnJobs;
    double netCashFlow = totalCashInHand - _totalWages;
    final bool isWide = MediaQuery.of(context).size.width >= 850;

    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FA),
      appBar: AppBar(
        title: const Text(
          "Business Summary",
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: _primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [],
      ),
      body: Column(
        children: [
          // --- DATE RANGE HEADER ---
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            decoration: BoxDecoration(
              color: _primaryColor,
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(24),
              ),
              border: const Border(
                bottom: BorderSide(color: Color(0xFF0F172A), width: 1),
              ),
            ),
            child: Column(
              children: [
                const Text(
                  "CURRENT SELECTED PERIOD",
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: () => _selectDateRange(context),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.calendar_month_rounded,
                          color: Colors.white,
                          size: 18,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          "${DateFormat('dd MMM yyyy').format(_startDate)}  -  ${DateFormat('dd MMM yyyy').format(_endDate)}",
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Icon(Icons.edit, color: Colors.white70, size: 14),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _buildPresetChip('7d', 'Last 7 Days'),
                      _buildPresetChip('this_month', 'This Month'),
                      _buildPresetChip('last_month', 'Last Month'),
                      _buildPresetChip('3m', '3 Months'),
                      _buildPresetChip('year', 'This Year'),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // --- MAIN CONTENT AREA ---
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : SingleChildScrollView(
                    padding: EdgeInsets.all(isWide ? 20 : 12),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 🔥 0. VISUAL ANALYTICS & GRAPHS 🔥
                            _buildSectionTitle("OVERVIEW & VISUAL INSIGHTS"),
                            SummaryKpiGrid(
                              netBilled: _netBilled,
                              cashCollected: totalCashInHand,
                              workerPayouts: _totalWages,
                              pendingDues: _totalPendingDues,
                            ),
                            const SizedBox(height: 14),
                            CashFlowTrendCard(buckets: _cashFlowBuckets),
                            const SizedBox(height: 14),
                            if (isWide)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: BillingBreakdownDonutCard(
                                      collected: totalCashInHand,
                                      pendingDues: _totalPendingDues,
                                      discounts: _totalDiscount,
                                      scrap: _totalScrap,
                                      netBilled: _netBilled,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: JobStatusDistributionCard(
                                      statusCounts: _statusCounts,
                                    ),
                                  ),
                                ],
                              )
                            else ...[
                              BillingBreakdownDonutCard(
                                collected: totalCashInHand,
                                pendingDues: _totalPendingDues,
                                discounts: _totalDiscount,
                                scrap: _totalScrap,
                                netBilled: _netBilled,
                              ),
                              const SizedBox(height: 14),
                              JobStatusDistributionCard(
                                statusCounts: _statusCounts,
                              ),
                            ],
                            const SizedBox(height: 14),
                            MaterialVsProductChartCard(
                              materialsIn: _materialsIn,
                              productsOut: _productsOut,
                            ),
                            const SizedBox(height: 22),

                            // 🔥 1. BILLING & REVENUE CARD 🔥
                            _buildSectionTitle("1. BILLING & REVENUE"),
                        Card(
                          elevation: 0,
                          color: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              children: [
                                _buildFinanceRow(
                                  "(+) Gross Estimates",
                                  formatCurrency.format(_grossBilled),
                                  Colors.blueGrey[800]!,
                                  subtitle: "Total original bill prices",
                                ),
                                const SizedBox(height: 6),
                                _buildFinanceRow(
                                  "(-) Discounts Given",
                                  "- ${formatCurrency.format(_totalDiscount)}",
                                  Colors.orange[800]!,
                                  subtitle: "Total discounts allowed",
                                ),
                                const SizedBox(height: 6),
                                _buildFinanceRow(
                                  "(-) Scrap Deductions",
                                  "- ${formatCurrency.format(_totalScrap)}",
                                  Colors.brown[600]!,
                                  subtitle: "Value of old scrap returned",
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(height: 1, thickness: 1),
                                ),
                                _buildFinanceRow(
                                  "(=) Net Expected Revenue",
                                  formatCurrency.format(_netBilled),
                                  Colors.black87,
                                  isTotal: true,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),

                        // 🔥 2. ACTUAL CASH FLOW CARD 🔥
                        _buildSectionTitle("2. ACTUAL CASH FLOW (IN HAND)"),
                        Card(
                          elevation: 0,
                          color: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              children: [
                                _buildFinanceRow(
                                  "(+) Total Cash Collected",
                                  formatCurrency.format(totalCashInHand),
                                  Colors.green[700]!,
                                  subtitle: "Payments + Advances received",
                                ),
                                const SizedBox(height: 6),
                                _buildFinanceRow(
                                  "(-) Worker Payouts",
                                  "- ${formatCurrency.format(_totalWages)}",
                                  Colors.red[700]!,
                                  subtitle: "Wages & Advances given out",
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(height: 1, thickness: 1),
                                ),
                                _buildFinanceRow(
                                  "(=) Net Cash Flow",
                                  formatCurrency.format(netCashFlow),
                                  netCashFlow >= 0 ? _primaryColor : Colors.red,
                                  isTotal: true,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 25),

                        // 🔥 COLLAPSIBLE LISTS FOR CLEAN UI 🔥
                        _buildCollapsibleSection(
                          title: "PENDING DUES / UNSETTLED",
                          subtitle: "Calculated after discounts & scrap",
                          icon: Icons.account_balance_wallet_rounded,
                          color: Colors.red[600]!,
                          count: _clientDues.length,
                          children: _buildClientDuesList(),
                        ),

                        // 🔥 EXPLICIT DISCOUNT & SCRAP COLLAPSIBLE LISTS 🔥
                        _buildCollapsibleSection(
                          title: "DISCOUNTS GIVEN",
                          subtitle: "Tap to see who received discounts",
                          icon: Icons.loyalty_rounded,
                          color: Colors.orange[800]!,
                          count: _discountsList.length,
                          totalAmount: _totalDiscount,
                          children: _buildAdjustmentList(
                            _discountsList,
                            Colors.orange[800]!,
                            "Discount Given",
                          ),
                        ),

                        _buildCollapsibleSection(
                          title: "SCRAP VALUE DEDUCTIONS",
                          subtitle: "Tap to see who provided scrap",
                          icon: Icons.recycling_rounded,
                          color: Colors.brown[600]!,
                          count: _scrapList.length,
                          totalAmount: _totalScrap,
                          children: _buildAdjustmentList(
                            _scrapList,
                            Colors.brown[600]!,
                            "Scrap Deducted",
                          ),
                        ),

                        _buildCollapsibleSection(
                          title: "CASH INFLOW (CLIENT PAYMENTS)",
                          icon: Icons.arrow_downward_rounded,
                          color: Colors.green,
                          count: _clientPaymentsList.length,
                          totalAmount: _totalIncome,
                          children: _buildDetailedClientPaymentsList(),
                        ),

                        _buildCollapsibleSection(
                          title: "CASH OUTFLOW (WORKER PAYOUTS)",
                          icon: Icons.arrow_upward_rounded,
                          color: Colors.red,
                          count: _workerPaymentsList.length,
                          totalAmount: _totalWages,
                          children: _buildDetailedWorkerPaymentsList(),
                        ),

                        _buildCollapsibleSection(
                          title: "REMAINING RAW MATERIALS (LEFTOVERS)",
                          icon: Icons.inventory_2_outlined,
                          color: Colors.purple,
                          count: _leftoverMaterials.length,
                          children: _buildLeftoversList(),
                        ),

                        _buildCollapsibleSection(
                          title: "TOTAL MATERIALS RECEIVED (IN)",
                          icon: Icons.download_rounded,
                          color: Colors.orange,
                          count: _materialsIn.length,
                          children: _buildMapList(_materialsIn, Colors.orange),
                        ),

                        _buildCollapsibleSection(
                          title: "TOTAL PRODUCTS DISPATCHED (OUT)",
                          icon: Icons.upload_rounded,
                          color: Colors.blue,
                          count: _productsOut.length,
                          children: _buildMapList(_productsOut, Colors.blue),
                        ),

                        const SizedBox(height: 40),
                      ],
                    ),
                  ),
                ),
              ),
          ),
        ],
      ),
    );
  }

  // --- HELPER WIDGETS ---

  Widget _buildPresetChip(String id, String label) {
    final bool selected = _selectedPreset == id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        onTap: () => _applyPreset(id),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? Colors.white
                : Colors.white.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.25),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: selected ? _primaryColor : Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 8, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: Colors.grey[600],
          letterSpacing: 1,
        ),
      ),
    );
  }

  Widget _buildFinanceRow(
    String label,
    String amount,
    Color amountColor, {
    bool isTotal = false,
    String? subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: isTotal ? 16 : 14,
                    fontWeight: isTotal ? FontWeight.w900 : FontWeight.bold,
                    color: isTotal ? Colors.black87 : Colors.grey[800],
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.grey[500],
                      height: 1.5,
                    ),
                  ),
              ],
            ),
          ),
          Text(
            amount,
            style: TextStyle(
              fontSize: isTotal ? 20 : 16,
              fontWeight: FontWeight.w900,
              color: amountColor,
            ),
          ),
        ],
      ),
    );
  }

  // 🔥 THE COLLAPSIBLE WIDGET 🔥
  Widget _buildCollapsibleSection({
    required String title,
    String? subtitle,
    required IconData icon,
    required Color color,
    required int count,
    double? totalAmount,
    required List<Widget> children,
  }) {
    final formatCurrency = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    );

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          iconColor: color,
          collapsedIconColor: color,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
          subtitle: subtitle != null
              ? Text(
                  subtitle,
                  style: TextStyle(fontSize: 10, color: Colors.grey[500]),
                )
              : null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (totalAmount != null)
                Text(
                  formatCurrency.format(totalAmount),
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 14,
                    color: color,
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.grey[100],
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    "$count Items",
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey[700],
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              Icon(Icons.keyboard_arrow_down_rounded, color: Colors.grey[400]),
            ],
          ),
          children: children.isEmpty
              ? [
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text(
                      "No records found for this period.",
                      style: TextStyle(
                        color: Colors.grey,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                ]
              : children,
        ),
      ),
    );
  }

  Future<void> _editScrapOrDiscount(Map<String, dynamic> data) async {
    TextEditingController amountCtrl = TextEditingController(
      text: data['amount'].toString(),
    );
    DateTime selectedDate =
        DateTime.tryParse(data['transaction_date'] ?? data['date'] ?? '') ??
        DateTime.now();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text("✏️ Edit Record"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: "Amount"),
              ),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text("Transaction Date"),
                subtitle: Text(DateFormat('dd MMM yyyy').format(selectedDate)),
                trailing: const Text("✏️"),
                onTap: () async {
                  DateTime? picked = await showDatePicker(
                    context: context,
                    initialDate: selectedDate,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (picked != null) {
                    setDialogState(() => selectedDate = picked);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("CANCEL"),
            ),
            ElevatedButton(
              onPressed: () async {
                double newAmt = double.tryParse(amountCtrl.text) ?? 0.0;
                if (data['payment_id'] != null) {
                  await DatabaseHelper.instance.updatePaymentRecord(
                    data['payment_id'],
                    newAmt,
                    selectedDate.toIso8601String(),
                  );
                  Navigator.pop(context);
                  _fetchSummaryData();
                }
              },
              child: const Text("SAVE"),
            ),
          ],
        ),
      ),
    );
  }

  // --- LIST BUILDERS FOR THE COLLAPSIBLE SECTIONS ---

  // Builder for Discounts & Scrap Value Lists
  List<Widget> _buildAdjustmentList(
    List<Map<String, dynamic>> items,
    Color color,
    String adjustmentName,
  ) {
    final formatCurrency = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    );
    return items.map((data) {
      DateTime deductDate =
          DateTime.tryParse(data['transaction_date'] ?? data['date'] ?? '') ??
          DateTime.now();
      DateTime billDate =
          DateTime.tryParse(data['bill_date'] ?? data['date'] ?? '') ??
          deductDate;

      String formattedDeduct = DateFormat('dd-MMM-yyyy').format(deductDate);
      String formattedBill = DateFormat('dd-MMM-yyyy').format(billDate);

      return Column(
        children: [
          const Divider(height: 1),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            title: Text(
              data['client_name'],
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              "Bill #${data['bill_no']}\nDeducted: $formattedDeduct | Bill Date: $formattedBill",
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey[600],
                height: 1.5,
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (data['payment_id'] != null)
                  InkWell(
                    onTap: () => _editScrapOrDiscount(data),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8.0,
                        vertical: 4.0,
                      ),
                      child: Text(
                        "✏️ Edit",
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.blue[700],
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
                Text(
                  "- ${formatCurrency.format(data['amount'])}",
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: color,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }).toList();
  }

  List<Widget> _buildDetailedClientPaymentsList() {
    final formatCurrency = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    );

    return _clientPaymentsList.map((p) {
      DateTime date =
          DateTime.tryParse(p['payment_date'] ?? '') ?? DateTime.now();
      String note = (p['notes'] ?? 'Payment').toString().trim();
      if (note.isEmpty) note = "Payment";

      return Column(
        children: [
          const Divider(height: 1),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            title: Text(
              p['client_name'] ?? 'Unknown Client',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              "$note • Bill #${p['bill_no']}\n${DateFormat('dd MMM yyyy, hh:mm a').format(date)}",
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey[600],
                height: 1.5,
              ),
            ),
            trailing: Text(
              "+ ${formatCurrency.format(p['amount'])}",
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 14,
                color: Colors.green[700],
              ),
            ),
          ),
        ],
      );
    }).toList();
  }

  List<Widget> _buildDetailedWorkerPaymentsList() {
    final formatCurrency = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    );

    return _workerPaymentsList.map((w) {
      DateTime date = DateTime.tryParse(w['paid_date'] ?? '') ?? DateTime.now();

      return Column(
        children: [
          const Divider(height: 1),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            title: Text(
              w['worker_name'] ?? 'Unknown Worker',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              "Wage / Advance Payout\n${DateFormat('dd MMM yyyy, hh:mm a').format(date)}",
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey[600],
                height: 1.5,
              ),
            ),
            trailing: Text(
              "- ${formatCurrency.format(w['amount'])}",
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 14,
                color: Colors.red[700],
              ),
            ),
          ),
        ],
      );
    }).toList();
  }

  List<Widget> _buildClientDuesList() {
    final formatCurrency = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    );

    return _clientDues.map((data) {
      DateTime date = DateTime.parse(data['date']);
      return Column(
        children: [
          const Divider(height: 1),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            title: Text(
              data['client_name'],
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              "Bill #${data['bill_no']} • ${DateFormat('dd MMM yyyy').format(date)}${data['phone'] != null ? '\nPh: ${data['phone']}' : ''}",
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey[600],
                height: 1.5,
              ),
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  "PENDING",
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: Colors.red[300],
                  ),
                ),
                Text(
                  formatCurrency.format(data['due']),
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: Colors.red[700],
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }).toList();
  }

  List<Widget> _buildLeftoversList() {
    return _leftoverMaterials.map((data) {
      List<String> leftovers = List<String>.from(data['leftovers']);
      DateTime date = DateTime.parse(data['date']);

      return Column(
        children: [
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      data['client_name'],
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      DateFormat('dd MMM yyyy').format(date),
                      style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  "Bill #${data['bill_no']} • Status: ${data['status']}",
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.blue[700],
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: leftovers.map((item) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.orange[50],
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.orange[200]!),
                      ),
                      child: Text(
                        item,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.orange[900],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      );
    }).toList();
  }

  List<Widget> _buildMapList(Map<String, int> items, Color color) {
    return items.entries.map((e) {
      return Column(
        children: [
          const Divider(height: 1),
          ListTile(
            dense: true,
            title: Text(
              e.key,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            trailing: Text(
              e.value.toString(),
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 14,
                color: color,
              ),
            ),
          ),
        ],
      );
    }).toList();
  }
}
