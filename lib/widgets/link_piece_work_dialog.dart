import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../database_helper.dart';
import 'scrollable_autocomplete_options.dart';

/// Modal dialog for linking piece-rate worker tasks to a job/bill,
/// with task-name autocomplete and automatic rate pre-fill when known.
class LinkPieceWorkDialog extends StatefulWidget {
  final Color primaryColor;
  final List<dynamic> predefinedItems;
  final List<Map<String, dynamic>> taskCatalog;
  final int? workerId;
  final String dayKey;
  final List<dynamic> currentDayTasks;
  final Map<String, dynamic> attendanceMap;
  final ValueChanged<Map<String, dynamic>> onAdd;

  const LinkPieceWorkDialog({
    super.key,
    this.primaryColor = const Color(0xFF1A237E),
    required this.predefinedItems,
    required this.taskCatalog,
    required this.workerId,
    required this.dayKey,
    required this.currentDayTasks,
    required this.attendanceMap,
    required this.onAdd,
  });

  @override
  State<LinkPieceWorkDialog> createState() => _LinkPieceWorkDialogState();
}

class _LinkPieceWorkDialogState extends State<LinkPieceWorkDialog> {
  final _pageCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _nameFocus = FocusNode();
  final _qtyCtrl = TextEditingController();
  final _rateCtrl = TextEditingController();

  bool _isSearchingJob = false;
  String? _linkedClientName;
  bool _isJobFound = false;
  String _canonicalBillKey = '';
  Map<String, dynamic>? _matchedJob;
  int _jobTargetQty = 0;
  List<Map<String, dynamic>> _taskBreakdown = [];
  int _lookupSeq = 0;
  String? _validationError;
  String? _lastAutoFilledRate;

  double _doneForTaskName(String taskName) {
    final key = taskName.trim().toLowerCase();
    if (key.isEmpty) return 0.0;
    for (final entry in _taskBreakdown) {
      if (entry['key'] == key) {
        return (entry['qty'] as num?)?.toDouble() ?? 0.0;
      }
    }
    return 0.0;
  }

  double get _totalLoggedAcrossTasks => _taskBreakdown.fold(
    0.0,
    (sum, e) => sum + ((e['qty'] as num?)?.toDouble() ?? 0.0),
  );

  @override
  void dispose() {
    _pageCtrl.dispose();
    _nameCtrl.dispose();
    _nameFocus.dispose();
    _qtyCtrl.dispose();
    _rateCtrl.dispose();
    super.dispose();
  }

  Future<void> _onBillChanged(String val) async {
    final trimmed = val.trim();
    final seq = ++_lookupSeq;
    if (trimmed.isEmpty) {
      setState(() {
        _linkedClientName = null;
        _isSearchingJob = false;
        _isJobFound = false;
        _canonicalBillKey = '';
        _matchedJob = null;
        _jobTargetQty = 0;
        _taskBreakdown = [];
      });
      return;
    }

    setState(() => _isSearchingJob = true);
    final job = await DatabaseHelper.instance.getJobByBillNo(trimmed);
    List<Map<String, dynamic>> otherWorkersBreakdown = [];
    int targetQty = 0;
    String matchedKey = trimmed;

    if (job != null) {
      targetQty = DatabaseHelper.extractJobTargetQty(job);
      matchedKey = DatabaseHelper.resolveJobBillKey(job);
      otherWorkersBreakdown =
          await DatabaseHelper.instance.getPieceDoneBreakdownForJob(
            matchedKey,
            job: job,
            excludeWorkerId: widget.workerId,
          );
    }

    if (!mounted || seq != _lookupSeq) return;

    setState(() {
      _isSearchingJob = false;
      if (job != null) {
        _isJobFound = true;
        _matchedJob = job;
        _canonicalBillKey = matchedKey;
        final cName = (job['client_name'] ?? '').toString().trim();
        _linkedClientName = cName.isNotEmpty ? cName : 'Unknown Client';
        _jobTargetQty = targetQty;

        final totalsByKey = <String, double>{};
        final namesByKey = <String, String>{};
        for (final entry in otherWorkersBreakdown) {
          final key = (entry['key'] ?? '').toString();
          final name = (entry['name'] ?? '').toString();
          final qty = (entry['qty'] as num?)?.toDouble() ?? 0.0;
          if (key.isEmpty || qty <= 0) continue;
          namesByKey.putIfAbsent(key, () => name);
          totalsByKey[key] = (totalsByKey[key] ?? 0.0) + qty;
        }
        DatabaseHelper.accumulateAttendanceMapPiecesByName(
          widget.attendanceMap,
          matchedKey,
          totalsByKey,
          namesByKey,
          job: job,
          excludeDateKey: widget.dayKey,
        );
        DatabaseHelper.accumulateTasksPiecesByName(
          widget.currentDayTasks,
          matchedKey,
          totalsByKey,
          namesByKey,
          job: job,
          taskDate: widget.dayKey,
        );
        _taskBreakdown = DatabaseHelper.buildPieceTaskBreakdownList(
          totalsByKey,
          namesByKey,
        );
      } else {
        _isJobFound = false;
        _matchedJob = null;
        _canonicalBillKey = '';
        _linkedClientName = 'No matching job found';
        _jobTargetQty = 0;
        _taskBreakdown = [];
      }
    });
  }

