import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../providers.dart';
import '../services/google_drive_service.dart';
import '../widgets/job_card_mobile.dart';
import '../widgets/receipt_form.dart';

/// Looks up a single job by exact Bill # (or fallback ID if bill_no is blank).
/// Never matches partial substrings or client names so nearby bystanders cannot
/// see unrelated customer orders.
Map<String, dynamic>? findJobByExactBill(
  List<Map<String, dynamic>> jobs,
  String rawQuery,
) {
  String clean = rawQuery.trim();
  if (clean.startsWith('#')) {
    clean = clean.substring(1).trim();
  }
  if (clean.isEmpty) return null;
  final needle = clean.toLowerCase();

  for (final job in jobs) {
    final billNo = (job['bill_no'] ?? '').toString().trim();
    if (billNo.isNotEmpty && billNo.toLowerCase() == needle) {
      return job;
    }
  }
  for (final job in jobs) {
    final billNo = (job['bill_no'] ?? '').toString().trim();
    if (billNo.isEmpty && (job['id'] ?? '').toString().trim() == clean) {
      return job;
    }
  }
  return null;
}

/// Pure helper returning aggregate non-sensitive job queue counts by status.
Map<String, int> computeNeutralQueueCounts(List<Map<String, dynamic>> jobs) {
  int queued = 0;
  int ongoing = 0;
  int ready = 0;
  int done = 0;

  for (final j in jobs) {
    final status = (j['status'] ?? 'Nothing').toString();
    switch (status) {
      case 'Ongoing':
        ongoing++;
        break;
      case 'Ready':
        ready++;
        break;
      case 'Done':
        done++;
        break;
      default:
        queued++;
        break;
    }
  }

  return {
    'queued': queued,
    'ongoing': ongoing,
    'ready': ready,
    'done': done,
    'active': queued + ongoing + ready,
  };
}

/// Neutral "Cover Workspace" landing view displayed on startup so sensitive
/// client names, job items, and rupee amounts are never exposed to onlookers.
class CoverWorkspaceView extends ConsumerStatefulWidget {
  const CoverWorkspaceView({super.key});

  @override
  ConsumerState<CoverWorkspaceView> createState() => _CoverWorkspaceViewState();
}

class _CoverWorkspaceViewState extends ConsumerState<CoverWorkspaceView> {
  static const Color _primaryColor = Color(0xFF1A237E);
  static const Color _accentOrange = Color(0xFFFF6D00);

  final TextEditingController _billCtrl = TextEditingController();
  String _submittedBillQuery = '';
  bool _showQueueSummary = false;

  final List<_ChecklistItem> _checklist = [
    _ChecklistItem('Review incoming raw material measurements', false),
    _ChecklistItem('Update ongoing floor production status', false),
    _ChecklistItem('Verify dispatch challans before delivery', false),
    _ChecklistItem('Run daily Google Drive database backup', false),
  ];

  @override
  void dispose() {
    _billCtrl.dispose();
    super.dispose();
  }

  void _runBillLookup() {
    setState(() => _submittedBillQuery = _billCtrl.text.trim());
  }

  void _clearBillLookup() {
    _billCtrl.clear();
    setState(() => _submittedBillQuery = '');
  }

  String _greeting(DateTime now) {
    final hour = now.hour;
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }

  void _revealActiveJobs() {
    ref.read(coverWorkspaceVisibleProvider.notifier).state = false;
  }

