// pages/workers_page.dart — QuotiMate Workers Register Page
// Attendance tracking, daily rates, wage calculations, payouts, and project assignment.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../app_state.dart';
import '../models.dart';
import '../widgets/money_text.dart';

const _surface = Color(0xFF161B26);
const _bgCard = Color(0xFF1E2538);
const _border = Color(0xFF2A3045);
const _gold = Color(0xFFFFC107);
const _white38 = Color(0xFF616C88);
const _white70 = Color(0xFFB0B8D0);
const _green = Color(0xFF10B981);
const _red = Color(0xFFEF4444);
const _blue = Color(0xFF3B82F6);

enum WorkerSort { newest, name, balanceDesc, daysDesc, rateDesc }

class WorkersPage extends StatefulWidget {
  const WorkersPage({super.key});

  @override
  State<WorkersPage> createState() => _WorkersPageState();
}

class _WorkersPageState extends State<WorkersPage> {
  WorkerStatus? _statusFilter;
  String _search = '';
  WorkerSort _sort = WorkerSort.newest;
  final _dateFmt = DateFormat('dd MMM yyyy');

  @override
  Widget build(BuildContext context) {
    final appState = AppStateProvider.of(context);
    final currency = appState.currency;
    final now = DateTime.now();

    final filtered = appState.workers.where((w) {
      final matchStatus = _statusFilter == null || w.status == _statusFilter;
      final q = _search.toLowerCase();
      final matchSearch = q.isEmpty ||
          w.name.toLowerCase().contains(q) ||
          w.role.toLowerCase().contains(q) ||
          w.phone.toLowerCase().contains(q) ||
          (w.projectName ?? '').toLowerCase().contains(q);
      return matchStatus && matchSearch;
    }).toList();

    switch (_sort) {
      case WorkerSort.newest:
        filtered.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        break;
      case WorkerSort.name:
        filtered.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        break;
      case WorkerSort.balanceDesc:
        filtered.sort((a, b) => b.balance.compareTo(a.balance));
        break;
      case WorkerSort.daysDesc:
        filtered.sort((a, b) => b.totalDaysWorked.compareTo(a.totalDaysWorked));
        break;
      case WorkerSort.rateDesc:
        filtered.sort((a, b) => b.dailyRate.compareTo(a.dailyRate));
        break;
    }

    final totalWorkers = appState.workers.length;
    final activeWorkers = appState.workers.where((w) => w.status == WorkerStatus.active).length;
    final monthDays = appState.workers.fold<double>(
      0.0,
      (s, w) => s + w.daysInMonth(now.year, now.month),
    );
    final totalEarned = appState.workers.fold<double>(0.0, (s, w) => s + w.totalWagesEarned);
    final totalBalance = appState.workers.fold<double>(0.0, (s, w) => s + w.balance);

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── KPI Strip ───────────────────────────────────────────────────
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _kpi('Active Workers', '$activeWorkers / $totalWorkers', Icons.engineering_rounded, _gold),
                  const SizedBox(width: 12),
                  _kpi(
                    'Days (${DateFormat('MMM').format(now)})',
                    _fmtDays(monthDays),
                    Icons.calendar_today_rounded,
                    _blue,
                  ),
                  const SizedBox(width: 12),
                  _kpi('Total Earned', formatCompactAmount(totalEarned, currency), Icons.payments_rounded, _green),
                  const SizedBox(width: 12),
                  _kpi(
                    'Balance Due',
                    formatCompactAmount(totalBalance, currency),
                    Icons.account_balance_wallet_rounded,
                    totalBalance > 0 ? Colors.orange : _green,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ── Search & Sort Bar ───────────────────────────────────────────
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: TextField(
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Search workers by name, role, phone, or project...',
                        hintStyle: const TextStyle(color: _white38, fontSize: 13),
                        prefixIcon: const Icon(Icons.search, color: _white38, size: 18),
                        filled: true,
                        fillColor: _surface,
                        contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: _border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: _border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: _gold),
                        ),
                      ),
                      onChanged: (v) => setState(() => _search = v.trim()),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<WorkerSort>(
                  tooltip: 'Sort Workers',
                  color: _surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: _border),
                  ),
                  icon: Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: _surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _border),
                    ),
                    child: const Icon(Icons.sort_rounded, color: _gold, size: 20),
                  ),
                  onSelected: (s) => setState(() => _sort = s),
                  itemBuilder: (_) => [
                    _sortMenuItem(WorkerSort.newest, 'Recently Added', Icons.schedule),
                    _sortMenuItem(WorkerSort.name, 'Name (A–Z)', Icons.sort_by_alpha),
                    _sortMenuItem(WorkerSort.balanceDesc, 'Balance Due: High to Low', Icons.account_balance_wallet_outlined),
                    _sortMenuItem(WorkerSort.daysDesc, 'Days Worked: High to Low', Icons.calendar_today),
                    _sortMenuItem(WorkerSort.rateDesc, 'Daily Rate: High to Low', Icons.trending_up),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),

            // ── Status Filter Chips ─────────────────────────────────────────
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _filterChip('All (${appState.workers.length})', null),
                  ...WorkerStatus.values.map((s) {
                    final count = appState.workers.where((w) => w.status == s).length;
                    return _filterChip('${s.label} ($count)', s);
                  }),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ── Workers List ────────────────────────────────────────────────
            Expanded(
              child: filtered.isEmpty
                  ? _buildEmptyState(context, appState)
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 88),
                      itemCount: filtered.length,
                      itemBuilder: (ctx, idx) => _buildWorkerCard(context, appState, filtered[idx]),
                    ),
            ),
          ],
        ),
        Positioned(
          right: 0,
          bottom: 16,
          child: FloatingActionButton.extended(
            onPressed: () => _showWorkerFormDialog(context, appState),
            backgroundColor: _gold,
            foregroundColor: Colors.black,
            icon: const Icon(Icons.person_add_alt_1_rounded),
            label: const Text('New Worker', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    );
  }

  static String _fmtDays(double days) =>
      days == days.roundToDouble() ? days.toInt().toString() : days.toStringAsFixed(1);

  AttendanceEntry? _todayAttendance(Worker w) {
    final now = DateTime.now();
    for (final a in w.attendance) {
      if (a.date.year == now.year && a.date.month == now.month && a.date.day == now.day) {
        return a;
      }
    }
    return null;
  }

  Widget _kpi(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(color: _white70, fontSize: 11)),
              const SizedBox(height: 2),
              Text(value, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
            ],
          ),
        ],
      ),
    );
  }

  PopupMenuItem<WorkerSort> _sortMenuItem(WorkerSort val, String label, IconData icon) {
    final isSelected = _sort == val;
    return PopupMenuItem(
      value: val,
      child: Row(
        children: [
          Icon(icon, size: 16, color: isSelected ? _gold : _white70),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              color: isSelected ? _gold : Colors.white,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, WorkerStatus? status) {
    final isSelected = _statusFilter == status;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilterChip(
        label: Text(label),
        selected: isSelected,
        onSelected: (_) => setState(() => _statusFilter = status),
        backgroundColor: _surface,
        selectedColor: _gold.withValues(alpha: 0.2),
        labelStyle: TextStyle(
          color: isSelected ? _gold : _white70,
          fontSize: 12,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        ),
        side: BorderSide(color: isSelected ? _gold : _border),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, AppState appState) {
    final hasAny = appState.workers.isNotEmpty;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: _surface,
              shape: BoxShape.circle,
              border: Border.all(color: _border),
            ),
            child: const Icon(Icons.engineering_outlined, size: 48, color: _gold),
          ),
          const SizedBox(height: 16),
          Text(
            hasAny ? 'No matching workers' : 'No workers registered yet',
            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            hasAny
                ? 'Try clearing your search or status filter.'
                : 'Add site workers, log daily attendance, and track wages owed.',
            style: const TextStyle(color: _white70, fontSize: 13),
            textAlign: TextAlign.center,
          ),
          if (!hasAny) ...[
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () => _showWorkerFormDialog(context, appState),
              style: ElevatedButton.styleFrom(
                backgroundColor: _gold,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add First Worker', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWorkerCard(BuildContext context, AppState appState, Worker w) {
    final currency = appState.currency;
    final today = _todayAttendance(w);
    final balanceColor = w.balance > 0 ? Colors.orangeAccent : _green;

    return Card(
      color: _surface,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: _border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _showWorkerDetailSheet(context, appState, w.id),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: avatar + name/role + status pill
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: _gold.withValues(alpha: 0.14),
                    child: Text(
                      w.name.trim().isNotEmpty ? w.name.trim()[0].toUpperCase() : 'W',
                      style: const TextStyle(color: _gold, fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          w.name,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            w.role,
                            if (w.phone.isNotEmpty) w.phone,
                          ].join(' · '),
                          style: const TextStyle(color: _white70, fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: w.status.color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: w.status.color.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      w.status.label,
                      style: TextStyle(color: w.status.color, fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),

              if (w.projectName != null && w.projectName!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _blue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _blue.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.business_center_rounded, size: 13, color: _blue),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          w.projectName!,
                          style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 14),
              // Financial & Attendance strip
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: _bgCard,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _metricCol('Rate/day', formatAmount(w.dailyRate, currency), Colors.white),
                    ),
                    Expanded(
                      child: _metricCol('Days Worked', _fmtDays(w.totalDaysWorked), _blue),
                    ),
                    Expanded(
                      child: _metricCol('Earned', formatCompactAmount(w.totalWagesEarned, currency), _green),
                    ),
                    Expanded(
                      child: _metricCol('Balance', formatCompactAmount(w.balance, currency), balanceColor),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),
              // Quick Actions Row
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _quickActionBtn(
                    icon: today != null && today.fullDay ? Icons.check_circle : Icons.wb_sunny_outlined,
                    label: today != null && today.fullDay ? 'Present (Full)' : 'Mark Full Day',
                    color: today != null && today.fullDay ? _green : _gold,
                    filled: today != null && today.fullDay,
                    onTap: () {
                      final entry = AttendanceEntry(
                        id: 'att_${DateTime.now().millisecondsSinceEpoch}',
                        date: DateTime.now(),
                        fullDay: true,
                      );
                      appState.addWorkerAttendance(w.id, entry);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Marked ${w.name} Full Day today')),
                      );
                    },
                  ),
                  _quickActionBtn(
                    icon: today != null && !today.fullDay ? Icons.check_circle : Icons.timelapse_rounded,
                    label: today != null && !today.fullDay ? 'Present (Half)' : 'Half Day',
                    color: today != null && !today.fullDay ? _blue : _white70,
                    filled: today != null && !today.fullDay,
                    onTap: () {
                      final entry = AttendanceEntry(
                        id: 'att_${DateTime.now().millisecondsSinceEpoch}',
                        date: DateTime.now(),
                        fullDay: false,
                      );
                      appState.addWorkerAttendance(w.id, entry);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Marked ${w.name} Half Day today')),
                      );
                    },
                  ),
                  _quickActionBtn(
                    icon: Icons.payments_outlined,
                    label: 'Pay Wage',
                    color: _green,
                    onTap: () => _showAddPaymentDialog(context, appState, w),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metricCol(String label, String value, Color valueColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: _white38, fontSize: 10.5)),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(color: valueColor, fontSize: 13, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }

  Widget _quickActionBtn({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
    bool filled = false,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: filled ? color.withValues(alpha: 0.18) : _bgCard,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: filled ? color : _border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: filled ? color : Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Worker Detail Sheet ────────────────────────────────────────────────────

  void _showWorkerDetailSheet(BuildContext context, AppState appState, String workerId) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return AnimatedBuilder(
          animation: appState,
          builder: (ctx, _) {
            final w = appState.getWorker(workerId);
            if (w == null) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Worker not found', style: TextStyle(color: Colors.white)),
              );
            }
            final currency = appState.currency;
            return DraggableScrollableSheet(
              initialChildSize: 0.85,
              minChildSize: 0.5,
              maxChildSize: 0.95,
              expand: false,
              builder: (_, scrollCtrl) => DefaultTabController(
                length: 2,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                        ),
                      ),
                      const SizedBox(height: 14),
                      // Header
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 22,
                            backgroundColor: _gold.withValues(alpha: 0.15),
                            child: Text(
                              w.name.trim().isNotEmpty ? w.name.trim()[0].toUpperCase() : 'W',
                              style: const TextStyle(color: _gold, fontWeight: FontWeight.bold, fontSize: 18),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(w.name, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold)),
                                Text(
                                  '${w.role} · ${formatAmount(w.dailyRate, currency)}/day${w.phone.isNotEmpty ? ' · ${w.phone}' : ''}',
                                  style: const TextStyle(color: _white70, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Edit Worker',
                            icon: const Icon(Icons.edit_outlined, color: _gold),
                            onPressed: () => _showWorkerFormDialog(context, appState, existing: w),
                          ),
                          IconButton(
                            tooltip: 'Delete Worker',
                            icon: const Icon(Icons.delete_outline, color: _red),
                            onPressed: () => _confirmDeleteWorker(ctx, appState, w),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Summary Row
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _bgCard,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _border),
                        ),
                        child: Row(
                          children: [
                            Expanded(child: _metricCol('Total Days', _fmtDays(w.totalDaysWorked), _blue)),
                            Expanded(child: _metricCol('Gross Earned', formatAmount(w.totalWagesEarned, currency), _green)),
                            Expanded(child: _metricCol('Paid', formatAmount(w.totalPaid, currency), Colors.white)),
                            Expanded(
                              child: _metricCol(
                                'Balance Due',
                                formatAmount(w.balance, currency),
                                w.balance > 0 ? Colors.orangeAccent : _green,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      const TabBar(
                        indicatorColor: _gold,
                        labelColor: _gold,
                        unselectedLabelColor: _white70,
                        tabs: [
                          Tab(text: 'Attendance'),
                          Tab(text: 'Wage Payments'),
                        ],
                      ),
                      const SizedBox(height: 10),

                      Expanded(
                        child: TabBarView(
                          children: [
                            // Attendance Tab
                            Column(
                              children: [
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: ElevatedButton.icon(
                                    onPressed: () => _showAddAttendanceDialog(ctx, appState, w),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _gold,
                                      foregroundColor: Colors.black,
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                    ),
                                    icon: const Icon(Icons.add, size: 16),
                                    label: const Text('Log Attendance', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: w.attendance.isEmpty
                                      ? const Center(
                                          child: Text('No attendance logged yet', style: TextStyle(color: _white70)),
                                        )
                                      : ListView.builder(
                                          controller: scrollCtrl,
                                          itemCount: w.attendance.length,
                                          itemBuilder: (_, i) {
                                            final a = w.attendance[i];
                                            return Container(
                                              margin: const EdgeInsets.only(bottom: 8),
                                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                              decoration: BoxDecoration(
                                                color: _bgCard,
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(color: _border),
                                              ),
                                              child: Row(
                                                children: [
                                                  Icon(
                                                    a.fullDay ? Icons.wb_sunny : Icons.timelapse,
                                                    color: a.fullDay ? _green : _blue,
                                                    size: 18,
                                                  ),
                                                  const SizedBox(width: 10),
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment: CrossAxisAlignment.start,
                                                      children: [
                                                        Text(
                                                          '${_dateFmt.format(a.date)} · ${a.fullDay ? 'Full Day (1.0)' : 'Half Day (0.5)'}',
                                                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                                                        ),
                                                        if (a.notes.isNotEmpty)
                                                          Text(a.notes, style: const TextStyle(color: _white70, fontSize: 11.5)),
                                                      ],
                                                    ),
                                                  ),
                                                  Text(
                                                    formatAmount(a.days * w.dailyRate, currency),
                                                    style: const TextStyle(color: _green, fontWeight: FontWeight.bold, fontSize: 12.5),
                                                  ),
                                                  IconButton(
                                                    icon: const Icon(Icons.delete_outline, color: Colors.white38, size: 18),
                                                    onPressed: () => appState.deleteWorkerAttendance(w.id, a.id),
                                                  ),
                                                ],
                                              ),
                                            );
                                          },
                                        ),
                                ),
                              ],
                            ),

                            // Payments Tab
                            Column(
                              children: [
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: ElevatedButton.icon(
                                    onPressed: () => _showAddPaymentDialog(ctx, appState, w),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _green,
                                      foregroundColor: Colors.black,
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                    ),
                                    icon: const Icon(Icons.add, size: 16),
                                    label: const Text('Record Payment', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: w.payments.isEmpty
                                      ? const Center(
                                          child: Text('No wage payments recorded yet', style: TextStyle(color: _white70)),
                                        )
                                      : ListView.builder(
                                          itemCount: w.payments.length,
                                          itemBuilder: (_, i) {
                                            final p = w.payments[i];
                                            return Container(
                                              margin: const EdgeInsets.only(bottom: 8),
                                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                              decoration: BoxDecoration(
                                                color: _bgCard,
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(color: _border),
                                              ),
                                              child: Row(
                                                children: [
                                                  const Icon(Icons.payments_rounded, color: _green, size: 18),
                                                  const SizedBox(width: 10),
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment: CrossAxisAlignment.start,
                                                      children: [
                                                        Text(
                                                          _dateFmt.format(p.date),
                                                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                                                        ),
                                                        if (p.notes.isNotEmpty)
                                                          Text(p.notes, style: const TextStyle(color: _white70, fontSize: 11.5)),
                                                      ],
                                                    ),
                                                  ),
                                                  Text(
                                                    formatAmount(p.amount, currency),
                                                    style: const TextStyle(color: _green, fontWeight: FontWeight.bold, fontSize: 13),
                                                  ),
                                                  IconButton(
                                                    icon: const Icon(Icons.delete_outline, color: Colors.white38, size: 18),
                                                    onPressed: () => appState.deleteWorkerPayment(w.id, p.id),
                                                  ),
                                                ],
                                              ),
                                            );
                                          },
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

  // ── Dialogs ────────────────────────────────────────────────────────────────

  void _showWorkerFormDialog(BuildContext context, AppState appState, {Worker? existing}) {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final roleCtrl = TextEditingController(text: existing?.role ?? 'General Worker');
    final phoneCtrl = TextEditingController(text: existing?.phone ?? '');
    final rateCtrl = TextEditingController(
      text: existing != null && existing.dailyRate > 0 ? formatMoney(existing.dailyRate) : '',
    );
    var status = existing?.status ?? WorkerStatus.active;
    String? projectId = existing?.projectId;
    if (projectId != null && !appState.projects.any((p) => p.id == projectId)) {
      projectId = null;
    }

    const commonRoles = [
      'General Worker',
      'Foreman',
      'Painter',
      'Mason',
      'Electrician',
      'Plumber',
      'Carpenter',
    ];

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (dlgCtx, setDlgState) => AlertDialog(
          backgroundColor: _surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _border),
          ),
          title: Text(
            existing == null ? 'Add Worker' : 'Edit Worker',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _field(nameCtrl, 'Full Name *', Icons.person_outline),
                  const SizedBox(height: 12),
                  _field(roleCtrl, 'Role / Trade', Icons.work_outline),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: commonRoles
                        .map((r) => ActionChip(
                              label: Text(r, style: const TextStyle(fontSize: 11, color: Colors.white70)),
                              backgroundColor: _bgCard,
                              side: const BorderSide(color: _border),
                              onPressed: () => setDlgState(() => roleCtrl.text = r),
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  _field(phoneCtrl, 'Phone / WhatsApp', Icons.phone_outlined, keyboard: TextInputType.phone),
                  const SizedBox(height: 12),
                  TextField(
                    controller: rateCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: moneyInputFormatters(),
                    style: const TextStyle(color: Colors.white),
                    decoration: _inputDeco('Daily Rate (${appState.currency}) *', Icons.payments_outlined),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<WorkerStatus>(
                    initialValue: status,
                    dropdownColor: _bgCard,
                    style: const TextStyle(color: Colors.white),
                    decoration: _inputDeco('Status', Icons.flag_outlined),
                    items: WorkerStatus.values
                        .map((s) => DropdownMenuItem(value: s, child: Text(s.label)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlgState(() => status = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: projectId,
                    dropdownColor: _bgCard,
                    style: const TextStyle(color: Colors.white),
                    decoration: _inputDeco('Assigned Project (optional)', Icons.business_center_outlined),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('Unassigned')),
                      ...appState.projects.map(
                        (p) => DropdownMenuItem<String?>(
                          value: p.id,
                          child: Text(p.name, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ],
                    onChanged: (v) => setDlgState(() => projectId = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx),
              child: const Text('Cancel', style: TextStyle(color: _white70)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _gold, foregroundColor: Colors.black),
              onPressed: () {
                final name = nameCtrl.text.trim();
                final rate = parseMoney(rateCtrl.text) ?? 0.0;
                if (name.isEmpty || rate <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Please enter the worker name and a valid daily rate.')),
                  );
                  return;
                }
                final proj = projectId == null ? null : appState.getProject(projectId!);
                if (existing == null) {
                  final worker = Worker(
                    id: 'w_${DateTime.now().millisecondsSinceEpoch}',
                    name: name,
                    role: roleCtrl.text.trim().isEmpty ? 'General Worker' : roleCtrl.text.trim(),
                    phone: phoneCtrl.text.trim(),
                    dailyRate: rate,
                    status: status,
                    projectId: proj?.id,
                    projectName: proj?.name,
                  );
                  appState.addWorker(worker);
                } else {
                  existing
                    ..name = name
                    ..role = roleCtrl.text.trim().isEmpty ? 'General Worker' : roleCtrl.text.trim()
                    ..phone = phoneCtrl.text.trim()
                    ..dailyRate = rate
                    ..status = status
                    ..projectId = proj?.id
                    ..projectName = proj?.name;
                  appState.updateWorker(existing);
                }
                Navigator.pop(dlgCtx);
              },
              child: Text(existing == null ? 'Save Worker' : 'Update', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddAttendanceDialog(BuildContext context, AppState appState, Worker w) {
    var date = DateTime.now();
    var fullDay = true;
    final notesCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (dlgCtx, setDlgState) => AlertDialog(
          backgroundColor: _surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _border),
          ),
          title: Text('Log Attendance — ${w.name}', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today, color: _gold),
                title: Text(_dateFmt.format(date), style: const TextStyle(color: Colors.white)),
                subtitle: const Text('Tap to change date', style: TextStyle(color: _white70, fontSize: 12)),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: dlgCtx,
                    initialDate: date,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 7)),
                  );
                  if (picked != null) setDlgState(() => date = picked);
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('Full Day (1.0)'),
                      selected: fullDay,
                      selectedColor: _green.withValues(alpha: 0.2),
                      labelStyle: TextStyle(color: fullDay ? _green : _white70),
                      onSelected: (_) => setDlgState(() => fullDay = true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('Half Day (0.5)'),
                      selected: !fullDay,
                      selectedColor: _blue.withValues(alpha: 0.2),
                      labelStyle: TextStyle(color: !fullDay ? _blue : _white70),
                      onSelected: (_) => setDlgState(() => fullDay = false),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _field(notesCtrl, 'Notes (optional)', Icons.notes_outlined),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx),
              child: const Text('Cancel', style: TextStyle(color: _white70)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _gold, foregroundColor: Colors.black),
              onPressed: () {
                appState.addWorkerAttendance(
                  w.id,
                  AttendanceEntry(
                    id: 'att_${DateTime.now().millisecondsSinceEpoch}',
                    date: date,
                    fullDay: fullDay,
                    notes: notesCtrl.text.trim(),
                  ),
                );
                Navigator.pop(dlgCtx);
              },
              child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddPaymentDialog(BuildContext context, AppState appState, Worker w) {
    final amountCtrl = TextEditingController(
      text: w.balance > 0 ? formatMoney(w.balance) : '',
    );
    final notesCtrl = TextEditingController();
    var date = DateTime.now();

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (dlgCtx, setDlgState) => AlertDialog(
          backgroundColor: _surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _border),
          ),
          title: Text('Pay Wage — ${w.name}', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Outstanding balance: ${formatAmount(w.balance, appState.currency)}',
                style: TextStyle(
                  color: w.balance > 0 ? Colors.orangeAccent : _green,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: moneyInputFormatters(),
                style: const TextStyle(color: Colors.white),
                decoration: _inputDeco('Amount (${appState.currency}) *', Icons.payments_outlined),
              ),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today, color: _gold),
                title: Text(_dateFmt.format(date), style: const TextStyle(color: Colors.white)),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: dlgCtx,
                    initialDate: date,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 7)),
                  );
                  if (picked != null) setDlgState(() => date = picked);
                },
              ),
              const SizedBox(height: 8),
              _field(notesCtrl, 'Notes (e.g. M-Pesa, Advance)', Icons.notes_outlined),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx),
              child: const Text('Cancel', style: TextStyle(color: _white70)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _green, foregroundColor: Colors.black),
              onPressed: () {
                final amount = parseMoney(amountCtrl.text) ?? 0.0;
                if (amount <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Please enter a valid payment amount.')),
                  );
                  return;
                }
                appState.addWorkerPayment(
                  w.id,
                  WagePayment(
                    id: 'pay_${DateTime.now().millisecondsSinceEpoch}',
                    date: date,
                    amount: amount,
                    notes: notesCtrl.text.trim(),
                  ),
                );
                Navigator.pop(dlgCtx);
              },
              child: const Text('Record Payment', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteWorker(BuildContext sheetCtx, AppState appState, Worker w) {
    showDialog(
      context: sheetCtx,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: _surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: _border),
        ),
        title: const Text('Delete Worker?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'Remove ${w.name} and their attendance & payment history?',
          style: const TextStyle(color: _white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: const Text('Cancel', style: TextStyle(color: _white70)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _red, foregroundColor: Colors.white),
            onPressed: () {
              appState.deleteWorker(w.id);
              Navigator.pop(dlgCtx);
              Navigator.pop(sheetCtx);
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Widget _field(TextEditingController ctrl, String label, IconData icon, {TextInputType? keyboard}) {
    return TextField(
      controller: ctrl,
      keyboardType: keyboard,
      style: const TextStyle(color: Colors.white),
      decoration: _inputDeco(label, icon),
    );
  }

  InputDecoration _inputDeco(String label, IconData icon) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: _white70),
        prefixIcon: Icon(icon, color: _white38, size: 18),
        filled: true,
        fillColor: _bgCard,
        enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: _border)),
        focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: _gold)),
      );
}
