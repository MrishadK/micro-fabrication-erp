import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter/services.dart';
import '../database_helper.dart';
import 'dart:async';
import 'scrollable_autocomplete_options.dart';

class EditJobDialog extends StatefulWidget {
  final Map<String, dynamic> job;
  const EditJobDialog({super.key, required this.job});

  @override
  State<EditJobDialog> createState() => _EditJobDialogState();
}

class _EditJobDialogState extends State<EditJobDialog> {
  final _formKey = GlobalKey<FormState>();
  final Color primaryColor = const Color(0xFF1A237E);

  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  late TextEditingController _billNoCtrl;
  late TextEditingController _nameCtrl;
  late TextEditingController _phoneCtrl;
  late TextEditingController _placeCtrl;
  late TextEditingController _costCtrl;
  late TextEditingController _detailsCtrl;
  late TextEditingController _advanceCtrl;
  late TextEditingController _scrapCtrl;

  List<Map<String, dynamic>> _paymentHistory = [];

  List<Map<String, dynamic>> _inputItems = [];
  List<Map<String, dynamic>> _outputItems = [];

  List<String> _knownItems = [];
  Map<String, double> _historicalRates = {};

  DateTime? _deadline;
  String _status = "Ongoing";
  bool _isSaving = false;

  Timer? _snackBarDebounce;

  @override
  void initState() {
    super.initState();
    _loadSuggestions();

    _billNoCtrl = TextEditingController(
      text: widget.job['bill_no']?.toString(),
    );
    _nameCtrl = TextEditingController(text: widget.job['client_name']);
    _phoneCtrl = TextEditingController(text: widget.job['client_phone']);
    _placeCtrl = TextEditingController(
      text: widget.job['client_place']?.toString() ?? '',
    );
    _costCtrl = TextEditingController(
      text: widget.job['total_cost'].toString(),
    );
    _detailsCtrl = TextEditingController(text: widget.job['work_details']);

    if (widget.job['deadline_date'] != null) {
      _deadline = DateTime.tryParse(widget.job['deadline_date']);
    }

    String dbStatus = widget.job['status'] ?? "Ongoing";
    const validStatuses = ['Nothing', 'Ongoing', 'Ready', 'Done'];
    _status = validStatuses.contains(dbStatus) ? dbStatus : 'Ongoing';

    _advanceCtrl = TextEditingController(
      text: (widget.job['advance_paid'] ?? 0.0).toString(),
    );
    _scrapCtrl = TextEditingController(
      text: (widget.job['scrap_value'] ?? 0.0).toString(),
    );

    _parseItems(widget.job['items']);
    _loadFinancials();
  }

  Future<void> _loadFinancials() async {
    try {
      final db = await DatabaseHelper.instance.database;
      final payments = await db.query(
        'payments',
        where: 'job_id = ?',
        whereArgs: [widget.job['id']],
        orderBy: 'payment_date DESC',
      );
      if (mounted) {
        setState(() {
          _paymentHistory = payments;
        });
      }
    } catch (e) {
      debugPrint("Error loading payments: $e");
    }
  }

  Future<void> _loadSuggestions() async {
    final items = await DatabaseHelper.instance.getAllItemNames();

    Map<String, double> rates = {};
    try {
      final active = await DatabaseHelper.instance.getActiveJobs();
      final history = await DatabaseHelper.instance.getHistoryJobs("");
      final allJobs = [...active, ...history];

      allJobs.sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));