  @override
  Widget build(BuildContext context) {
    final bool needsJobs = _showQueueSummary || _submittedBillQuery.isNotEmpty;
    final List<Map<String, dynamic>> allJobs = needsJobs
        ? (ref.watch(activeJobsProvider).valueOrNull ??
            const <Map<String, dynamic>>[])
        : const <Map<String, dynamic>>[];
    final counts = needsJobs
        ? computeNeutralQueueCounts(allJobs)
        : const {
            'queued': 0,
            'ongoing': 0,
            'ready': 0,
            'done': 0,
            'active': 0,
          };

    final now = DateTime.now();
    final isDesktop = MediaQuery.of(context).size.width >= 900;
    final dateLabel = DateFormat('EEEE, dd MMM yyyy').format(now);
    final isDriveConnected = GoogleDriveService.instance.isSignedIn;

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: Column(
        children: [
          // --- NEUTRAL HEADER BAR ---
          Container(
            width: double.infinity,
            padding: isDesktop
                ? const EdgeInsets.fromLTRB(24, 18, 24, 18)
                : const EdgeInsets.fromLTRB(20, 50, 20, 22),
            decoration: BoxDecoration(
              color: _primaryColor,
              borderRadius: BorderRadius.vertical(
                bottom: Radius.circular(isDesktop ? 14 : 24),
              ),
              border: const Border(
                bottom: BorderSide(color: Color(0xFF0F172A), width: 1),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: const [
                            Icon(
                              Icons.precision_manufacturing_outlined,
                              size: 14,
                              color: Colors.amberAccent,
                            ),
                            SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'WORKSHOP OVERVIEW',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _greeting(now),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: isDesktop ? 24 : 22,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'MICRO Fabrication Suite • $dateLabel',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.78),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isDesktop) ...[
                  const SizedBox(width: 16),
                  ElevatedButton.icon(
                    onPressed: _revealActiveJobs,
                    icon: const Icon(Icons.visibility_rounded, size: 18),
                    label: const Text(
                      'Open Active Jobs',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: _primaryColor,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // --- BODY ---
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(isDesktop ? 24 : 16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. QUICK COUNTER ACTIONS
                      _buildQuickActionsRow(context, isDesktop),
                      const SizedBox(height: 18),

                      // 2. DISCREET EXACT BILL # LOOKUP
                      _buildBillLookupCard(allJobs, isDesktop),
                      const SizedBox(height: 20),

                      // 3. COLLAPSIBLE FLOOR QUEUE SUMMARY (HIDDEN BY DEFAULT)
                      _buildCollapsibleQueueSection(counts, isDesktop),
                      const SizedBox(height: 22),

                      // 3. DAILY CHECKLIST + SYSTEM READINESS
                      if (isDesktop)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 3, child: _buildChecklistCard()),
                            const SizedBox(width: 16),
                            Expanded(
                              flex: 2,
                              child: _buildSystemStatusCard(isDriveConnected),
                            ),
                          ],
                        )
                      else ...[
                        _buildChecklistCard(),
                        const SizedBox(height: 16),
                        _buildSystemStatusCard(isDriveConnected),
                      ],
                      const SizedBox(height: 24),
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

  Widget _buildCollapsibleQueueSection(
    Map<String, int> counts,
    bool isDesktop,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => setState(() => _showQueueSummary = !_showQueueSummary),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const Icon(
                    Icons.layers_outlined,
                    size: 18,
                    color: _primaryColor,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'WORKSHOP FLOOR QUEUE (SUMMARY COUNTS)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF475569),
                        letterSpacing: 0.9,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    _showQueueSummary
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: _primaryColor,
                    size: 22,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_showQueueSummary) ...[
          const SizedBox(height: 10),
          _buildQueueGrid(counts, isDesktop),
        ],
      ],
    );
  }

  Widget _buildBillLookupCard(
    List<Map<String, dynamic>> allJobs,
    bool isDesktop,
  ) {
    final cleanSubmitted = _submittedBillQuery.startsWith('#')
        ? _submittedBillQuery.substring(1).trim()
        : _submittedBillQuery.trim();
    final matchedJob = cleanSubmitted.isNotEmpty
        ? findJobByExactBill(allJobs, cleanSubmitted)
        : null;

    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                Icon(
                  Icons.receipt_long_rounded,
                  color: _primaryColor,
                  size: 19,
                ),
                SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Quick Bill # Lookup (Single Order Only)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Enter an exact Bill # to view just that customer\'s order without exposing the rest of the list.',
              style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _billCtrl,
                    onSubmitted: (_) => _runBillLookup(),
                    onChanged: (v) {
                      if (v.trim().isEmpty && _submittedBillQuery.isNotEmpty) {
                        setState(() => _submittedBillQuery = '');
                      } else {
                        setState(() {});
                      }
                    },
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: Colors.black87,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Enter exact Bill # (e.g. 12)',
                      hintStyle: TextStyle(
                        color: Colors.grey[500],
                        fontSize: 13,
                      ),
                      prefixIcon: const Icon(
                        Icons.tag_rounded,
                        size: 18,
                        color: Color(0xFF64748B),
                      ),
                      suffixIcon: _billCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(
                                Icons.clear_rounded,
                                size: 18,
                                color: Colors.grey,
                              ),
                              tooltip: 'Clear Bill Lookup',
                              onPressed: _clearBillLookup,
                            )
                          : null,
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(
                          color: _primaryColor,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: _runBillLookup,
                  icon: const Icon(Icons.search_rounded, size: 17),
                  label: Text(
                    isDesktop ? 'Find Bill' : 'Find',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _primaryColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: EdgeInsets.symmetric(
                      horizontal: isDesktop ? 16 : 12,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ),
            if (cleanSubmitted.isNotEmpty) ...[
              const SizedBox(height: 14),
              if (matchedJob != null) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Showing Bill #$cleanSubmitted',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _primaryColor,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _clearBillLookup,
                      icon: const Icon(Icons.visibility_off_outlined, size: 15),
                      label: const Text(
                        'Hide Result',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: JobCardMobile(
                    job: matchedJob,
                    ref: ref,
                    margin: EdgeInsets.zero,
                  ),
                ),
              ] else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.search_off_rounded,
                        size: 18,
                        color: Color(0xFF64748B),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'No job found matching exact Bill #$cleanSubmitted.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildQuickActionsRow(BuildContext context, bool isDesktop) {
    final openJobsTile = _ActionTile(
      icon: Icons.dashboard_rounded,
      color: _primaryColor,
      title: 'Open Active Jobs',
      subtitle: 'Reveal full order cards & progress',
      primary: true,
      onTap: _revealActiveJobs,
    );
    final newJobTile = _ActionTile(
      icon: Icons.add_circle_rounded,
      color: _accentOrange,
      title: 'New Job Order',
      subtitle: 'Create a counter receipt without exposing list',
      onTap: () => ReceiptForm.show(context),
    );
    final settingsTile = _ActionTile(
      icon: Icons.cloud_done_rounded,
      color: const Color(0xFF0F766E),
      title: 'Sync & Settings',
      subtitle: 'Manage backups, PIN lock & preferences',
      onTap: () => ref.read(navIndexProvider.notifier).state = 4,
    );

    if (isDesktop) {
      return Row(
        children: [
          Expanded(child: openJobsTile),
          const SizedBox(width: 14),
          Expanded(child: newJobTile),
          const SizedBox(width: 14),
          Expanded(child: settingsTile),
        ],
      );
    }

    return Column(
      children: [
        openJobsTile,
        const SizedBox(height: 10),
        newJobTile,
        const SizedBox(height: 10),
        settingsTile,
      ],
    );
  }

  Widget _buildQueueGrid(Map<String, int> counts, bool isDesktop) {
    final items = [
      _StatTileData(
        label: 'Active Orders',
        count: counts['active'] ?? 0,
        icon: Icons.layers_rounded,
        color: _primaryColor,
      ),
      _StatTileData(
        label: 'Queued',
        count: counts['queued'] ?? 0,
        icon: Icons.pending_actions_rounded,
        color: const Color(0xFF64748B),
      ),
      _StatTileData(
        label: 'In Production',
        count: counts['ongoing'] ?? 0,
        icon: Icons.precision_manufacturing_rounded,
        color: const Color(0xFFD97706),
      ),
      _StatTileData(
        label: 'Ready for Dispatch',
        count: counts['ready'] ?? 0,
        icon: Icons.local_shipping_outlined,
        color: const Color(0xFF0284C7),
      ),
    ];

    if (isDesktop) {
      return Row(
        children: [
          for (int i = 0; i < items.length; i++) ...[
            Expanded(child: _buildStatCard(items[i])),
            if (i != items.length - 1) const SizedBox(width: 12),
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
      childAspectRatio: 1.75,
      children: items.map(_buildStatCard).toList(),
    );
  }

  Widget _buildStatCard(_StatTileData item) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: item.color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(item.icon, color: item.color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  item.count.toString(),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: item.color,
                  ),
                ),
                Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF475569),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChecklistCard() {
    final completedCount = _checklist.where((c) => c.done).length;
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.fact_check_outlined,
                        color: _primaryColor,
                        size: 20,
                      ),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Daily Counter Checklist',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0E7FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$completedCount / ${_checklist.length}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: _primaryColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 6),
            for (int i = 0; i < _checklist.length; i++)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: _primaryColor,
                value: _checklist[i].done,
                onChanged: (val) =>
                    setState(() => _checklist[i].done = val ?? false),
                title: Text(
                  _checklist[i].title,
                  style: TextStyle(
                    fontSize: 13,
                    color: _checklist[i].done
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF334155),
                    decoration: _checklist[i].done
                        ? TextDecoration.lineThrough
                        : TextDecoration.none,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSystemStatusCard(bool isDriveConnected) {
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
          const Row(
            children: [
              Icon(Icons.cloud_sync_outlined, color: _primaryColor, size: 20),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Workshop & Sync Status',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _statusPill(
            icon: isDriveConnected
                ? Icons.cloud_done_outlined
                : Icons.cloud_off_outlined,
            color: isDriveConnected
                ? const Color(0xFF0284C7)
                : const Color(0xFFD97706),
            title: isDriveConnected
                ? 'Cloud Backup Ready'
                : 'Local Offline Mode',
            subtitle: isDriveConnected
                ? 'Google Drive sync is connected.'
                : 'Connect Google Drive in Settings for auto-backup.',
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusPill({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: color,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF475569),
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

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final bool primary;
  final VoidCallback onTap;

  const _ActionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    this.primary = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: primary ? color : Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: primary ? color : const Color(0xFFE2E8F0),
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: primary
                      ? Colors.white.withValues(alpha: 0.16)
                      : color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  color: primary ? Colors.white : color,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: primary ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: primary
                            ? Colors.white.withValues(alpha: 0.8)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: primary ? Colors.white70 : Colors.grey[400],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatTileData {
  final String label;
  final int count;
  final IconData icon;
  final Color color;

  const _StatTileData({
    required this.label,
    required this.count,
    required this.icon,
    required this.color,
  });
}

class _ChecklistItem {
  final String title;
  bool done;

  _ChecklistItem(this.title, this.done);
}