  void _applyTaskSuggestion(
    Map<String, dynamic> option, {
    bool unfocusTaskField = false,
  }) {
    if (unfocusTaskField) _nameFocus.unfocus();
    final taskName = (option['name'] ?? '').toString().trim();
    final rate = (option['rate'] as num?)?.toDouble() ?? 0.0;
    final rateStr = rate > 0 ? DatabaseHelper.formatPieceRate(rate) : '';

    setState(() {
      if (_nameCtrl.text != taskName) {
        _nameCtrl.value = TextEditingValue(
          text: taskName,
          selection: TextSelection.collapsed(offset: taskName.length),
        );
      }
      if (rateStr.isNotEmpty) {
        _rateCtrl.text = rateStr;
        _lastAutoFilledRate = rateStr;
      }
      _validationError = null;
    });
  }

  void _handleTaskNameChanged(String value) {
    final matched = DatabaseHelper.matchPieceTaskByName(
      widget.taskCatalog,
      value,
    );
    final currentRate = _rateCtrl.text.trim();
    final canAutoManageRate =
        currentRate.isEmpty ||
        (_lastAutoFilledRate != null && currentRate == _lastAutoFilledRate);

    setState(() {
      if (matched != null && canAutoManageRate) {
        final rateStr = DatabaseHelper.formatPieceRate(
          (matched['rate'] as num).toDouble(),
        );
        if (_rateCtrl.text != rateStr) _rateCtrl.text = rateStr;
        _lastAutoFilledRate = rateStr;
      } else if (matched == null &&
          _lastAutoFilledRate != null &&
          currentRate == _lastAutoFilledRate) {
        _rateCtrl.clear();
        _lastAutoFilledRate = null;
      }
      _validationError = null;
    });
  }