      for (var job in allJobs) {
        if (job['items'] != null && job['items'].toString().startsWith('{')) {
          final data = jsonDecode(job['items']);
          for (var prod in data['out'] ?? []) {
            String pName = prod['name']?.toString() ?? '';
            double pRate = (prod['rate'] as num?)?.toDouble() ?? 0.0;

            if (pName.isNotEmpty && pRate > 0 && !rates.containsKey(pName)) {
              rates[pName] = pRate;
            }
          }
        }
      }
    } catch (e) {
      debugPrint("Could not parse historical rates: $e");
    }

    if (mounted) {
      setState(() {
        _knownItems = items;
        _historicalRates = rates;
      });
    }
  }

  String _generateId(String prefix) {
    return "${prefix}_${DateTime.now().microsecondsSinceEpoch}_${DateTime.now().microsecond}";
  }

  void _parseItems(String? jsonStr) {
    if (jsonStr == null || !jsonStr.startsWith('{')) {
      _inputItems.add({
        'id': _generateId('mat'),
        'name': widget.job['material_brought'] ?? '',
        'qty': widget.job['qty_given'] ?? 0,
      });
      _outputItems.add({
        'id': _generateId('prod'),
        'name': widget.job['product_type'] ?? '',
        'qty': widget.job['target_qty'] ?? 0,
        'rate': 0.0,
        'linked_materials': <Map<String, dynamic>>[],
      });
      return;
    }

    try {
      final data = jsonDecode(jsonStr);
      _inputItems = List<Map<String, dynamic>>.from(data['in'] ?? []);
      _outputItems = List<Map<String, dynamic>>.from(data['out'] ?? []);

      for (var item in _inputItems) {
        if (item['id'] == null) item['id'] = _generateId('mat');
      }

      for (var item in _outputItems) {
        if (item['id'] == null) item['id'] = _generateId('prod');
        if (item['rate'] == null) item['rate'] = 0.0;

        if (item['linked_ids'] != null && item['linked_materials'] == null) {
          item['linked_materials'] = [];
          for (String oldId in item['linked_ids']) {
            item['linked_materials'].add({'id': oldId, 'used_qty': 1});
          }
          item.remove('linked_ids');
        } else if (item['linked_materials'] == null) {
          item['linked_materials'] = <Map<String, dynamic>>[];
        } else {
          item['linked_materials'] = List<Map<String, dynamic>>.from(
            item['linked_materials'],
          );
        }
      }

      for (var mat in _inputItems) {
        if (mat.containsKey('linked_to') && mat['linked_to'] != null) {
          String targetName = mat['linked_to'];
          try {
            var targetProd = _outputItems.firstWhere(
              (p) => p['name'] == targetName,
            );
            List<Map<String, dynamic>> currentLinks =
                targetProd['linked_materials'];
            if (!currentLinks.any((l) => l['id'] == mat['id'])) {
              currentLinks.add({'id': mat['id'], 'used_qty': 1});
            }
          } catch (e) {
            // Ignore
          }
          mat.remove('linked_to');
        }
      }
    } catch (e) {
      debugPrint("Error parsing items: $e");
    }
  }

  void _calculateTotal() {
    double total = 0.0;
    for (var p in _outputItems) {
      int qty = p['qty'] ?? 0;
      double rate = p['rate'] ?? 0.0;
      total += (qty * rate);
    }
    _costCtrl.text = total.toInt().toString();
  }

  int _getRemainingQty(String matId, int totalQty) {
    int used = 0;
    for (var prod in _outputItems) {
      for (var link in (prod['linked_materials'] ?? [])) {
        if (link['id'] == matId) {
          used += (link['used_qty'] as int? ?? 0);
        }
      }
    }
    return totalQty - used;
  }

  // --- UPDATED TEXT-BOX LOGIC FOR LINKING ---
  void _openLinkDialog(int productIndex) {
    final validMaterials = _inputItems
        .where((m) => m['name'].toString().isNotEmpty)
        .toList();

    if (validMaterials.isEmpty) {
      if (_snackBarDebounce?.isActive ?? false) _snackBarDebounce!.cancel();
      _snackBarDebounce = Timer(const Duration(milliseconds: 300), () {
        _scaffoldMessengerKey.currentState?.clearSnackBars();
        _scaffoldMessengerKey.currentState?.showSnackBar(
          const SnackBar(
            content: Text("Add valid Input Materials first to link them."),
            backgroundColor: Colors.orange,
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      });
      return;
    }

    showDialog(
      context: context,
      builder: (context) {
        List<Map<String, dynamic>> tempLinks = List<Map<String, dynamic>>.from(
          (_outputItems[productIndex]['linked_materials'] ?? []).map(
            (e) => Map<String, dynamic>.from(e),
          ),
        );

        // We use controllers to force the text to update if they type a number > maxAvailable
        Map<String, TextEditingController> textCtrls = {};
        for (var link in tempLinks) {
          textCtrls[link['id']] = TextEditingController(
            text: link['used_qty'].toString(),
          );
        }

        final productName = _outputItems[productIndex]['name']?.toString();
        final displayProduct =
            (productName != null && productName.trim().isNotEmpty)
            ? productName.trim()
            : "Product #${productIndex + 1}";

        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return Dialog(
              backgroundColor: Colors.transparent,
              elevation: 0,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 24,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.16),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Modern Header
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 16,
                        ),
                        color: primaryColor,
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.link_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    "Link Input Materials",
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                      color: Colors.white,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    "Allocate materials used to make \"$displayProduct\"",
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFFCBD5E1),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(
                                Icons.close_rounded,
                                color: Colors.white70,
                                size: 20,
                              ),
                              tooltip: "Close",
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            ),
                          ],
                        ),
                      ),

                      // Material Cards List
                      Flexible(
                        child: validMaterials.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(32),
                                child: Text(
                                  "No input materials available.",
                                  style: TextStyle(color: Colors.grey),
                                ),
                              )
                            : ListView.separated(
                                shrinkWrap: true,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 14,
                                ),
                                itemCount: validMaterials.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (ctx, i) {
                                  final mat = validMaterials[i];
                                  final String matId = mat['id'];
                                  final int totalQty = mat['qty'] as int;

                                  int otherUsed = 0;
                                  for (
                                    int p = 0;
                                    p < _outputItems.length;
                                    p++
                                  ) {
                                    if (p == productIndex) continue;
                                    for (var link
                                        in (_outputItems[p]['linked_materials'] ??
                                            [])) {
                                      if (link['id'] == matId) {
                                        otherUsed +=
                                            (link['used_qty'] as int? ?? 0);
                                      }
                                    }
                                  }
                                  final int maxAvailable = totalQty - otherUsed;

                                  int linkIndex = tempLinks.indexWhere(
                                    (l) => l['id'] == matId,
                                  );
                                  bool isSelected = linkIndex != -1;
                                  int currentUsed = isSelected
                                      ? (tempLinks[linkIndex]['used_qty']
                                                as int? ??
                                            1)
                                      : 0;

                                  Color cardBg = isSelected
                                      ? const Color(0xFFEFF6FF)
                                      : const Color(0xFFF8FAFC);
                                  Color cardBorder = isSelected
                                      ? const Color(0xFF3B82F6)
                                      : const Color(0xFFE2E8F0);

                                  return AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: cardBg,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: cardBorder,
                                        width: isSelected ? 1.5 : 1.0,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Checkbox(
                                          value: isSelected,
                                          activeColor: primaryColor,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          onChanged:
                                              (maxAvailable <= 0 && !isSelected)
                                              ? null
                                              : (val) {
                                                  setStateDialog(() {
                                                    if (val == true) {
                                                      tempLinks.add({
                                                        'id': matId,
                                                        'used_qty': 1,
                                                      });
                                                      textCtrls[matId] =
                                                          TextEditingController(
                                                            text: "1",
                                                          );
                                                    } else {
                                                      tempLinks.removeWhere(
                                                        (l) => l['id'] == matId,
                                                      );
                                                      textCtrls.remove(matId);
                                                    }
                                                  });
                                                },
                                        ),
                                        const SizedBox(width: 4),

                                        // Material Details
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                mat['name'],
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13.5,
                                                  color: isSelected
                                                      ? const Color(0xFF1E293B)
                                                      : const Color(0xFF334155),
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Row(
                                                children: [
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 6,
                                                          vertical: 2,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: maxAvailable > 0
                                                          ? const Color(
                                                              0xFFDCFCE7,
                                                            )
                                                          : const Color(
                                                              0xFFFEE2E2,
                                                            ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            4,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      maxAvailable > 0
                                                          ? "Avail: $maxAvailable"
                                                          : "Depleted",
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: maxAvailable > 0
                                                            ? const Color(
                                                                0xFF166534,
                                                              )
                                                            : const Color(
                                                                0xFF991B1B,
                                                              ),
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Text(
                                                    "Total: $totalQty",
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color: Color(0xFF64748B),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),

                                        // Intuitive Stepper Controls
                                        if (isSelected)
                                          Container(
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: const Color(0xFFCBD5E1),
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                InkWell(
                                                  onTap: () {
                                                    if (currentUsed > 1) {
                                                      int nextVal =
                                                          currentUsed - 1;
                                                      textCtrls[matId]?.text =
                                                          nextVal.toString();
                                                      setStateDialog(() {
                                                        tempLinks[linkIndex]['used_qty'] =
                                                            nextVal;
                                                      });
                                                    }
                                                  },
                                                  borderRadius:
                                                      const BorderRadius.horizontal(
                                                        left: Radius.circular(
                                                          7,
                                                        ),
                                                      ),
                                                  child: const Padding(
                                                    padding:
                                                        EdgeInsets.symmetric(
                                                          horizontal: 7,
                                                          vertical: 5,
                                                        ),
                                                    child: Icon(
                                                      Icons.remove_rounded,
                                                      size: 14,
                                                      color: Color(0xFF475569),
                                                    ),
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: 44,
                                                  height: 28,
                                                  child: TextField(
                                                    controller:
                                                        textCtrls[matId],
                                                    keyboardType:
                                                        TextInputType.number,
                                                    textAlign: TextAlign.center,
                                                    style: const TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Color(0xFF0F172A),
                                                    ),
                                                    decoration:
                                                        const InputDecoration(
                                                          isDense: true,
                                                          contentPadding:
                                                              EdgeInsets.zero,
                                                          border:
                                                              InputBorder.none,
                                                        ),
                                                    onChanged: (val) {
                                                      int parsed =
                                                          int.tryParse(val) ??
                                                          0;
                                                      if (parsed >
                                                          maxAvailable) {
                                                        parsed = maxAvailable;
                                                        textCtrls[matId]!.text =
                                                            parsed.toString();
                                                        textCtrls[matId]!
                                                                .selection =
                                                            TextSelection.fromPosition(
                                                              TextPosition(
                                                                offset:
                                                                    textCtrls[matId]!
                                                                        .text
                                                                        .length,
                                                              ),
                                                            );
                                                      }
                                                      setStateDialog(() {
                                                        tempLinks[linkIndex]['used_qty'] =
                                                            parsed;
                                                      });
                                                    },
                                                  ),
                                                ),
                                                InkWell(
                                                  onTap: () {
                                                    if (currentUsed <
                                                        maxAvailable) {
                                                      int nextVal =
                                                          currentUsed + 1;
                                                      textCtrls[matId]?.text =
                                                          nextVal.toString();
                                                      setStateDialog(() {
                                                        tempLinks[linkIndex]['used_qty'] =
                                                            nextVal;
                                                      });
                                                    }
                                                  },
                                                  borderRadius:
                                                      const BorderRadius.horizontal(
                                                        right: Radius.circular(
                                                          7,
                                                        ),
                                                      ),
                                                  child: const Padding(
                                                    padding:
                                                        EdgeInsets.symmetric(
                                                          horizontal: 7,
                                                          vertical: 5,
                                                        ),
                                                    child: Icon(
                                                      Icons.add_rounded,
                                                      size: 14,
                                                      color: Color(0xFF475569),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),

                      // Sticky Action Footer
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        decoration: const BoxDecoration(
                          color: Color(0xFFF8FAFC),
                          border: Border(
                            top: BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              "${tempLinks.length} material(s) linked",
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF64748B),
                              ),
                            ),
                            Row(
                              children: [
                                OutlinedButton(
                                  onPressed: () => Navigator.pop(context),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF475569),
                                    side: const BorderSide(
                                      color: Color(0xFFCBD5E1),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 9,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  child: const Text("Cancel"),
                                ),
                                const SizedBox(width: 10),
                                ElevatedButton.icon(
                                  onPressed: () {
                                    setState(() {
                                      _outputItems[productIndex]['linked_materials'] =
                                          tempLinks;
                                    });
                                    Navigator.pop(context);
                                  },
                                  icon: const Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                  ),
                                  label: const Text("Save Links"),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: primaryColor,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 9,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    elevation: 0,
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
              ),
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _snackBarDebounce?.cancel();
    _billNoCtrl.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _placeCtrl.dispose();
    _costCtrl.dispose();
    _detailsCtrl.dispose();
    _advanceCtrl.dispose();
    _scrapCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final bool isCompact = screenSize.width < 600;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isCompact ? 8 : 16,
        vertical: isCompact ? 12 : 20,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(isCompact ? 16 : 20),
        child: Container(
          constraints: BoxConstraints(
            maxWidth: 620,
            maxHeight: screenSize.height * (isCompact ? 0.93 : 0.9),
          ),
          child: ScaffoldMessenger(
            key: _scaffoldMessengerKey,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: Column(
                children: [
                  _buildHeader(isCompact),
                  Expanded(
                    child: Container(
                      color: Colors.white,
                      child: SingleChildScrollView(
                        padding: EdgeInsets.symmetric(
                          horizontal: isCompact ? 12 : 24,
                          vertical: isCompact ? 14 : 22,
                        ),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        child: Form(
                          key: _formKey,
                          child: Column(
                            children: [
                              _buildSectionCard(
                                title: "Client Information",
                                icon: Icons.person_outline,
                                isCompact: isCompact,
                                content: _buildClientInfo(isCompact),
                              ),
                              const SizedBox(height: 16),
                              _buildItemsEditor(isCompact),
                              const SizedBox(height: 16),
                              _buildSectionCard(
                                title: "Job Requirements",
                                icon: Icons.assignment_outlined,
                                isCompact: isCompact,
                                content: _buildJobDetails(isCompact),
                              ),
                              const SizedBox(height: 16),
                              _buildSectionCard(
                                title: "Financial Ledger",
                                icon: Icons.account_balance_wallet_outlined,
                                isCompact: isCompact,
                                content: _buildFinancialLedger(isCompact),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  _buildFooter(isCompact),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildItemsEditor(bool isCompact) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          "1. Input Materials (Raw)",
          icon: Icons.download_rounded,
        ),
        Container(
          padding: EdgeInsets.all(isCompact ? 10 : 12),
          decoration: _boxDecoration(Colors.orange[50]!, Colors.orange),
          child: Column(
            children: [
              ..._inputItems.asMap().entries.map(
                (entry) => _buildMaterialRow(entry.key, isCompact),
              ),
              _addButton(
                "Add Material",
                () => setState(
                  () => _inputItems.add({
                    'id': _generateId('mat'),
                    'name': '',
                    'qty': 0,
                  }),
                ),
                color: Colors.deepOrange,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _sectionHeader(
          "2. Output Products (To Make)",
          icon: Icons.upload_rounded,
        ),
        Container(
          padding: EdgeInsets.all(isCompact ? 10 : 12),
          decoration: _boxDecoration(Colors.blue[50]!, Colors.blue),
          child: Column(
            children: [
              ..._outputItems.asMap().entries.map(
                (entry) => _buildProductRow(entry.key, isCompact),
              ),
              _addButton(
                "Add Product",
                () => setState(
                  () => _outputItems.add({
                    'id': _generateId('prod'),
                    'name': '',
                    'qty': 0,
                    'rate': 0.0,
                    'linked_materials': <Map<String, dynamic>>[],
                  }),
                ),
                color: Colors.blue,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMaterialNameField(int index, bool isCompact) {
    return AutocompleteKeyboardScope(
      builder: (scopeCtx, isOpen) => Autocomplete<String>(
        optionsBuilder: (v) => v.text.isEmpty
            ? const Iterable.empty()
            : _knownItems.where(
                (o) => o.toLowerCase().contains(v.text.toLowerCase()),
              ),
        onSelected: (s) => setState(() => _inputItems[index]['name'] = s),
        optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
        optionsViewBuilder: (context, onSelected, options) {
          return ScrollableAutocompleteOptions<String>(
            options: options,
            onSelected: onSelected,
            preferredWidth: isCompact ? null : 280,
            maxHeight: 220,
            isOpenNotifier: isOpen,
            itemBuilder: (ctx, option) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                option,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Colors.black87,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );
        },
        fieldViewBuilder: (ctx, ctrl, focus, submit) {
          if (!focus.hasFocus &&
              ctrl.text != (_inputItems[index]['name'] ?? '')) {
            ctrl.text = _inputItems[index]['name'] ?? '';
          }
          return AutocompleteKeyboardTarget(
            focusNode: focus,
            onFieldSubmitted: submit,
            isOptionsOpen: isOpen,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 42),
              child: TextFormField(
                controller: ctrl,
                focusNode: focus,
                minLines: 1,
                maxLines: 2,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.next,
                decoration: _itemInputDec("Material Name", Colors.orange),
                onChanged: (v) => _inputItems[index]['name'] = v,
                onFieldSubmitted: (_) => submit(),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMaterialRow(int index, bool isCompact) {
    int totalQty = _inputItems[index]['qty'];
    int remaining = _getRemainingQty(_inputItems[index]['id'], totalQty);

    final Color remColor = remaining < 0
        ? Colors.red
        : (remaining == 0 ? Colors.green[700]! : Colors.orange[800]!);

    final Widget removeBtn = IconButton(
      icon: Icon(Icons.remove_circle_outline, color: Colors.red[300]),
      padding: isCompact ? EdgeInsets.zero : const EdgeInsets.all(8),
      constraints: isCompact
          ? const BoxConstraints(minWidth: 30, minHeight: 30)
          : null,
      onPressed: () => setState(() {
        String delId = _inputItems[index]['id'];
        for (var out in _outputItems) {
          List links = out['linked_materials'] ?? [];
          links.removeWhere((l) => l['id'] == delId);
        }
        _inputItems.removeAt(index);
      }),
    );

    if (isCompact) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.orange.withValues(alpha: 0.28)),
        ),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildMaterialNameField(index, true)),
                const SizedBox(width: 4),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: removeBtn,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: totalQty == 0 ? null : totalQty.toString(),
                    keyboardType: TextInputType.number,
                    decoration: _itemInputDec(
                      "0",
                      Colors.transparent,
                      labelText: "Qty",
                    ),
                    onChanged: (v) {
                      setState(() {
                        _inputItems[index]['qty'] = int.tryParse(v) ?? 0;
                      });
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: remaining > 0
                          ? const Color(0xFFFFF7ED)
                          : (remaining == 0 && totalQty > 0
                                ? const Color(0xFFDCFCE7)
                                : const Color(0xFFF8FAFC)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: remaining < 0
                            ? Colors.red.withValues(alpha: 0.4)
                            : Colors.orange.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      "Rem: $remaining",
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: totalQty > 0 ? remColor : Colors.grey[600],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 4, child: _buildMaterialNameField(index, false)),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  initialValue: totalQty == 0 ? null : totalQty.toString(),
                  keyboardType: TextInputType.number,
                  decoration: _itemInputDec("Qty", Colors.transparent),
                  onChanged: (v) {
                    setState(() {
                      _inputItems[index]['qty'] = int.tryParse(v) ?? 0;
                    });
                  },
                ),
                if (totalQty > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, left: 4),
                    child: Text(
                      "Rem: $remaining",
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: remColor,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          removeBtn,
        ],
      ),
    );
  }

  Widget _buildProductNameField(int index, bool isCompact) {
    return AutocompleteKeyboardScope(
      builder: (scopeCtx, isOpen) => Autocomplete<String>(
        optionsBuilder: (v) => v.text.isEmpty
            ? const Iterable.empty()
            : _knownItems.where(
                (o) => o.toLowerCase().contains(v.text.toLowerCase()),
              ),
        onSelected: (s) {
          setState(() {
            _outputItems[index]['name'] = s;
            if (_historicalRates.containsKey(s)) {
              _outputItems[index]['rate'] = _historicalRates[s];
              _calculateTotal();
            }
          });
        },
        optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
        optionsViewBuilder: (context, onSelected, options) {
          return ScrollableAutocompleteOptions<String>(
            options: options,
            onSelected: onSelected,
            preferredWidth: isCompact ? null : 280,
            maxHeight: 220,
            isOpenNotifier: isOpen,
            itemBuilder: (ctx, option) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                option,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Colors.black87,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );
        },
        fieldViewBuilder: (ctx, ctrl, focus, submit) {
          if (!focus.hasFocus &&
              ctrl.text != (_outputItems[index]['name'] ?? '')) {
            ctrl.text = _outputItems[index]['name'] ?? '';
          }
          return AutocompleteKeyboardTarget(
            focusNode: focus,
            onFieldSubmitted: submit,
            isOptionsOpen: isOpen,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 42),
              child: TextFormField(
                controller: ctrl,
                focusNode: focus,
                minLines: 1,
                maxLines: 2,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.next,
                decoration: _itemInputDec("Product Name", Colors.blue),
                onChanged: (v) => _outputItems[index]['name'] = v,
                onFieldSubmitted: (_) => submit(),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildProductRow(int index, bool isCompact) {
    final List links = _outputItems[index]['linked_materials'] ?? [];
    final linkedCount = links.length;
    final isLinked = linkedCount > 0;

    final int qty = (_outputItems[index]['qty'] as num?)?.toInt() ?? 0;
    final double rate =
        (_outputItems[index]['rate'] as num?)?.toDouble() ?? 0.0;
    final double rowSubtotal = qty * rate;

    final Widget qtyField = TextFormField(
      initialValue: qty == 0 ? null : qty.toString(),
      keyboardType: TextInputType.number,
      decoration: _itemInputDec(
        isCompact ? "0" : "Qty",
        Colors.transparent,
        labelText: isCompact ? "Qty" : null,
      ),
      onChanged: (v) {
        setState(() {
          _outputItems[index]['qty'] = int.tryParse(v) ?? 0;
          _calculateTotal();
        });
      },
    );

    final Widget rateField = TextFormField(
      key: ValueKey(
        "rate_${_outputItems[index]['id']}_${_outputItems[index]['name']}",
      ),
      initialValue:
          _outputItems[index]['rate'] == 0.0 ||
              _outputItems[index]['rate'] == null
          ? null
          : _outputItems[index]['rate'].toString(),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: _itemInputDec(
        isCompact ? "0.0" : "Rate",
        Colors.transparent,
        labelText: isCompact ? "Rate (₹)" : null,
        prefixText: isCompact ? "₹ " : null,
      ),
      onChanged: (v) {
        setState(() {
          _outputItems[index]['rate'] = double.tryParse(v) ?? 0.0;
          _calculateTotal();
        });
      },
    );

    final Widget removeBtn = IconButton(
      icon: Icon(Icons.remove_circle_outline, color: Colors.red[300]),
      padding: isCompact ? EdgeInsets.zero : const EdgeInsets.all(8),
      constraints: isCompact
          ? const BoxConstraints(minWidth: 30, minHeight: 30)
          : null,
      onPressed: () => setState(() {
        _outputItems.removeAt(index);
        _calculateTotal();
      }),
    );

    final Widget linkRow = Padding(
      padding: EdgeInsets.only(top: isCompact ? 8 : 6, left: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: InkWell(
              onTap: () => _openLinkDialog(index),
              borderRadius: BorderRadius.circular(8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.rotate(
                    angle: 1.57,
                    child: Icon(
                      Icons.link,
                      size: 16,
                      color: isLinked ? primaryColor : Colors.grey,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: isLinked
                            ? primaryColor.withValues(alpha: 0.1)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isLinked
                              ? primaryColor
                              : Colors.grey.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        isLinked
                            ? "Uses $linkedCount materials"
                            : "Link used materials...",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isLinked
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: isLinked ? primaryColor : Colors.grey[600],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isCompact && rowSubtotal > 0) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                "= ₹${rowSubtotal.toStringAsFixed(0)}",
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF166534),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    if (isCompact) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.blue.withValues(alpha: 0.28)),
        ),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildProductNameField(index, true)),
                const SizedBox(width: 4),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: removeBtn,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: qtyField),
                const SizedBox(width: 8),
                Expanded(child: rateField),
              ],
            ),
            linkRow,
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 4, child: _buildProductNameField(index, false)),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: qtyField),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: rateField),
              removeBtn,
            ],
          ),
          linkRow,
        ],
      ),
    );
  }

  Widget _buildHeader(bool isCompact) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 16 : 20,
        vertical: isCompact ? 14 : 18,
      ),
      decoration: BoxDecoration(color: primaryColor),
      child: Row(
        children: [
          const Icon(Icons.edit_note, color: Colors.white, size: 26),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              "Editing Bill #${widget.job['bill_no'] ?? widget.job['id']}",
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white70),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard({
    required String title,
    required IconData icon,
    required Widget content,
    required bool isCompact,
  }) {
    return Container(
      padding: EdgeInsets.all(isCompact ? 12 : 16),
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: primaryColor),
              const SizedBox(width: 8),
              Text(
                title.toUpperCase(),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey[700],
                  letterSpacing: 1.1,
                ),
              ),
            ],
          ),
          Divider(height: isCompact ? 18 : 24),
          content,
        ],
      ),
    );
  }

  Widget _buildClientInfo(bool isCompact) {
    final phoneField = TextFormField(
      controller: _phoneCtrl,
      decoration: _inputDec("Phone Number", Icons.phone_android_rounded),
      keyboardType: TextInputType.phone,
    );

    final placeField = TextFormField(
      controller: _placeCtrl,
      decoration: _inputDec("Place / Location", Icons.location_on_rounded),
      textCapitalization: TextCapitalization.words,
    );

    return Column(
      children: [
        TextFormField(
          controller: _nameCtrl,
          decoration: _inputDec("Customer Name", Icons.person_rounded),
          validator: (v) => v!.isEmpty ? "Enter name" : null,
          textCapitalization: TextCapitalization.words,
        ),
        const SizedBox(height: 12),
        if (isCompact) ...[
          phoneField,
          const SizedBox(height: 12),
          placeField,
        ] else
          Row(
            children: [
              Expanded(child: phoneField),
              const SizedBox(width: 12),
              Expanded(child: placeField),
            ],
          ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _billNoCtrl,
          decoration: _inputDec("Bill Number", Icons.tag_rounded),
        ),
      ],
    );
  }

  Widget _buildJobDetails(bool isCompact) {
    return Column(
      children: [
        TextFormField(
          controller: _costCtrl,
          decoration:
              _inputDec(
                "Estimated Total Cost (₹)",
                Icons.payments_outlined,
              ).copyWith(
                suffixIcon: const Icon(
                  Icons.auto_awesome,
                  size: 16,
                  color: Colors.grey,
                ),
              ),
          keyboardType: TextInputType.number,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _detailsCtrl,
          decoration: _inputDec(
            "Work Instructions / Notes",
            Icons.notes_rounded,
          ),
          maxLines: 2,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(8),
                child: InputDecorator(
                  decoration: _inputDec("Deadline Date", Icons.event),
                  child: Text(
                    _deadline == null
                        ? "Not Set"
                        : DateFormat('dd MMM yyyy').format(_deadline!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            SizedBox(width: isCompact ? 10 : 12),
            Expanded(
              child: DropdownButtonFormField<String>(
                value: _status,
                isExpanded: true,
                decoration: _inputDec("Status", Icons.analytics_outlined),
                items: ['Nothing', 'Ongoing', 'Ready', 'Done']
                    .map(
                      (s) => DropdownMenuItem(
                        value: s,
                        child: Text(s, overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: (val) => setState(() => _status = val!),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFinancialLedger(bool isCompact) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: _advanceCtrl,
                keyboardType: TextInputType.number,
                decoration: _inputDec(
                  "Advance Paid (₹)",
                  Icons.payments_rounded,
                ),
              ),
            ),
            SizedBox(width: isCompact ? 8 : 12),
            Expanded(
              child: TextFormField(
                controller: _scrapCtrl,
                keyboardType: TextInputType.number,
                decoration: _inputDec(
                  "Scrap Deducted (₹)",
                  Icons.recycling_rounded,
                ),
              ),
            ),
          ],
        ),
        if (_paymentHistory.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            "PAYMENT HISTORY",
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: Colors.grey[600],
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: Colors.green[50],
              border: Border.all(color: Colors.green[200]!),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: _paymentHistory.map((p) {
                return ListTile(
                  dense: true,
                  leading: const Icon(
                    Icons.check_circle,
                    color: Colors.green,
                    size: 18,
                  ),
                  title: Text(
                    "₹${p['amount']}",
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: Text(
                    p['payment_date'] != null
                        ? DateFormat(
                            'dd MMM yyyy, hh:mm a',
                          ).format(DateTime.parse(p['payment_date']))
                        : 'Unknown Date',
                    style: TextStyle(fontSize: 12, color: Colors.green[800]),
                  ),
                );
              }).toList(),
            ),
          ),
        ] else ...[
          const SizedBox(height: 20),
          Center(
            child: Text(
              "No additional payments recorded yet.",
              style: TextStyle(
                color: Colors.grey[500],
                fontStyle: FontStyle.italic,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFooter(bool isCompact) {
    final Widget discardBtn = OutlinedButton(
      onPressed: () => Navigator.pop(context),
      style: OutlinedButton.styleFrom(
        padding: EdgeInsets.symmetric(
          horizontal: isCompact ? 16 : 20,
          vertical: isCompact ? 13 : 15,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: const Text("Discard"),
    );

    final Widget saveBtn = ElevatedButton.icon(
      onPressed: _isSaving ? null : _saveChanges,
      style: ElevatedButton.styleFrom(
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        padding: EdgeInsets.symmetric(
          horizontal: isCompact ? 20 : 32,
          vertical: isCompact ? 13 : 15,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: _isSaving
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : const Icon(Icons.check_circle_outline, size: 20),
      label: Text(_isSaving ? "Saving..." : "Save Changes"),
    );

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 14 : 24,
        vertical: isCompact ? 12 : 16,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Colors.grey[200]!)),
      ),
      child: isCompact
          ? Row(
              children: [
                discardBtn,
                const SizedBox(width: 10),
                Expanded(child: saveBtn),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [discardBtn, const SizedBox(width: 12), saveBtn],
            ),
    );
  }

  InputDecoration _inputDec(String label, IconData icon) {
    return InputDecoration(
      labelText: label,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      prefixIcon: Padding(
        padding: const EdgeInsets.only(left: 10, right: 6),
        child: Icon(icon, size: 18, color: Colors.grey[600]),
      ),
      prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 36),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      filled: true,
      fillColor: Colors.white,
    );
  }

  InputDecoration _itemInputDec(
    String hint,
    Color dotColor, {
    String? labelText,
    String? prefixText,
  }) {
    return InputDecoration(
      hintText: hint,
      labelText: labelText,
      prefixText: prefixText,
      prefixStyle: const TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.bold,
        color: Color(0xFF334155),
      ),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      prefixIcon: dotColor == Colors.transparent
          ? null
          : Padding(
              padding: const EdgeInsets.only(left: 10, right: 6),
              child: Icon(Icons.circle, size: 8, color: dotColor),
            ),
      prefixIconConstraints: dotColor == Colors.transparent
          ? null
          : const BoxConstraints(minWidth: 24, minHeight: 24),
    );
  }

  BoxDecoration _boxDecoration(Color bg, Color border) {
    return BoxDecoration(
      color: bg,
      border: Border.all(color: border.withOpacity(0.5)),
      borderRadius: BorderRadius.circular(12),
    );
  }

  Widget _sectionHeader(String title, {IconData? icon}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Colors.grey[700]),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.grey[700],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _addButton(String label, VoidCallback onTap, {required Color color}) =>
      TextButton.icon(
        onPressed: onTap,
        icon: Icon(Icons.add_circle_outline, size: 18, color: color),
        label: Text(label, style: TextStyle(color: color)),
      );

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _deadline ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      builder: (context, child) => Theme(
        data: Theme.of(
          context,
        ).copyWith(colorScheme: ColorScheme.light(primary: primaryColor)),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _deadline = picked);
  }

  Future<void> _saveChanges() async {
    HapticFeedback.lightImpact();
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    try {
      String itemsJson = jsonEncode({
        "in": _inputItems
            .where((e) => e['name'].toString().isNotEmpty)
            .toList(),
        "out": _outputItems
            .where((e) => e['name'].toString().isNotEmpty)
            .toList(),
      });

      String matSummary = _inputItems.isNotEmpty ? _inputItems[0]['name'] : "-";
      if (_inputItems.length > 1) matSummary += " +${_inputItems.length - 1}";

      String prodSummary = _outputItems.isNotEmpty
          ? _outputItems[0]['name']
          : "-";
      if (_outputItems.length > 1)
        prodSummary += " +${_outputItems.length - 1}";

      int targetQty = _outputItems.fold(
        0,
        (sum, item) => sum + (item['qty'] as int),
      );
      int givenQty = _inputItems.fold(
        0,
        (sum, item) => sum + (item['qty'] as int),
      );

      final String? existingCompletedAt =
          widget.job['completed_at']?.toString().trim();
      final String? nextCompletedAt = (_status == 'Ready' || _status == 'Done')
          ? ((existingCompletedAt != null && existingCompletedAt.isNotEmpty)
                ? existingCompletedAt
                : (_status == 'Done' ? DateTime.now().toIso8601String() : null))
          : null;

      Map<String, dynamic> updatedJob = {
        'id': widget.job['id'],
        'bill_no': _billNoCtrl.text.trim(),
        'client_name': _nameCtrl.text.trim(),
        'client_place': _placeCtrl.text.trim(),
        'client_phone': _phoneCtrl.text.trim(),
        'items': itemsJson,
        'material_brought': matSummary,
        'qty_given': givenQty,
        'product_type': prodSummary,
        'target_qty': targetQty,
        'total_cost': double.tryParse(_costCtrl.text) ?? 0.0,
        'work_details': _detailsCtrl.text.trim(),
        'status': _status,
        'completed_at': nextCompletedAt,
        'deadline_date': _deadline?.toIso8601String(),
        'advance_paid': double.tryParse(_advanceCtrl.text) ?? 0.0,
        'scrap_value': double.tryParse(_scrapCtrl.text) ?? 0.0,
      };

      await DatabaseHelper.instance.updateJob(updatedJob);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _scaffoldMessengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text("Save failed: $e"),
          behavior: SnackBarBehavior.floating,
        ),
      );
      setState(() => _isSaving = false);
    }
  }
}