  void _submit() {
    final taskName = _nameCtrl.text.trim();
    final q = double.tryParse(_qtyCtrl.text.trim());
    final r = double.tryParse(_rateCtrl.text.trim());
    if (taskName.isEmpty || q == null || q <= 0 || r == null || r <= 0) {
      setState(() {
        _validationError =
            'Enter a Task Name, valid Total Pieces (> 0), and Rate (> 0).';
      });
      return;
    }

    widget.onAdd({
      'id': DateTime.now().millisecondsSinceEpoch.toString(),
      'job_id': _isJobFound && _matchedJob != null
          ? (_matchedJob!['id'] as num?)?.toInt()
          : null,
      'page_no': _isJobFound && _canonicalBillKey.isNotEmpty
          ? _canonicalBillKey
          : _pageCtrl.text.trim(),
      'name': taskName,
      'qty': q,
      'rate': r,
      'total': q * r,
      'client_name': _isJobFound ? _linkedClientName : null,
    });
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final excludeWinSemantics =
        defaultTargetPlatform == TargetPlatform.windows;
    final qPreview = double.tryParse(_qtyCtrl.text.trim()) ?? 0;
    final rPreview = double.tryParse(_rateCtrl.text.trim()) ?? 0;
    final subtotalPreview = qPreview * rPreview;
    final enteringNow = qPreview > 0 ? qPreview : 0.0;
    final selectedTaskName = _nameCtrl.text.trim();
    final hasSelectedTask = selectedTaskName.isNotEmpty;
    final taskAlreadyDone = hasSelectedTask
        ? _doneForTaskName(selectedTaskName)
        : 0.0;
    final totalDoneWithInput =
        (hasSelectedTask ? taskAlreadyDone : 0.0) + enteringNow;
    final double remainingAfter = _jobTargetQty - totalDoneWithInput;

    return ExcludeSemantics(
      excluding: excludeWinSemantics,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildHeader(),
                Flexible(
                  child: Container(
                    color: Colors.white,
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (widget.predefinedItems.isNotEmpty) ...[
                            const Text(
                              'Quick Select:',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: widget.predefinedItems
                                  .whereType<Map>()
                                  .map(
                                    (item) => ActionChip(
                                      backgroundColor: Colors.blue[50],
                                      label: Text(
                                        '${item['name']} (₹${DatabaseHelper.formatPieceRate((item['rate'] as num?)?.toDouble() ?? 0)})',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: Colors.blue,
                                        ),
                                      ),
                                      onPressed: () => _applyTaskSuggestion(
                                        Map<String, dynamic>.from(item),
                                        unfocusTaskField: true,
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                            const SizedBox(height: 14),
                          ],
                          TextField(
                            controller: _pageCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Bill No / Job ID (Optional)',
                              prefixIcon: Icon(Icons.receipt_long),
                              border: OutlineInputBorder(),
                            ),
                            onChanged: _onBillChanged,
                          ),
                          if (_isSearchingJob)
                            const Padding(
                              padding: EdgeInsets.only(top: 8.0, left: 12.0),
                              child: Text(
                                'Searching...',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                            )
                          else if (_linkedClientName != null)
                            _buildJobStatusBanner(
                              selectedTaskName: selectedTaskName,
                              taskAlreadyDone: taskAlreadyDone,
                              enteringNow: enteringNow,
                              totalDoneWithInput: totalDoneWithInput,
                              remainingAfter: remainingAfter,
                            ),
                          const SizedBox(height: 14),
                          _buildTaskNameField(excludeWinSemantics),
                          const SizedBox(height: 14),
                          _buildQtyAndRateRow(),
                          if (subtotalPreview > 0) ...[
                            const SizedBox(height: 12),
                            _buildSubtotalBanner(subtotalPreview),
                          ],
                          if (_validationError != null) ...[
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                const Icon(
                                  Icons.error_outline,
                                  color: Colors.red,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    _validationError!,
                                    style: const TextStyle(
                                      color: Colors.red,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 18),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Cancel'),
                              ),
                              const SizedBox(width: 10),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: widget.primaryColor,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                onPressed: _submit,
                                child: const Text('Add Task'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      width: double.infinity,
      color: widget.primaryColor,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.link_rounded,
              color: Colors.white,
              size: 19,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Link Piece Work to Job',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(
              Icons.close_rounded,
              color: Colors.white70,
              size: 20,
            ),
            onPressed: () => Navigator.pop(context),
            tooltip: 'Close',
            splashRadius: 18,
          ),
        ],
      ),
    );
  }

  Widget _buildJobStatusBanner({
    required String selectedTaskName,
    required double taskAlreadyDone,
    required double enteringNow,
    required double totalDoneWithInput,
    required double remainingAfter,
  }) {
    final bool hasTask = selectedTaskName.isNotEmpty;
    final String selectedKey = selectedTaskName.toLowerCase();
    final List<Map<String, dynamic>> otherTasks = hasTask
        ? _taskBreakdown.where((e) => e['key'] != selectedKey).toList()
        : _taskBreakdown;

    Widget buildStatusBadge(double rem) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: rem < 0
              ? Colors.orange[100]
              : rem == 0
              ? Colors.green[100]
              : const Color(0xFFE0E7FF),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          rem < 0
              ? 'Over +${DatabaseHelper.formatPieceQty(-rem)}'
              : rem == 0
              ? '0 Rem (Complete)'
              : '${DatabaseHelper.formatPieceQty(rem)} Rem',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: rem < 0
                ? Colors.orange[900]
                : rem == 0
                ? Colors.green[900]
                : widget.primaryColor,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8.0),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: _isJobFound
              ? Colors.green.withValues(alpha: 0.08)
              : Colors.orange.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _isJobFound
                ? Colors.green.withValues(alpha: 0.35)
                : Colors.orange.withValues(alpha: 0.3),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _isJobFound
                      ? Icons.check_circle_rounded
                      : Icons.warning_amber_rounded,
                  color: _isJobFound ? Colors.green[700] : Colors.orange,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _linkedClientName!,
                    style: TextStyle(
                      fontSize: 13,
                      color: _isJobFound
                          ? Colors.green[900]
                          : Colors.orange[800],
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (_isJobFound && _jobTargetQty > 0 && !hasTask)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE0E7FF),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Job Qty: $_jobTargetQty / task',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: widget.primaryColor,
                      ),
                    ),
                  ),
              ],
            ),
            if (_isJobFound && _jobTargetQty > 0) ...[
              if (hasTask || _taskBreakdown.isEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        hasTask
                            ? '$selectedTaskName: ${DatabaseHelper.formatPieceQty(taskAlreadyDone)} / $_jobTargetQty'
                                  '${enteringNow > 0 ? ' (+${DatabaseHelper.formatPieceQty(enteringNow)})' : ''}'
                            : 'Job Qty: $_jobTargetQty  •  Done: 0'
                                  '${enteringNow > 0 ? ' (+${DatabaseHelper.formatPieceQty(enteringNow)})' : ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.blueGrey[800],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    buildStatusBadge(remainingAfter),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: (totalDoneWithInput / _jobTargetQty).clamp(0.0, 1.0),
                    minHeight: 4,
                    backgroundColor: Colors.grey[200],
                    valueColor: AlwaysStoppedAnimation(
                      remainingAfter < 0
                          ? Colors.orange[700]!
                          : remainingAfter == 0
                          ? Colors.green[600]!
                          : widget.primaryColor,
                    ),
                  ),
                ),
              ],
              if (otherTasks.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: otherTasks.map((entry) {
                    final name = (entry['name'] ?? '').toString();
                    final done = (entry['qty'] as num?)?.toDouble() ?? 0.0;
                    final rem = _jobTargetQty - done;
                    final Color pillBg = rem < 0
                        ? Colors.orange[100]!
                        : rem == 0
                        ? Colors.green[100]!
                        : Colors.white;
                    final Color pillFg = rem < 0
                        ? Colors.orange[900]!
                        : rem == 0
                        ? Colors.green[800]!
                        : Colors.blueGrey[800]!;
                    final String suffix = rem < 0
                        ? ' (+${DatabaseHelper.formatPieceQty(-rem)})'
                        : rem == 0
                        ? ' ✓'
                        : ' (${DatabaseHelper.formatPieceQty(rem)} rem)';
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: pillBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: pillFg.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Text(
                        '$name: ${DatabaseHelper.formatPieceQty(done)}/$_jobTargetQty$suffix',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: pillFg,
                        ),
                      ),
                    );
                  }).toList(),
                ),
                if (!hasTask) ...[
                  const SizedBox(height: 6),
                  Text(
                    enteringNow > 0
                        ? 'Enter Task Name below to track these ${DatabaseHelper.formatPieceQty(enteringNow)} pcs.'
                        : 'Select or enter a Task Name to track its $_jobTargetQty pcs limit.',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: Colors.blueGrey[600],
                    ),
                  ),
                ],
              ],
            ] else if (_isJobFound &&
                (hasTask
                    ? totalDoneWithInput > 0
                    : (_totalLoggedAcrossTasks + enteringNow) > 0)) ...[
              const SizedBox(height: 6),
              Text(
                hasTask
                    ? '$selectedTaskName logged on this bill: ${DatabaseHelper.formatPieceQty(totalDoneWithInput)} pcs'
                    : 'Total logged on this bill: ${DatabaseHelper.formatPieceQty(_totalLoggedAcrossTasks + enteringNow)} pcs',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.blueGrey[700],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTaskNameField(bool excludeWinSemantics) {
    return AutocompleteKeyboardScope(
      builder: (scopeCtx, isOpen) => Autocomplete<Map<String, dynamic>>(
        textEditingController: _nameCtrl,
        focusNode: _nameFocus,
        optionsBuilder: (value) {
          if (!_nameFocus.hasFocus) {
            return const Iterable<Map<String, dynamic>>.empty();
          }
          return DatabaseHelper.filterPieceTaskCatalog(
            widget.taskCatalog,
            value.text,
          );
        },
        displayStringForOption: (option) => option['name'].toString(),
        optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
        onSelected: _applyTaskSuggestion,
        optionsViewBuilder: (optCtx, onSelected, options) {
          final box = _nameFocus.context?.findRenderObject() as RenderBox?;
          final fieldWidth = (box != null && box.hasSize)
              ? box.size.width
              : 360.0;
          return ExcludeSemantics(
            excluding: excludeWinSemantics,
            child: ScrollableAutocompleteOptions<Map<String, dynamic>>(
              options: options,
              onSelected: onSelected,
              preferredWidth: fieldWidth,
              maxHeight: 180,
              isOpenNotifier: isOpen,
              itemBuilder: (itemCtx, option) {
                final name = option['name'].toString();
                final rateStr = DatabaseHelper.formatPieceRate(
                  (option['rate'] as num).toDouble(),
                );
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEEF2FF),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '₹$rateStr / pc',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: widget.primaryColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
        fieldViewBuilder: (fieldCtx, controller, focusNode, onFieldSubmitted) {
          return AutocompleteKeyboardTarget(
            focusNode: focusNode,
            onFieldSubmitted: onFieldSubmitted,
            isOptionsOpen: isOpen,
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              decoration: const InputDecoration(
                labelText: 'Task Name',
                hintText: 'e.g. Welding, Grinding...',
                prefixIcon: Icon(Icons.work_outline),
                border: OutlineInputBorder(),
              ),
              onChanged: _handleTaskNameChanged,
              onSubmitted: (_) => onFieldSubmitted(),
            ),
          );
        },
      ),
    );
  }

  Widget _buildQtyAndRateRow() {
    return LayoutBuilder(
      builder: (_, box) {
        final qtyField = TextField(
          controller: _qtyCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Total Pieces',
            prefixIcon: Icon(Icons.format_list_numbered),
            border: OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {
            _validationError = null;
          }),
        );
        final rateField = TextField(
          controller: _rateCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Rate per Piece (₹)',
            prefixIcon: Icon(Icons.currency_rupee),
            border: OutlineInputBorder(),
          ),
          onChanged: (val) => setState(() {
            if (val.trim() != _lastAutoFilledRate) {
              _lastAutoFilledRate = null;
            }
            _validationError = null;
          }),
        );
        if (box.maxWidth < 380) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [qtyField, const SizedBox(height: 12), rateField],
          );
        }
        return Row(
          children: [
            Expanded(child: qtyField),
            const SizedBox(width: 12),
            Expanded(child: rateField),
          ],
        );
      },
    );
  }

  Widget _buildSubtotalBanner(double subtotalPreview) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.blueGrey[50],
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'Task Total',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.blueGrey[700],
            ),
          ),
          Text(
            '₹${subtotalPreview.round()}',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: widget.primaryColor,
            ),
          ),
        ],
      ),
    );
  }
}
