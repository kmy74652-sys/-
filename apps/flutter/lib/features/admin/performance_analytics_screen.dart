import 'dart:async';
import 'dart:typed_data';

import 'package:alshaeri_mobile/shared/task_display_text.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme.dart';
import '../../shared/app_shell.dart';
import '../../shared/report_pdf_theme.dart';
import '../../shared/task_delay.dart';
import '../../shared/task_missed_dates.dart';
import '../../shared/ui_labels.dart';
import '../../shared/user_error_messages.dart';

class PerformanceAnalyticsScreen extends StatefulWidget {
  const PerformanceAnalyticsScreen({super.key});

  @override
  State<PerformanceAnalyticsScreen> createState() =>
      _PerformanceAnalyticsScreenState();
}

class _PerformanceAnalyticsScreenState
    extends State<PerformanceAnalyticsScreen> {
  bool _loading = true;
  String? _error;
  String _search = '';
  String _sort = 'completion';
  String _taskSource = 'all';
  String _evaluationMode = 'all';
  String _evaluationScope = 'employees';
  int _chartMonths = 6;
  String? _employeeFilter;
  DateTime? _fromDate, _toDate;
  Map<String, String> _employeeOptions = {};
  List<_Employee> _employees = [];
  List<_Branch> _branches = [];
  Map<String, int> _reportStatusCounts = {};
  RealtimeChannel? _realtime;
  Timer? _refreshTimer;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _subscribeToChanges();
    _load();
  }

  void _subscribeToChanges() {
    final db = Supabase.instance.client;
    _realtime = db
        .channel('performance-analytics-live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'tasks',
          callback: (_) => _scheduleRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'task_reports',
          callback: (_) => _scheduleRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'employee_role_reports',
          callback: (_) => _scheduleRefresh(),
        )
      ..subscribe();
  }

  void _scheduleRefresh() {
    if (!mounted) return;
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 350), _load);
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    final channel = _realtime;
    if (channel != null) {
      Supabase.instance.client.removeChannel(channel);
    }
    super.dispose();
  }

  List<Map<String, dynamic>> _rows(dynamic value) => value is List
      ? value
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
      : <Map<String, dynamic>>[];

  Future<List<Map<String, dynamic>>> _loadVisibleTasks(
    SupabaseClient db,
  ) async {
    const pageSize = 500;
    final rows = <Map<String, dynamic>>[];
    for (var offset = 0; ; offset += pageSize) {
      final page = await db.rpc(
        'list_visible_tasks',
        params: {
          'p_organization_id': null,
          'p_status': null,
          'p_assigned_to': null,
          'p_limit': pageSize,
          'p_offset': offset,
        },
      );
      final pageRows = _rows(page);
      rows.addAll(pageRows);
      if (pageRows.length < pageSize) break;
    }
    return rows;
  }

  Future<Map<String, String>> _loadCompletedAt(
    SupabaseClient db,
    List<Map<String, dynamic>> tasks,
  ) async {
    final ids = tasks
        .where((task) => _isDone(_str(task['status'])))
        .map((task) => _str(task['id']))
        .where((id) => id.isNotEmpty)
        .toList();
    final completedAtByTask = <String, String>{};
    for (var offset = 0; offset < ids.length; offset += 200) {
      final batch = ids.skip(offset).take(200).toList();
      try {
        final rows = await db
            .from('tasks')
            .select('id,completed_at')
            .inFilter('id', batch)
            .limit(batch.length);
        for (final row in _rows(rows)) {
          final id = _str(row['id']);
          final completedAt = _str(row['completed_at']);
          if (id.isNotEmpty && completedAt.isNotEmpty) {
            completedAtByTask[id] = completedAt;
          }
        }
      } catch (error) {
        debugPrint('Could not load task completion timestamps: $error');
        break;
      }
    }
    return completedAtByTask;
  }

  Future<Map<String, String>> _loadTaskCycleIds(
    SupabaseClient db,
    List<Map<String, dynamic>> tasks,
  ) async {
    final ids = tasks
        .map((task) => _str(task['id']))
        .where((id) => id.isNotEmpty)
        .toList();
    final cycleByTask = <String, String>{};
    for (var offset = 0; offset < ids.length; offset += 200) {
      try {
        final rows = await db.rpc(
          'list_visible_task_ledger_groups',
          params: {'p_task_ids': ids.skip(offset).take(200).toList()},
        );
        for (final row in _rows(rows)) {
          final taskId = _str(row['task_id']);
          final cycleId = _str(row['cycle_id']);
          if (taskId.isNotEmpty && cycleId.isNotEmpty) {
            cycleByTask[taskId] = cycleId;
          }
        }
      } catch (error) {
        debugPrint('Could not load task cycle links: $error');
        break;
      }
    }
    return cycleByTask;
  }

  Future<Map<String, List<String>>> _loadTaskRolloverDates(
    SupabaseClient db,
    List<Map<String, dynamic>> tasks,
  ) async {
    final ids = tasks
        .where((task) => taskRolloverCount(task) > 0)
        .map((task) => _str(task['id']))
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    final datesByTask = <String, List<String>>{
      for (final id in ids) id: <String>[],
    };
    for (var batchOffset = 0; batchOffset < ids.length; batchOffset += 100) {
      final batch = ids.skip(batchOffset).take(100).toList();
      for (var offset = 0; ; offset += 500) {
        try {
          final rows = await db
              .from('task_activity_log')
              .select('task_id,action,created_at,details')
              .inFilter('task_id', batch)
              .eq('action', 'approved_cycle_task_rolled_over')
              .order('created_at')
              .range(offset, offset + 499);
          final page = _rows(rows);
          for (final row in page) {
            final taskId = _str(row['task_id']);
            final rawDetails = row['details'];
            final details = rawDetails is Map
                ? Map<String, dynamic>.from(rawDetails)
                : const <String, dynamic>{};
            final missedAt = _str(
              details['from_due_at'],
              _str(row['created_at']),
            );
            if (missedAt.isNotEmpty) datesByTask[taskId]?.add(missedAt);
          }
          if (page.length < 500) break;
        } catch (error) {
          debugPrint('Could not load task rollover activity: $error');
          for (final id in batch) {
            datesByTask.remove(id);
          }
          break;
        }
      }
    }
    return datesByTask;
  }

  String _str(dynamic value, [String fallback = '']) =>
      value == null ? fallback : value.toString();

  bool _matchesTaskFilter(Map<String, dynamic> task) {
    final assignedTo = _str(task['assigned_to']);
    if (_employeeFilter != null && assignedTo != _employeeFilter) return false;
    final rawDate = _str(task['first_missed_due_at'], _str(task['due_at']));
    final parsed = DateTime.tryParse(rawDate)?.toLocal();
    final day = parsed == null
        ? null
        : DateTime(parsed.year, parsed.month, parsed.day);
    final from = _fromDate == null
        ? null
        : DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day);
    final to = _toDate == null
        ? null
        : DateTime(_toDate!.year, _toDate!.month, _toDate!.day);
    if ((from != null || to != null) && day == null) return false;
    if (day != null &&
        ((from != null && day.isBefore(from)) ||
            (to != null && day.isAfter(to)))) return false;
    return true;
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = Supabase.instance.client;
      // Each query is independently subject to the user's PostgREST RLS policies.
      final results = await Future.wait<dynamic>([
        _loadVisibleTasks(db),
        db
            .from('organization_memberships')
            .select('id,user_id,display_name,is_active')
            .eq('is_active', true)
            .order('display_name')
            .limit(500),
        db
            .from('role_assignments')
            .select('membership_id,role_code,branch_id')
            .limit(1000),
        db
            .from('branches')
            .select('id,name')
            .eq('is_active', true)
            .order('name')
            .limit(200),
        db
            .from('task_reports')
            .select('id,task_id,submitted_by,status,updated_at')
            .order('updated_at', ascending: false)
            .limit(2000),
        db
            .from('employee_role_reports')
            .select('id,employee_user_id,status,report_date')
            .limit(2000),
        db
            .from('report_submissions')
            .select('id,employee_id,status,report_date')
            .limit(2000),
      ]);
      final tasks = _rows(results[0]);
      final members = _rows(results[1]);
      final assignments = _rows(results[2]);
      final branchRows = _rows(results[3]);
      final taskReports = _rows(results[4]);
      final roleReports = _rows(results[5]);
      final formReports = _rows(results[6]);
      if (!mounted || token != _loadToken) return;
      // Legacy report-designer rows are retained for history, but they are
      // not operational tasks. Keep their standalone reports in the report
      // counters below while excluding the rows from task totals and task
      // reports, matching the employee task list and home dashboard.
      final operationalTasks = tasks
          .where((task) => !_isStandaloneReportTask(task))
          .toList();
      final unifiedTaskIds = operationalTasks
          .where(_isUnifiedTask)
          .map((task) => _str(task['id']))
          .where((id) => id.isNotEmpty)
          .toSet();
      final evaluationTasks = _taskSource == 'unified'
          ? operationalTasks.where(_isUnifiedTask).toList()
          : operationalTasks;
      final completedAtByTask = await _loadCompletedAt(db, evaluationTasks);
      final cycleByTask = await _loadTaskCycleIds(db, evaluationTasks);
      final rolloverDatesByTask = await _loadTaskRolloverDates(
        db,
        evaluationTasks,
      );
      final branchNames = <String, String>{
        for (final branch in branchRows)
          if (branch['id'] != null)
            _str(branch['id']): _str(branch['name'], 'فرع غير محدد'),
      };
      final membersById = <String, Map<String, dynamic>>{
        for (final member in members)
          if (member['id'] != null) _str(member['id']): member,
      };
      final primary = <String, Map<String, dynamic>>{};
      for (final assignment in assignments) {
        final member = membersById[_str(assignment['membership_id'])];
        if (member == null || member['user_id'] == null) continue;
        primary.putIfAbsent(_str(member['user_id']), () => assignment);
      }
      final taskById = <String, Map<String, dynamic>>{
        for (final task in operationalTasks) _str(task['id']): task,
      };
      final reportCounts = <String, int>{};
      final approvedReportCounts = <String, int>{};
      final reportStatusCounts = <String, int>{};
      for (final row in taskReports) {
        final task = taskById[_str(row['task_id'])];
        if (task == null ||
            _str(task['status']) == 'cancelled' ||
            (_taskSource == 'unified' &&
                !unifiedTaskIds.contains(_str(row['task_id']))) ||
            !_matchesTaskFilter(task)) continue;
        final employeeId = _str(task['assigned_to'], _str(row['submitted_by']));
        if (employeeId.isNotEmpty) {
          reportCounts[employeeId] = (reportCounts[employeeId] ?? 0) + 1;
          if (_str(row['status']) == 'approved') {
            approvedReportCounts[employeeId] =
                (approvedReportCounts[employeeId] ?? 0) + 1;
          }
        }
        final status = _str(row['status']);
        if (status.isNotEmpty) {
          reportStatusCounts[status] = (reportStatusCounts[status] ?? 0) + 1;
        }
      }
      if (_taskSource != 'unified') {
        for (final row in roleReports) {
          final employeeId = _str(row['employee_user_id']);
          final reportDate = DateTime.tryParse(_str(row['report_date']))?.toLocal();
          final day = reportDate == null
              ? null
              : DateTime(reportDate.year, reportDate.month, reportDate.day);
          final from = _fromDate == null
              ? null
              : DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day);
          final to = _toDate == null
              ? null
              : DateTime(_toDate!.year, _toDate!.month, _toDate!.day);
          if (_employeeFilter != null && employeeId != _employeeFilter) continue;
          if ((from != null || to != null) && day == null) continue;
          if (day != null &&
              ((from != null && day.isBefore(from)) ||
                  (to != null && day.isAfter(to)))) continue;
          final status = _str(row['status']);
          if (employeeId.isNotEmpty) {
            reportCounts[employeeId] = (reportCounts[employeeId] ?? 0) + 1;
            if (status == 'approved') {
              approvedReportCounts[employeeId] =
                  (approvedReportCounts[employeeId] ?? 0) + 1;
            }
          }
          if (status.isNotEmpty) {
            reportStatusCounts[status] = (reportStatusCounts[status] ?? 0) + 1;
          }
        }
        for (final row in formReports) {
          final employeeId = _str(row['employee_id']);
          final reportDate = DateTime.tryParse(_str(row['report_date']))?.toLocal();
          final day = reportDate == null
              ? null
              : DateTime(reportDate.year, reportDate.month, reportDate.day);
          final from = _fromDate == null
              ? null
              : DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day);
          final to = _toDate == null
              ? null
              : DateTime(_toDate!.year, _toDate!.month, _toDate!.day);
          if (_employeeFilter != null && employeeId != _employeeFilter) continue;
          if ((from != null || to != null) && day == null) continue;
          if (day != null &&
              ((from != null && day.isBefore(from)) ||
                  (to != null && day.isAfter(to)))) continue;
          final status = _str(row['status']);
          if (employeeId.isNotEmpty) {
            reportCounts[employeeId] = (reportCounts[employeeId] ?? 0) + 1;
            if (status == 'approved') {
              approvedReportCounts[employeeId] =
                  (approvedReportCounts[employeeId] ?? 0) + 1;
            }
          }
          if (status.isNotEmpty) {
            reportStatusCounts[status] = (reportStatusCounts[status] ?? 0) + 1;
          }
        }
      }
      final byUser = <String, _Employee>{};
      final employeeOptions = <String, String>{};
      for (final member in members) {
        final userId = _str(member['user_id']);
        if (userId.isEmpty) continue;
        employeeOptions[userId] = _str(member['display_name'], 'موظف');
        final assignment = primary[userId];
        final role = _str(assignment?['role_code'], 'accountant');
        final branchId = _str(assignment?['branch_id']);
        byUser[userId] = _Employee(
          id: _str(member['id'], userId),
          userId: userId,
          name: _str(member['display_name'], 'موظف'),
          roleCode: role,
          roleName: uiRoleLabel(role),
          branchName: branchId.isEmpty
              ? 'كل الفروع'
              : (branchNames[branchId] ?? 'فرع غير محدد'),
          reports: reportCounts[userId] ?? 0,
          approvedReports: approvedReportCounts[userId] ?? 0,
        );
      }
      for (final task in evaluationTasks) {
        final dueDate = DateTime.tryParse(_str(task['due_at']))?.toLocal();
        if (!_matchesTaskFilter(task)) continue;
        final employee = byUser[_str(task['assigned_to'])];
        if (employee == null) continue;
        final status = _str(task['status']);
        final priority = _str(task['priority'], 'normal');
        if (status == 'cancelled') {
          employee.cancelledExcluded++;
          continue;
        }
        final bucket = ['low', 'normal', 'high', 'urgent'].contains(priority)
            ? priority
            : 'normal';
        final isDone = _isDone(status);
        employee.required[bucket] = (employee.required[bucket] ?? 0) + 1;
        if (isDone) employee.done[bucket] = (employee.done[bucket] ?? 0) + 1;
        final due = dueDate;
        final taskId = _str(task['id']);
        final completedAt = DateTime.tryParse(
          _str(
            task['completed_at'],
            _str(
              completedAtByTask[taskId],
              isDone ? _str(task['updated_at']) : '',
            ),
          ),
        )?.toLocal();
        final completedLate =
            isDone && due != null && completedAt != null && completedAt.isAfter(due);
        if (isDone && !completedLate && taskRolloverCount(task) == 0) {
          employee.completedOnTime++;
        }
        final isDelayed = taskCountsAsDelayed(task);
        if (isDelayed) employee.delayed++;
        final rolloverCount = taskRolloverCount(task);
        employee.rolloverCount += rolloverCount;
        final cycleId = cycleByTask[taskId] ?? '';
        final taskRolloverDates = rolloverDatesByTask[taskId]
            ?? const <String>[];
        final missedDates = <String>[
          ...taskRolloverDates,
          if (_str(task['first_missed_due_at']).isNotEmpty)
            _str(task['first_missed_due_at'])
          else if (isDelayed && !isDone && _str(task['due_at']).isNotEmpty)
            _str(task['due_at']),
        ];
        final sentAt = _str(task['assigned_at'], _str(task['created_at']));
        final completedAtText = _str(
          task['completed_at'],
          _str(completedAtByTask[taskId], isDone ? _str(task['updated_at']) : ''),
        );
        final item = _Task(
          groupKey: cycleId.isEmpty ? taskId : cycleId,
          title: taskDisplayText(task['title'], fallback: 'مهمة بلا عنوان'),
          status: status,
          reportStatus: _str(task['report_status']),
          sentAt: sentAt,
          completedAt: completedAtText,
          reportReviewedAt: _str(task['report_reviewed_at']),
          missedDates: missedTaskDatesForDispatch(
            missedDates,
            sentAt: sentAt,
          ),
          rolloverCount: rolloverCount,
          isDelayed: isDelayed,
          isDone: isDone,
        );
        employee.tasks.add(item);
        employee.delivery.add(
          task['assigned_at'],
          task['received_at'],
          task['opened_at'],
        );
      }
      final employees = byUser.values
          .where((e) => e.tasks.isNotEmpty || e.reports > 0)
          .toList();
      final branchMap = <String, _Branch>{};
      for (final employee in employees) {
        final branch = branchMap.putIfAbsent(
          employee.branchName,
          () => _Branch(employee.branchName),
        );
        branch.staff++;
        branch.required += employee.totalRequired;
        branch.done += employee.totalDone;
        branch.highRequired += employee.highRequired;
        branch.highDone += employee.highDone;
        branch.reports += employee.reports;
        branch.approvedReports += employee.approvedReports;
        branch.delayed += employee.delayed;
        branch.rolloverCount += employee.rolloverCount;
      }
      if (!mounted || token != _loadToken) return;
      setState(() {
        _employees = employees;
        _branches = branchMap.values.toList()
          ..sort((a, b) => b.rate.compareTo(a.rate));
        _reportStatusCounts = reportStatusCounts;
        _employeeOptions = employeeOptions;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _errorMessage(Object error) =>
      'تعذر تحميل مؤشرات الأداء. ${userErrorMessage(error, fallback: 'تحقق من الاتصال والصلاحيات ثم حاول مرة أخرى.')}';

  bool _isStandaloneReportTask(Map<String, dynamic> task) {
    final title = _str(task['title']).trim().toLowerCase();
    final description = _str(task['description']).trim();
    if (description.contains('الجدول الموحد الرسمي:') ||
        title.startsWith('الجدول الموحد -')) {
      return false;
    }
    return title.startsWith('تقرير') ||
        title.startsWith('report') ||
        (task['report_required'] == true &&
            task['report_form_snapshot_id'] == null &&
            (description.contains('يرجى تعبئة التقرير') ||
                description.startsWith('التقرير المطلوب:')));
  }

  bool _isUnifiedTask(Map<String, dynamic> task) {
    final description = _str(task['description']);
    // The current unified-task writer uses "الجدول الموحد الرسمي:" while
    // older rows used "الجدول الموحد:". Keep both markers so the unified
    // evaluation includes all generated rows instead of only title-prefixed
    // rows.
    return description.contains('الجدول الموحد الرسمي:') ||
        description.contains('الجدول الموحد:') ||
        _str(task['title']).startsWith('الجدول الموحد -');
  }

  bool _isDone(String status) =>
      status == 'completed_approved' || status == 'approved';

  List<_Employee> get _visibleEmployees {
    final query = _search.trim().toLowerCase();
    final list = _employees
        .where(
          (e) =>
              query.isEmpty ||
              e.name.toLowerCase().contains(query) ||
              e.branchName.toLowerCase().contains(query) ||
              e.roleName.toLowerCase().contains(query),
        )
        .toList();
    switch (_sort) {
      case 'high':
        list.sort((a, b) => b.highRate.compareTo(a.highRate));
        break;
      case 'delayed':
        list.sort((a, b) => b.delayed.compareTo(a.delayed));
        break;
      case 'reports':
        list.sort((a, b) => b.reports.compareTo(a.reports));
        break;
      case 'report_rate':
        list.sort((a, b) => b.reportRate.compareTo(a.reportRate));
        break;
      case 'least':
        list.sort((a, b) => a.rate.compareTo(b.rate));
        break;
      default:
        list.sort((a, b) => b.rate.compareTo(a.rate));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: AppShell(
      title: 'تحليلات أداء الموظفين والفروع',
      subtitle: 'قياس الإنجاز والتأخر والتقارير حسب البيانات المتاحة',
      child: RefreshIndicator(
        onRefresh: _load,
        child: _loading && _employees.isEmpty
            ? ListView(
                children: [
                  SizedBox(height: 220),
                  Center(child: CircularProgressIndicator()),
                  SizedBox(height: 16),
                  Center(child: Text('جارٍ تحميل مؤشرات الأداء…')),
                ],
              )
            : _error != null && _employees.isEmpty
            ? ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SectionCard(
                    title: 'تعذر تحميل التحليلات',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(_error!, textAlign: TextAlign.right),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            onPressed: _load,
                            icon: const Icon(Icons.refresh),
                            label: const Text('إعادة المحاولة'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (_loading) const LinearProgressIndicator(),
                  if (_error != null)
                    _messageCard(
                      'حدثت مشكلة أثناء التحديث',
                      _error!,
                      onRetry: _load,
                    ),
                  _ledgerFilters(),
                  const SizedBox(height: 18),
                  _evaluationSection(),
                ],
              ),
      ),
    ),
  );

  Widget _ledgerFilters() => Column(
    children: [
      Row(
        textDirection: TextDirection.rtl,
        children: [
          Expanded(
            child: DropdownButtonFormField<String?>(
              value: _employeeOptions.containsKey(_employeeFilter)
                  ? _employeeFilter
                  : null,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'الموظف',
                floatingLabelBehavior: FloatingLabelBehavior.always,
                isDense: true,
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                prefixIcon: const Icon(Icons.person_outline, size: 18),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 28,
                  minHeight: 32,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFD8DDE3)),
                ),
              ),
              hint: const Text('كل الموظفين', overflow: TextOverflow.ellipsis),
              items: <DropdownMenuItem<String?>>[
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('كل الموظفين', overflow: TextOverflow.ellipsis),
                ),
                ..._employeeOptions.entries.map(
                  (entry) => DropdownMenuItem<String?>(
                    value: entry.key,
                    child: Text(entry.value, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: (value) {
                setState(() => _employeeFilter = value);
                _load();
              },
            ),
          ),
          const SizedBox(width: 6),
          Expanded(child: _dateButton('من تاريخ', _fromDate, true)),
          const SizedBox(width: 6),
          Expanded(child: _dateButton('إلى تاريخ', _toDate, false)),
        ],
      ),
      if (_fromDate != null || _toDate != null || _employeeFilter != null)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () {
              setState(() {
                _fromDate = null;
                _toDate = null;
                _employeeFilter = null;
              });
              _load();
            },
            icon: const Icon(Icons.clear),
            label: const Text('مسح الفلاتر'),
          ),
        ),
    ],
  );

  Widget _dateButton(String label, DateTime? value, bool isFrom) => InkWell(
    borderRadius: BorderRadius.circular(12),
    onTap: () async {
      final picked = await showDatePicker(
        context: context,
        initialDate: value ?? DateTime.now(),
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
        helpText: label,
        cancelText: 'إلغاء',
        confirmText: 'اختيار',
      );
      if (picked == null || !mounted) return;
      setState(() {
        if (isFrom) {
          _fromDate = picked;
        } else {
          _toDate = picked;
        }
      });
      _load();
    },
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        prefixIcon: const Icon(Icons.calendar_today_outlined, size: 18),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 28,
          minHeight: 32,
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFD8DDE3)),
        ),
      ),
      child: Text(
        value == null ? 'اختر التاريخ' : _dateOnly(value),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.right,
        style: const TextStyle(fontSize: 12, color: AppColors.navy),
      ),
    ),
  );

  String _dateOnly(DateTime value) =>
      '${value.year}/${value.month.toString().padLeft(2, '0')}/${value.day.toString().padLeft(2, '0')}';

  // ignore: unused_element
  Widget _reportStatusCard() {
    final items = <(String, String, Color)>[
      ('submitted', 'بانتظار المراجعة', Colors.orange),
      ('approved', 'معتمدة', Colors.green),
      ('returned', 'معادة للتعديل', Colors.red),
    ];
    final total = items.fold<int>(0, (sum, item) => sum + (_reportStatusCounts[item.$1] ?? 0));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8E5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('التقارير', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
          const SizedBox(height: 8),
          for (final item in items) _reportBar(item.$2, _reportStatusCounts[item.$1] ?? 0, total, item.$3),
          if (total == 0) const Text('لا توجد تقارير مرسلة حتى الآن.', textAlign: TextAlign.right),
        ],
      ),
    );
  }

  Widget _reportBar(String label, int count, int total, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, textAlign: TextAlign.right)),
            Text('$count', style: TextStyle(fontWeight: FontWeight.w800, color: color)),
          ],
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(
          value: total == 0 ? 0 : count / total,
          minHeight: 7,
          color: color,
          backgroundColor: const Color(0xFFE6ECEA),
        ),
      ],
    ),
  );

  String _duration(int ms) {
    final mins = ms ~/ 60000;
    if (mins < 60) return '$mins دقيقة';
    final hours = mins ~/ 60;
    if (hours < 48) return '$hours ساعة ${mins % 60} د';
    return '${hours ~/ 24} يوم ${hours % 24} س';
  }

  Widget _evaluationSection() {
    final subjects = _evaluationScope == 'branches'
        ? _branches
            .map(
              (branch) => _EvaluationSubject(
                name: branch.name,
                totalTasks: branch.required,
                doneTasks: branch.done,
                delayedTasks: branch.delayed,
                rolloverCount: branch.rolloverCount,
                totalReports: branch.reports,
                approvedReports: branch.approvedReports,
              ),
            )
            .where((subject) => subject.totalTasks > 0 || subject.totalReports > 0)
            .toList()
        : _employees
            .map(
              (employee) => _EvaluationSubject(
                name: employee.name,
                totalTasks: employee.totalRequired,
                doneTasks: employee.totalDone,
                delayedTasks: employee.delayed,
                rolloverCount: employee.rolloverCount,
                totalReports: employee.reports,
                approvedReports: employee.approvedReports,
                employee: employee,
              ),
            )
            .where((subject) => subject.totalTasks > 0 || subject.totalReports > 0)
            .toList();
    subjects.sort((a, b) => b.rate.compareTo(a.rate));
    final positive = subjects.where((subject) => subject.rate > 0).toList();
    final hasComparison = subjects.length > 1 &&
        subjects.any((subject) => subject.rate != subjects.first.rate);
    final selected = _evaluationMode == 'best'
        ? (positive.isEmpty ? null : positive.first)
        : (hasComparison ? subjects.last : null);
    final emptyMessage = _evaluationMode == 'best'
        ? 'لا يوجد إنجاز مسجل بعد'
        : 'تتطلب بيانات متعددة للمقارنة';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          textDirection: TextDirection.rtl,
          children: [
            Expanded(
              child: _evaluationOption(
                label: 'الكل',
                icon: Icons.grid_view_rounded,
                selected: _evaluationMode == 'all',
                onTap: () => setState(() => _evaluationMode = 'all'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _evaluationOption(
                label: 'الأكثر',
                icon: Icons.trending_up_rounded,
                selected: _evaluationMode == 'best',
                onTap: () => setState(() => _evaluationMode = 'best'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _evaluationOption(
                label: 'الأقل',
                icon: Icons.trending_down_rounded,
                selected: _evaluationMode == 'least',
                onTap: () => setState(() => _evaluationMode = 'least'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          textDirection: TextDirection.rtl,
          children: [
            Expanded(
              child: _evaluationOption(
                label: 'الموظفون',
                icon: Icons.groups_2_outlined,
                selected: _evaluationScope == 'employees',
                onTap: () => setState(() => _evaluationScope = 'employees'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _evaluationOption(
                label: 'الفروع',
                icon: Icons.storefront_outlined,
                selected: _evaluationScope == 'branches',
                onTap: () => setState(() => _evaluationScope = 'branches'),
              ),
            ),
            const SizedBox(width: 8),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
        const SizedBox(height: 16),
        if (_evaluationScope == 'employees') ...[
          _periodComparisonCharts(),
          const SizedBox(height: 14),
        ],
        if (_evaluationMode == 'all')
          subjects.isEmpty
              ? const Text(
                  'لا توجد بيانات للتقييم ضمن الفلاتر الحالية.',
                  textAlign: TextAlign.right,
                )
              : Column(children: subjects.map(_allEvaluationTile).toList())
        else
          _unifiedEvaluationTile(
            subject: selected,
            emptyMessage: emptyMessage,
            isBest: _evaluationMode == 'best',
          ),
      ],
    );
  }

  Widget _periodComparisonCharts() {
    final employees = _employees.where((employee) => employee.tasks.isNotEmpty).toList();
    if (_employeeFilter != null) {
      employees.removeWhere((employee) => employee.userId != _employeeFilter);
    }
    employees.sort((a, b) {
      final volume = b.totalRequired.compareTo(a.totalRequired);
      return volume != 0 ? volume : b.rate.compareTo(a.rate);
    });
    final comparedEmployees = employees.take(4).toList();
    final monthsFound = <String, DateTime>{};
    for (final task in comparedEmployees.expand((employee) => employee.tasks)) {
      final sent = DateTime.tryParse(task.sentAt)?.toLocal();
      if (sent == null) continue;
      final month = DateTime(sent.year, sent.month);
      monthsFound.putIfAbsent(_monthKey(month), () => month);
    }
    final allMonths = monthsFound.values.toList()..sort();
    final periods = allMonths.length > _chartMonths
        ? allMonths.sublist(allMonths.length - _chartMonths)
        : allMonths;
    if (periods.isEmpty) {
      return const SectionCard(
        title: 'مقارنة الأداء عبر الفترات',
        child: Text('لا تتوفر سجلات مؤرخة كافية لإنشاء الرسوم البيانية.'),
      );
    }

    final palette = <Color>[
      const Color(0xFF146B50),
      const Color(0xFF1769AA),
      const Color(0xFF9A5B13),
      const Color(0xFF8B4E91),
    ];
    final series = <_EmployeePeriodSeries>[];
    for (var i = 0; i < comparedEmployees.length; i++) {
      final employee = comparedEmployees[i];
      final values = <double?>[];
      for (final period in periods) {
        final monthTasks = employee.tasks.where((task) => _sameMonth(task.sentAt, period)).toList();
        values.add(monthTasks.isEmpty
            ? null
            : monthTasks.where((task) => task.isDone).length * 100 / monthTasks.length);
      }
      if (values.any((value) => value != null)) {
        series.add(_EmployeePeriodSeries(employee.name, palette[i % palette.length], values));
      }
    }

    final outcomes = <_PeriodOutcome>[];
    for (final period in periods) {
      final tasks = comparedEmployees
          .expand((employee) => employee.tasks)
          .where((task) => _sameMonth(task.sentAt, period))
          .toList();
      final done = tasks.where((task) => task.isDone).length;
      final missed = tasks.where((task) =>
          task.missedDates.isNotEmpty || (task.isDelayed && !task.isDone)).length;
      outcomes.add(_PeriodOutcome(
        label: _shortMonth(period),
        completionRate: tasks.isEmpty ? 0 : done * 100 / tasks.length,
        missedRate: tasks.isEmpty ? 0 : missed * 100 / tasks.length,
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: 'مقارنة إنجاز الموظفين شهريًا',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'نسبة المهام المنجزة بحسب شهر الإرسال · ${_employeeFilter == null ? 'أعلى 4 موظفين حسب حجم العمل' : 'الموظف المحدد'}',
                textAlign: TextAlign.right,
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
              const SizedBox(height: 8),
              _chartRangeSelector(),
              const SizedBox(height: 8),
              SizedBox(
                height: 210,
                width: double.infinity,
                child: CustomPaint(
                  painter: _EmployeePeriodLinePainter(periods: periods, series: series),
                ),
              ),
              Wrap(
                alignment: WrapAlignment.start,
                spacing: 12,
                runSpacing: 7,
                children: [
                  for (final item in series)
                    _chartLegend(item.name, item.color),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionCard(
          title: 'الإنجاز مقابل عدم التنفيذ حسب الفترة',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'نسبة السجلات المكتملة وغير المنفذة من إجمالي مهام كل شهر.',
                textAlign: TextAlign.right,
                style: TextStyle(color: AppColors.muted, fontSize: 12),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 190,
                width: double.infinity,
                child: CustomPaint(
                  painter: _PeriodOutcomeBarPainter(points: outcomes),
                ),
              ),
              Wrap(
                alignment: WrapAlignment.start,
                spacing: 14,
                children: [
                  _chartLegend('إنجاز', const Color(0xFF16845F)),
                  _chartLegend('لم تُنفذ', const Color(0xFFC74650)),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chartRangeSelector() => Wrap(
    spacing: 6,
    children: [
      for (final months in const [3, 6, 12])
        ChoiceChip(
          label: Text('آخر ${months == 12 ? '12 شهرًا' : '$months أشهر'}'),
          selected: _chartMonths == months,
          onSelected: (_) => setState(() => _chartMonths = months),
          visualDensity: VisualDensity.compact,
          labelStyle: TextStyle(
            color: _chartMonths == months ? Colors.white : AppColors.navy,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
          selectedColor: AppColors.navy,
          backgroundColor: const Color(0xFFF0F3F7),
          side: BorderSide.none,
          showCheckmark: false,
        ),
    ],
  );

  Widget _chartLegend(String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 5),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 110),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: AppColors.navy)),
      ),
    ],
  );

  String _monthKey(DateTime value) => '${value.year}-${value.month.toString().padLeft(2, '0')}';

  bool _sameMonth(String raw, DateTime month) {
    final date = DateTime.tryParse(raw)?.toLocal();
    return date != null && date.year == month.year && date.month == month.month;
  }

  String _shortMonth(DateTime date) {
    const names = ['ينا', 'فبر', 'مار', 'أبر', 'ماي', 'يون', 'يول', 'أغس', 'سبت', 'أكت', 'نوف', 'ديس'];
    return '${names[date.month - 1]} ${date.year % 100}';
  }

  Widget _evaluationOption({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) =>
      Material(
        color: selected ? const Color(0xFFF2F7FA) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? const Color(0xFFB7C7D3)
                    : const Color(0xFFD8DDE3),
              ),
            ),
            child: Row(
              textDirection: TextDirection.rtl,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 20, color: AppColors.navy),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.navy,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _evaluationMetric({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) => Tooltip(
    message: '$label: $value',
    child: Semantics(
      label: '$label: $value',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _evaluationMetrics(
    _EvaluationSubject subject, {
    required Color color,
    bool includeRate = false,
  }) => Wrap(
    textDirection: TextDirection.rtl,
    alignment: WrapAlignment.end,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 9,
    runSpacing: 4,
    children: [
      if (includeRate)
        Text(
          '${subject.rate.toStringAsFixed(0)}%',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color),
        ),
      _evaluationMetric(
        icon: Icons.task_alt,
        label: 'المهام المكتملة من الإجمالي',
        value: '${subject.doneTasks}/${subject.totalTasks}',
        color: color,
      ),
      _evaluationMetric(
        icon: Icons.schedule_rounded,
        label: 'مهام متأخرة',
        value: '${subject.delayedTasks}',
        color: const Color(0xFFB3261E),
      ),
      _evaluationMetric(
        icon: Icons.replay_rounded,
        label: 'مرات الترحيل',
        value: '${subject.rolloverCount}',
        color: color,
      ),
      _evaluationMetric(
        icon: Icons.description_outlined,
        label: 'التقارير المعتمدة من الإجمالي',
        value: '${subject.approvedReports}/${subject.totalReports}',
        color: color,
      ),
    ],
  );

  Widget _unifiedEvaluationTile({
    required _EvaluationSubject? subject,
    required String emptyMessage,
    required bool isBest,
  }) {
    final color = isBest ? AppColors.green : Colors.orange.shade800;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: subject?.employee == null
            ? null
            : () => _openTaskStatusDetails(subject!.employee!),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: color.withOpacity(0.07),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withOpacity(0.24)),
          ),
          child: Row(
            children: [
              Icon(
                isBest ? Icons.emoji_events_outlined : Icons.warning_amber_rounded,
                color: color,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      isBest ? 'الأكثر إنجازًا' : 'الأقل إنجازًا',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subject == null ? emptyMessage : subject.name,
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppColors.navy,
                      ),
                    ),
                    if (subject == null)
                      Text(
                        emptyMessage,
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 12, color: color),
                      )
                    else
                      _evaluationMetrics(
                        subject,
                        color: color,
                        includeRate: true,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _allEvaluationTile(_EvaluationSubject subject) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Builder(
      builder: (_) {
        final rateColor = subject.rate < 30
            ? Colors.red.shade700
            : subject.rate < 60
                ? Colors.orange.shade800
                : AppColors.green;
        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: subject.employee == null
                ? null
                : () => _openTaskStatusDetails(subject.employee!),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: rateColor.withOpacity(0.06),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: rateColor.withOpacity(0.28)),
              ),
              child: Row(
                children: [
                  Text(
                    '${subject.rate.toStringAsFixed(0)}%',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: rateColor,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          subject.name,
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        _evaluationMetrics(subject, color: AppColors.muted),
                        const SizedBox(height: 7),
                        LinearProgressIndicator(
                          value: (subject.rate / 100).clamp(0.0, 1.0),
                          minHeight: 7,
                          color: rateColor,
                          backgroundColor: const Color(0xFFE6ECEA),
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
    ),
  );

  // ignore: unused_element
  Widget _branchCards() => SectionCard(
    title: 'الفروع',
    child: _branches.isEmpty
        ? const Text(
            'لا توجد بيانات فروع مرتبطة بالموظفين ذوي النشاط.',
            textAlign: TextAlign.right,
          )
        : Column(
            children: [
              for (var index = 0; index < _branches.length; index++) ...[
                if (index > 0) const Divider(height: 1),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _branches[index].name,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    '${_branches[index].staff} موظف · ${_branches[index].done}/${_branches[index].required} مهمة · مهام متأخرة ${_branches[index].delayed} · مرات الترحيل ${_branches[index].rolloverCount} · أولوية عالية ${_branches[index].highDone}/${_branches[index].highRequired}',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: AppColors.muted),
                  ),
                  trailing: Text(
                    '${_branches[index].rate.toStringAsFixed(0)}%',
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: AppColors.green,
                    ),
                  ),
                ),
              ],
            ],
          ),
  );

  // ignore: unused_element
  Widget _employeeSection() => SectionCard(
    title: 'الموظفون',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          textDirection: TextDirection.rtl,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'ابحث بالاسم أو الفرع أو الدور',
            border: OutlineInputBorder(),
          ),
          onChanged: (value) => setState(() => _search = value),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: _sort,
          decoration: const InputDecoration(
            labelText: 'ترتيب حسب',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(
              value: 'completion',
              child: Text('معدل الإنجاز العام'),
            ),
            DropdownMenuItem(
              value: 'high',
                child: Text('إنجاز المهام العالية والعاجلة'),
            ),
            DropdownMenuItem(
              value: 'delayed',
              child: Text('عدد المهام المتأخرة'),
            ),
            DropdownMenuItem(
              value: 'reports',
              child: Text('عدد التقارير المقدمة'),
            ),
            DropdownMenuItem(
              value: 'report_rate',
              child: Text('نسبة اعتماد التقارير'),
            ),
            DropdownMenuItem(
              value: 'least',
              child: Text('الأقل إنجازًا في المهام'),
            ),
          ],
          onChanged: (value) {
            if (value != null) setState(() => _sort = value);
          },
        ),
        const SizedBox(height: 8),
        if (_visibleEmployees.isEmpty)
          const Padding(
            padding: EdgeInsets.all(14),
            child: Text(
              'لا يوجد موظفون مطابقون للبحث.',
              textAlign: TextAlign.right,
            ),
          )
        else
          ..._visibleEmployees.asMap().entries.map(
            (entry) => _employeeTile(entry.key + 1, entry.value),
          ),
      ],
    ),
  );

  Widget _employeeTile(int rank, _Employee employee) => Column(
    children: [
      ListTile(
      onTap: () => _openTaskStatusDetails(employee),
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: const Color(0xFFE7F2ED),
        child: Text(
          '$rank',
          style: const TextStyle(
            color: AppColors.navy,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      title: Text(
        employee.name,
        textAlign: TextAlign.right,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      subtitle: Text(
        '${employee.roleName} · ${employee.branchName}  |  ${employee.rate.toStringAsFixed(0)}% إنجاز · مهام متأخرة ${employee.delayed} · مرات الترحيل ${employee.rolloverCount} · ${employee.reports} تقارير',
        textAlign: TextAlign.right,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11, color: AppColors.muted),
      ),
      trailing: const Icon(Icons.chevron_left),
      ),
      const Divider(height: 1),
    ],
  );

  void _openTaskStatusDetails(_Employee employee) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _EmployeeTaskStatusScreen(employee: employee),
      ),
    );
  }

  // ignore: unused_element
  void _showEmployee(_Employee employee) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: .8,
          minChildSize: .45,
          builder: (context, scrollController) => ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              Text(
                employee.name,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: AppColors.navy,
                ),
              ),
              Text(
                '${employee.roleName} · ${employee.branchName}',
                textAlign: TextAlign.right,
                style: const TextStyle(color: AppColors.muted),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _detailStat(
                    'الإنجاز العام',
                    '${employee.rate.toStringAsFixed(1)}%',
                  ),
                  _detailStat(
                    'إنجاز العالية والعاجلة',
                    '${employee.highRate.toStringAsFixed(1)}%',
                  ),
                  _detailStat('المهام المتأخرة', '${employee.delayed}'),
                  _detailStat('مرات الترحيل', '${employee.rolloverCount}'),
                  _detailStat('التقارير', '${employee.reports}'),
                ],
              ),
              const SizedBox(height: 10),
              SectionCard(
                title: 'إحصاءات الأولوية',
                child: Column(
                  children: ['urgent', 'high', 'normal', 'low']
                      .map(
                        (priority) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            _priorityName(priority),
                            textAlign: TextAlign.right,
                          ),
                          subtitle: Text(
                            '${employee.done[priority] ?? 0} من ${employee.required[priority] ?? 0} مكتملة',
                            textAlign: TextAlign.right,
                          ),
                          trailing: Text(
                            '${employee.priorityRate(priority).toStringAsFixed(0)}%',
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              const SizedBox(height: 8),
              _fairEvaluationCard(employee),
              const SizedBox(height: 8),
              SectionCard(
                title: 'زمن التسليم والاستلام',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'الإسناد ← الاستلام: ${employee.delivery.receivedAverage == null ? 'لا توجد بيانات' : _duration(employee.delivery.receivedAverage!)} (${employee.delivery.receivedSamples} عينة)',
                      textAlign: TextAlign.right,
                    ),
                    Text(
                      'الاستلام ← الفتح: ${employee.delivery.openedAverage == null ? 'لا توجد بيانات' : _duration(employee.delivery.openedAverage!)} (${employee.delivery.openedSamples} عينة)',
                      textAlign: TextAlign.right,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SectionCard(
                title: 'حالة المهام (${employee.tasks.length})',
                child: employee.tasks.isEmpty
                    ? const Text(
                        'لا توجد مهام مسندة.',
                        textAlign: TextAlign.right,
                      )
                    : Column(children: employee.tasks.map(_taskRow).toList()),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _detailStat(String title, String value) => SizedBox(
    width: 145,
    child: Card(
      color: const Color(0xFFF7FAF9),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w900,
                color: AppColors.green,
              ),
            ),
            Text(title, textAlign: TextAlign.center),
          ],
        ),
      ),
    ),
  );

  Widget _fairEvaluationCard(_Employee employee) => SectionCard(
    title: 'بطاقة التقييم التفصيلية والعادلة',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'تُحسب النسبة من المهام الفعلية غير الملغاة فقط. لا تدخل المهام الملغاة في النجاح أو الإخفاق.',
          textAlign: TextAlign.right,
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 10),
        _fairMetric('المهام المحتسبة', '${employee.totalRequired}'),
        _fairMetric('المهام المكتملة', '${employee.totalDone}'),
        _fairMetric('مكتملة في الموعد', '${employee.completedOnTime}'),
        _fairMetric('قيد التنفيذ / غير مكتملة', '${employee.totalRequired - employee.totalDone}'),
        _fairMetric('المهام المتأخرة', '${employee.delayed}'),
        _fairMetric('مرات الترحيل', '${employee.rolloverCount}'),
        _fairMetric('مستبعدة لأنها ملغاة', '${employee.cancelledExcluded}', muted: true),
        _fairMetric('التقارير المعتمدة', '${employee.approvedReports} من ${employee.reports}'),
        const Divider(height: 18),
        Text(
          'معادلة المؤشر: ${employee.totalDone} مكتملة ÷ ${employee.totalRequired} مهام محتسبة = ${employee.rate.toStringAsFixed(1)}%',
          textAlign: TextAlign.right,
          style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 8),
        const Text(
          'هذه البطاقة مؤشر مساعد للمراجعة وليست قرارًا إداريًا منفردًا. يجب مراجعة أسباب التأخير وسجل المهمة قبل اعتماد أي تقييم.',
          textAlign: TextAlign.right,
          style: TextStyle(fontSize: 11, color: Colors.orange),
        ),
      ],
    ),
  );

  Widget _fairMetric(String label, String value, {bool muted = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(child: Text(label, textAlign: TextAlign.right)),
        Text(
          value,
          textAlign: TextAlign.left,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: muted ? AppColors.muted : AppColors.navy,
          ),
        ),
      ],
    ),
  );

  Widget _taskRow(_Task task) {
    final missedCount = task.missedDates.length > task.rolloverCount
        ? task.missedDates.length
        : task.rolloverCount;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(task.title, textAlign: TextAlign.right),
      subtitle: Text(
        'إرسال: ${_dateList([task.sentAt])} · عدم تنفيذ ($missedCount): ${_dateList(task.missedDates)} · ترحيل: ${task.rolloverCount}',
        textAlign: TextAlign.right,
      ),
    );
  }

  String _dateList(Iterable<String> rawDates) => rawDates
      .where((raw) => raw.isNotEmpty)
      .map((raw) {
        final value = DateTime.tryParse(raw)?.toLocal();
        if (value == null) return 'غير محدد';
        return '${value.year}/${value.month.toString().padLeft(2, '0')}/${value.day.toString().padLeft(2, '0')}';
      })
      .toSet()
      .join('، ');

  String _priorityName(String priority) =>
      const {
        'urgent': 'عاجلة',
        'high': 'عالية',
        'normal': 'عادية',
        'low': 'منخفضة',
      }[priority] ??
      priority;

  Widget _messageCard(
    String title,
    String text, {
    required VoidCallback onRetry,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: SectionCard(
      title: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(text, textAlign: TextAlign.right),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('إعادة المحاولة'),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Task {
  const _Task({
    required this.groupKey,
    required this.title,
    required this.status,
    required this.reportStatus,
    required this.sentAt,
    required this.completedAt,
    required this.reportReviewedAt,
    required this.missedDates,
    required this.rolloverCount,
    required this.isDelayed,
    required this.isDone,
  });
  final String groupKey, title, status, reportStatus;
  final String sentAt, completedAt, reportReviewedAt;
  final List<String> missedDates;
  final int rolloverCount;
  final bool isDelayed, isDone;
}

class _TaskSummary {
  const _TaskSummary({
    required this.title,
    required this.tasks,
    required this.missedCount,
    required this.sentDates,
    required this.missedDates,
    required this.completedDates,
    required this.approvedDates,
    required this.rolloverCount,
    required this.isApproved,
    required this.isDelayed,
    required this.isNotExecuted,
    required this.isWaitingReview,
    required this.isCompleted,
  });

  final String title;
  final List<_Task> tasks;
  final int missedCount, rolloverCount;
  final List<String> sentDates, missedDates, completedDates, approvedDates;
  final bool isApproved, isDelayed, isNotExecuted, isWaitingReview, isCompleted;
}

class _Delivery {
  int receivedTotalMs = 0,
      receivedSamples = 0,
      openedTotalMs = 0,
      openedSamples = 0;
  int? get receivedAverage =>
      receivedSamples == 0 ? null : receivedTotalMs ~/ receivedSamples;
  int? get openedAverage =>
      openedSamples == 0 ? null : openedTotalMs ~/ openedSamples;
  void add(dynamic assignedRaw, dynamic receivedRaw, dynamic openedRaw) {
    final assigned = DateTime.tryParse(assignedRaw?.toString() ?? '');
    final received = DateTime.tryParse(receivedRaw?.toString() ?? '');
    final opened = DateTime.tryParse(openedRaw?.toString() ?? '');
    if (assigned != null && received != null && !received.isBefore(assigned)) {
      receivedTotalMs += received.difference(assigned).inMilliseconds;
      receivedSamples++;
    }
    if (received != null && opened != null && !opened.isBefore(received)) {
      openedTotalMs += opened.difference(received).inMilliseconds;
      openedSamples++;
    }
  }
}

class _Employee {
  _Employee({
    required this.id,
    required this.userId,
    required this.name,
    required this.roleCode,
    required this.roleName,
    required this.branchName,
    required this.reports,
    required this.approvedReports,
  });
  final String id, userId, name, roleCode, roleName, branchName;
  final int reports, approvedReports;
  int delayed = 0, rolloverCount = 0, cancelledExcluded = 0, completedOnTime = 0;
  final Map<String, int> required = {
    'urgent': 0,
    'high': 0,
    'normal': 0,
    'low': 0,
  };
  final Map<String, int> done = {
    'urgent': 0,
    'high': 0,
    'normal': 0,
    'low': 0,
  };
  final List<_Task> tasks = [];
  final _Delivery delivery = _Delivery();
  int get totalRequired => required.values.fold(0, (a, b) => a + b);
  int get totalDone => done.values.fold(0, (a, b) => a + b);
  int get highRequired =>
      (required['high'] ?? 0) + (required['urgent'] ?? 0);
  int get highDone => (done['high'] ?? 0) + (done['urgent'] ?? 0);
  double get rate => totalRequired == 0 ? 0 : totalDone * 100 / totalRequired;
  double get highRate =>
      highRequired == 0 ? 0 : highDone * 100 / highRequired;
  double get reportRate =>
      reports == 0 ? 0 : approvedReports * 100 / reports;
  double priorityRate(String key) =>
      (required[key] ?? 0) == 0 ? 0 : (done[key] ?? 0) * 100 / required[key]!;
}

class _Branch {
  _Branch(this.name);
  final String name;
  int staff = 0,
      required = 0,
      done = 0,
      highRequired = 0,
      highDone = 0,
      reports = 0,
      approvedReports = 0,
      delayed = 0,
      rolloverCount = 0;
  double get rate => required == 0 ? 0 : done * 100 / required;
}

class _EvaluationSubject {
  const _EvaluationSubject({
    required this.name,
    required this.totalTasks,
    required this.doneTasks,
    required this.delayedTasks,
    this.rolloverCount = 0,
    required this.totalReports,
    required this.approvedReports,
    this.employee,
  });

  final String name;
  final int totalTasks, doneTasks, delayedTasks, rolloverCount, totalReports, approvedReports;
  final _Employee? employee;
  int get totalUnits => totalTasks + totalReports;
  int get doneUnits => doneTasks + approvedReports;
  double get rate => totalUnits == 0 ? 0 : doneUnits * 100 / totalUnits;
}

class _EmployeePeriodSeries {
  const _EmployeePeriodSeries(this.name, this.color, this.values);
  final String name;
  final Color color;
  final List<double?> values;
}

class _PeriodOutcome {
  const _PeriodOutcome({
    required this.label,
    required this.completionRate,
    required this.missedRate,
  });
  final String label;
  final double completionRate, missedRate;
}

class _EmployeePeriodLinePainter extends CustomPainter {
  const _EmployeePeriodLinePainter({required this.periods, required this.series});
  final List<DateTime> periods;
  final List<_EmployeePeriodSeries> series;

  @override
  void paint(Canvas canvas, Size size) {
    if (periods.isEmpty) return;
    const left = 38.0;
    const rightInset = 10.0;
    const top = 12.0;
    const bottomInset = 30.0;
    final right = size.width - rightInset;
    final bottom = size.height - bottomInset;
    final plotHeight = bottom - top;
    final plotWidth = right - left;
    final gridPaint = Paint()..color = const Color(0xFFE6EAEE)..strokeWidth = 1;
    final axisStyle = const TextStyle(color: Color(0xFF74808A), fontSize: 9);
    for (var value = 0; value <= 100; value += 25) {
      final y = bottom - plotHeight * value / 100;
      canvas.drawLine(Offset(left, y), Offset(right, y), gridPaint);
      final label = TextPainter(
        text: TextSpan(text: '$value%', style: axisStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(0, y - label.height / 2));
    }
    for (var i = 0; i < periods.length; i++) {
      final x = periods.length == 1
          ? right - plotWidth / 2
          : right - plotWidth * i / (periods.length - 1);
      final text = TextPainter(
        text: TextSpan(text: _shortLabel(periods[i]), style: axisStyle),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.center,
      )..layout(maxWidth: 52);
      text.paint(canvas, Offset(x - text.width / 2, bottom + 7));
    }
    for (final item in series) {
      final points = <Offset>[];
      for (var i = 0; i < periods.length && i < item.values.length; i++) {
        final value = item.values[i];
        if (value == null) continue;
        final x = periods.length == 1
            ? right - plotWidth / 2
            : right - plotWidth * i / (periods.length - 1);
        points.add(
          Offset(
            x,
            bottom - plotHeight * value.clamp(0.0, 100.0).toDouble() / 100,
          ),
        );
      }
      if (points.isEmpty) continue;
      final linePaint = Paint()
        ..color = item.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      if (points.length > 1) canvas.drawPath(path, linePaint);
      final pointPaint = Paint()..color = item.color;
      for (final point in points) {
        canvas.drawCircle(point, 4, Paint()..color = Colors.white);
        canvas.drawCircle(point, 2.5, pointPaint);
      }
    }
  }

  String _shortLabel(DateTime date) {
    const names = ['ينا', 'فبر', 'مار', 'أبر', 'ماي', 'يون', 'يول', 'أغس', 'سبت', 'أكت', 'نوف', 'ديس'];
    return '${names[date.month - 1]} ${date.year % 100}';
  }

  @override
  bool shouldRepaint(covariant _EmployeePeriodLinePainter oldDelegate) => true;
}

class _PeriodOutcomeBarPainter extends CustomPainter {
  const _PeriodOutcomeBarPainter({required this.points});
  final List<_PeriodOutcome> points;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    const left = 38.0;
    const rightInset = 10.0;
    const top = 12.0;
    const bottomInset = 30.0;
    final right = size.width - rightInset;
    final bottom = size.height - bottomInset;
    final plotHeight = bottom - top;
    final plotWidth = right - left;
    final gridPaint = Paint()..color = const Color(0xFFE6EAEE)..strokeWidth = 1;
    final labelStyle = const TextStyle(color: Color(0xFF74808A), fontSize: 9);
    for (var value = 0; value <= 100; value += 25) {
      final y = bottom - plotHeight * value / 100;
      canvas.drawLine(Offset(left, y), Offset(right, y), gridPaint);
      final label = TextPainter(
        text: TextSpan(text: '$value%', style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(0, y - label.height / 2));
    }
    final groupWidth = plotWidth / points.length;
    final barWidth = (groupWidth * .22).clamp(5.0, 14.0).toDouble();
    for (var i = 0; i < points.length; i++) {
      final centerX = right - groupWidth * (i + .5);
      final firstX = centerX - barWidth - 1;
      final secondX = centerX + 1;
      final completionHeight =
          (plotHeight * points[i].completionRate.clamp(0.0, 100.0) / 100)
              .toDouble();
      final missedHeight =
          (plotHeight * points[i].missedRate.clamp(0.0, 100.0) / 100)
              .toDouble();
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(firstX, bottom - completionHeight, barWidth, completionHeight),
          const Radius.circular(3),
        ),
        Paint()..color = const Color(0xFF16845F),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(secondX, bottom - missedHeight, barWidth, missedHeight),
          const Radius.circular(3),
        ),
        Paint()..color = const Color(0xFFC74650),
      );
      final label = TextPainter(
        text: TextSpan(text: points[i].label, style: labelStyle),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.center,
      )..layout(maxWidth: groupWidth);
      label.paint(canvas, Offset(centerX - label.width / 2, bottom + 7));
    }
  }

  @override
  bool shouldRepaint(covariant _PeriodOutcomeBarPainter oldDelegate) => true;
}

class _EmployeeTaskStatusScreen extends StatefulWidget {
  const _EmployeeTaskStatusScreen({required this.employee});

  final _Employee employee;

  @override
  State<_EmployeeTaskStatusScreen> createState() =>
      _EmployeeTaskStatusScreenState();
}

class _EmployeeTaskStatusScreenState
    extends State<_EmployeeTaskStatusScreen> {
  static const double _a4Width = 794;
  static const double _a4Height = 1123;
  final TransformationController _zoomController = TransformationController();
  bool _initialZoomSet = false;
  bool _isZoomed = false;
  Size? _zoomViewportSize;
  AppShellRouteController? _shellController;

  _Employee get employee => widget.employee;

  @override
  void dispose() {
    _shellController?.updateTitle(null);
    _shellController?.updateTitleBarActions(null);
    _zoomController.dispose();
    super.dispose();
  }

  List<_TaskSummary> _summaries() {
    final grouped = <String, List<_Task>>{};
    for (final task in employee.tasks) {
      grouped.putIfAbsent(task.groupKey, () => <_Task>[]).add(task);
    }
    List<String> uniqueDates(Iterable<String> rawDates) {
      final byDay = <String, String>{};
      for (final raw in rawDates.where((value) => value.isNotEmpty)) {
        final date = DateTime.tryParse(raw)?.toLocal();
        final key = date == null
            ? raw
            : '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
        byDay.putIfAbsent(key, () => raw);
      }
      final dates = byDay.values.toList()
        ..sort((a, b) {
          final left = DateTime.tryParse(a)?.toLocal();
          final right = DateTime.tryParse(b)?.toLocal();
          if (left == null || right == null) return a.compareTo(b);
          return left.compareTo(right);
        });
      return dates;
    }

    final summaries = <_TaskSummary>[];
    for (final tasks in grouped.values) {
      final missedDates = uniqueDates(tasks.expand((task) => task.missedDates));
      final sentDates = uniqueDates(tasks.map((task) => task.sentAt));
      final completedDates = uniqueDates(
        tasks.where((task) => task.isDone).map((task) => task.completedAt),
      );
      final isApproved = tasks.any(
        (task) =>
            task.status == 'completed_approved' ||
            task.status == 'approved' ||
            task.reportStatus == 'approved',
      );
      final approvedDates = uniqueDates(
        tasks
            .where(
              (task) =>
                  task.status == 'completed_approved' ||
                  task.status == 'approved' ||
                  task.reportStatus == 'approved',
            )
            .map(
              (task) => task.reportReviewedAt.isNotEmpty
                  ? task.reportReviewedAt
                  : task.completedAt,
            ),
      );
      final isDelayed = tasks.any((task) => task.isDelayed);
      final isNotExecuted = missedDates.isNotEmpty ||
          tasks.any((task) => task.isDelayed && !task.isDone);
      final isWaitingReview = tasks.any(
        (task) =>
            task.status == 'report_submitted' ||
            task.status == 'submitted' ||
            task.reportStatus == 'submitted',
      );
      final isCompleted = tasks.any((task) => task.isDone);
      final rolloverCount = tasks.fold<int>(
        0,
        (sum, task) => sum + task.rolloverCount,
      );
      summaries.add(
        _TaskSummary(
            title: tasks.first.title,
            tasks: List<_Task>.unmodifiable(tasks),
            missedCount: missedDates.length,
          sentDates: sentDates,
          missedDates: missedDates,
          completedDates: completedDates,
          approvedDates: approvedDates,
          rolloverCount: rolloverCount,
          isApproved: isApproved,
          isDelayed: isDelayed,
          isNotExecuted: isNotExecuted,
          isWaitingReview: isWaitingReview,
          isCompleted: isCompleted,
        ),
      );
    }
    summaries.sort((a, b) => a.title.compareTo(b.title));
    return summaries;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppShellRouteScope.controllerOf(context);
    if (identical(controller, _shellController)) return;
    _shellController?.updateTitle(null);
    _shellController?.updateTitleBarActions(null);
    _shellController = controller;
    controller?.updateTitle('كشف تحليلات أداء الموظف');
    controller?.updateTitleBarActions(_toolbarActions());
  }

  Widget _toolbarActions() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      OutlinedButton.icon(
        onPressed: _sharePdf,
        icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
        label: const Text('تصدير PDF'),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.navy,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          visualDensity: VisualDensity.compact,
          shape: const StadiumBorder(),
        ),
      ),
      const SizedBox(width: 5),
      OutlinedButton.icon(
        onPressed: _printPdf,
        icon: const Icon(Icons.print_outlined, size: 18),
        label: const Text('طباعة'),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.navy,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          visualDensity: VisualDensity.compact,
          shape: const StadiumBorder(),
        ),
      ),
    ],
  );

  Future<Uint8List> _buildPdfBytes() async {
    final reportTheme = await ReportPdfTheme.load();
    final document = pw.Document(theme: await ReportPdfTheme.pdfTheme());
    final summaries = _summaries();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(24, 22, 24, 28),
        build: (pdfContext) => [
          reportTheme.header(
            'كشف تحليلات أداء الموظف',
            employee: employee.name,
            branch: employee.branchName,
            period: _periodLabel(summaries),
          ),
          pw.SizedBox(height: 10),
          for (final summary in summaries) ...[
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(7),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromInt(
                  summary.isNotExecuted ? 0xFFFFF3F0 : 0xFFEAF2FA,
                ),
                border: pw.Border.all(color: ReportPdfTheme.officialBorder),
              ),
              child: pw.Text(
                '${_pdfText(summary.title)}  •  ${summary.tasks.length} سجل  •  ${summary.isNotExecuted ? 'لم تُنفذ ${summary.missedCount}' : summary.isApproved ? 'معتمدة' : 'قيد التنفيذ'}',
                textDirection: pw.TextDirection.rtl,
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
              ),
            ),
            pw.Directionality(
              textDirection: pw.TextDirection.rtl,
              child: pw.Table(
                border: pw.TableBorder.all(color: ReportPdfTheme.officialBorder, width: .5),
                children: [
                  _pdfRow(const ['التاريخ', 'الإرسال', 'عدم التنفيذ', 'التنفيذ', 'الاعتماد', 'الترحيل', 'الحالة'], isHeader: true),
                  for (final task in _orderedTasks(summary))
                    _pdfRow([
                      _formatDate(task.sentAt),
                      _formatShortDate(task.sentAt),
                      task.missedDates.isEmpty ? '0' : '${task.missedDates.length}',
                      task.isDone ? _formatShortDate(task.completedAt) : '--',
                      _isTaskApproved(task) ? _formatShortDate(task.reportReviewedAt.isNotEmpty ? task.reportReviewedAt : task.completedAt) : '--',
                      '${task.rolloverCount}',
                      _taskStatus(task),
                    ]),
                ],
              ),
            ),
            pw.SizedBox(height: 9),
          ],
        ],
        footer: (context) => reportTheme.footer(context),
      ),
    );
    return document.save();
  }

  pw.TableRow _pdfRow(List<String> values, {bool isHeader = false}) => pw.TableRow(
    decoration: isHeader ? pw.BoxDecoration(color: ReportPdfTheme.officialLightBlue) : null,
    children: [
      for (final value in values)
        pw.Padding(
          padding: const pw.EdgeInsets.all(4),
          child: pw.Text(
            _pdfText(value),
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              fontSize: ReportPdfTheme.pdfTableSmallFontSize,
              fontWeight: isHeader ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ),
    ],
  );

  String _pdfText(String value) => reportPdfSafeText(value);

  Future<void> _sharePdf() async {
    try {
      final bytes = await _buildPdfBytes();
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'employee-performance-${employee.id}.pdf',
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userErrorMessage(error, fallback: 'تعذر تجهيز ملف PDF.'))),
        );
      }
    }
  }

  Future<void> _printPdf() async {
    try {
      final bytes = await _buildPdfBytes();
      await Printing.layoutPdf(onLayout: (_) async => bytes);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userErrorMessage(error, fallback: 'تعذرت الطباعة.'))),
        );
      }
    }
  }

  List<_Task> _orderedTasks(_TaskSummary summary) => summary.tasks.toList()
    ..sort((a, b) => _dateValue(b.sentAt).compareTo(_dateValue(a.sentAt)));

  DateTime _dateValue(String raw) => DateTime.tryParse(raw)?.toLocal() ?? DateTime(1970);

  bool _isTaskApproved(_Task task) =>
      task.status == 'completed_approved' ||
      task.status == 'approved' ||
      task.reportStatus == 'approved';

  bool _isTaskSubmitted(_Task task) =>
      task.status == 'report_submitted' ||
      task.status == 'submitted' ||
      task.reportStatus == 'submitted';

  String _taskStatus(_Task task) {
    if (_isTaskApproved(task)) return 'معتمدة';
    if (task.missedDates.isNotEmpty || (task.isDelayed && !task.isDone)) return 'لم تُنفذ';
    if (task.isDelayed) return 'متأخرة';
    if (_isTaskSubmitted(task)) return 'للمراجعة';
    if (task.isDone) return 'منجزة';
    return 'قيد التنفيذ';
  }

  String _periodLabel(List<_TaskSummary> summaries) {
    final dates = summaries.expand((summary) => summary.tasks).map((task) => _dateValue(task.sentAt)).toList();
    final date = dates.isEmpty ? DateTime.now() : dates.reduce((a, b) => a.isAfter(b) ? a : b);
    const months = [
      'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو',
      'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
    ];
    return '${months[date.month - 1]} ${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    final summaries = _summaries();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF6F8FA),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final pageWidth = _a4Width + 24;
              final pageHeight = _a4Height + 24;
              final fitScale = (constraints.maxWidth / pageWidth).clamp(.2, 1.0).toDouble();
              final viewport = Size(constraints.maxWidth, constraints.maxHeight);
              final left = ((constraints.maxWidth - pageWidth * fitScale) / 2).clamp(0.0, double.infinity).toDouble();
              final top = ((constraints.maxHeight - pageHeight * fitScale) / 2).clamp(0.0, double.infinity).toDouble();
              Matrix4 fittedTransform() => Matrix4.identity()..translate(left, top)..scale(fitScale);
              void resetZoom() {
                _zoomController.value = fittedTransform();
                if (_isZoomed && mounted) setState(() => _isZoomed = false);
              }
              if (!_initialZoomSet || _zoomViewportSize != viewport) {
                _initialZoomSet = true;
                _zoomViewportSize = viewport;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || _zoomViewportSize != viewport) return;
                  _zoomController.value = fittedTransform();
                });
              }
              return GestureDetector(
                onDoubleTap: resetZoom,
                child: InteractiveViewer(
                  transformationController: _zoomController,
                  constrained: false,
                  alignment: Alignment.topLeft,
                  clipBehavior: Clip.hardEdge,
                  minScale: fitScale,
                  maxScale: 2.5,
                  panEnabled: _isZoomed,
                  boundaryMargin: EdgeInsets.zero,
                  onInteractionUpdate: (_) {
                    final zoomed = _zoomController.value.getMaxScaleOnAxis() > fitScale + .01;
                    if (zoomed != _isZoomed && mounted) setState(() => _isZoomed = zoomed);
                  },
                  onInteractionEnd: (_) {
                    if (_zoomController.value.getMaxScaleOnAxis() <= fitScale + .02) resetZoom();
                  },
                  child: Container(
                    width: _a4Width,
                    constraints: const BoxConstraints(minHeight: _a4Height),
                    margin: const EdgeInsets.all(12),
                    padding: const EdgeInsets.fromLTRB(30, 24, 30, 30),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFD6DDE1)),
                      boxShadow: const [BoxShadow(color: Color(0x18000000), blurRadius: 12, offset: Offset(0, 4))],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _employeeSummary(summaries),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            const Icon(Icons.assignment_outlined, color: AppColors.navy, size: 22),
                            const SizedBox(width: 7),
                            const Expanded(
                              child: Text(
                                'كشف السجلات التفصيلي (مجمّع حسب المهمة)',
                                textAlign: TextAlign.right,
                                style: TextStyle(color: AppColors.navy, fontSize: 18, fontWeight: FontWeight.w900),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(_periodLabel(summaries), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (summaries.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('لا توجد مهام ضمن الفلاتر المحددة.', textAlign: TextAlign.center),
                          )
                        else
                          for (final summary in summaries) _taskCard(summary),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _employeeSummary(List<_TaskSummary> summaries) {
    final tasks = summaries.expand((summary) => summary.tasks).toList();
    final approved = tasks.where(_isTaskApproved).length;
    final missed = summaries.fold<int>(0, (sum, summary) => sum + summary.missedCount);
    final rollovers = tasks.fold<int>(0, (sum, task) => sum + task.rolloverCount);
    final initials = employee.name.trim().isEmpty ? 'م' : employee.name.trim().characters.first;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD8E0E7)),
        boxShadow: const [BoxShadow(color: Color(0x100B3458), blurRadius: 12, offset: Offset(0, 4))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 31,
                backgroundColor: const Color(0xFFF0F3F7),
                foregroundColor: AppColors.navy,
                child: Text(initials, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(employee.name, textAlign: TextAlign.right, style: const TextStyle(color: AppColors.navy, fontSize: 23, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 3),
                    Text('${employee.roleName} - ${employee.branchName}  •  ${_periodLabel(summaries)}', textAlign: TextAlign.right, style: const TextStyle(color: AppColors.muted, fontSize: 15)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.start,
            spacing: 8,
            runSpacing: 8,
            children: [
              _summaryChip('السجلات: ${tasks.length}', const Color(0xFFF0F3F7), AppColors.navy, Icons.assignment_outlined),
              _summaryChip('معتمدة: $approved', const Color(0xFFE0F4EB), const Color(0xFF12805C), Icons.check_circle),
              _summaryChip('لم تُنفذ: $missed', const Color(0xFFFFE5E5), const Color(0xFFC43C4C), Icons.warning_rounded),
              _summaryChip('ترحيل: $rollovers', const Color(0xFFFFF1D6), const Color(0xFF9A6A16), Icons.sync),
            ],
          ),
        ],
      ),
    );
  }

  Widget _summaryChip(String text, Color background, Color foreground, IconData icon) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(7)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [Icon(icon, color: foreground, size: 17), const SizedBox(width: 5), Text(text, style: TextStyle(color: foreground, fontWeight: FontWeight.w800, fontSize: 14))],
    ),
  );

  Widget _taskCard(_TaskSummary summary) {
    final tasks = _orderedTasks(summary);
    final color = summary.isNotExecuted ? const Color(0xFFDA7A77) : summary.isApproved ? const Color(0xFF90B9D6) : const Color(0xFFD6DDE5);
    final headerColor = summary.isNotExecuted ? const Color(0xFFFFF4E8) : summary.isApproved ? const Color(0xFFEEF6FD) : const Color(0xFFF4F6F8);
    final approvedCount = summary.tasks.where(_isTaskApproved).length;
    final doneCount = summary.tasks.where((task) => task.isDone).length;
    final completion = summary.tasks.isEmpty ? 0 : (doneCount * 100 / summary.tasks.length).round();
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: color, width: 1.2), boxShadow: const [BoxShadow(color: Color(0x0A000000), blurRadius: 6, offset: Offset(0, 2))]),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: headerColor,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.assignment_outlined, color: summary.isNotExecuted ? const Color(0xFF9A6A16) : AppColors.navy),
                const SizedBox(width: 7),
                Expanded(child: Text('المهمة: ${summary.title}', maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(color: summary.isNotExecuted ? const Color(0xFF9A6A16) : AppColors.navy, fontSize: 17, fontWeight: FontWeight.w900))),
                const SizedBox(width: 8),
                _statusChip('${tasks.length} سجل • ${_groupLabel(summary)}', _groupColor(summary)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('كشف تفصيلي', textAlign: TextAlign.right, style: TextStyle(color: AppColors.navy, fontSize: 16, fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                _recordsTable(tasks),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: summary.isNotExecuted ? const Color(0xFFFFF3F2) : const Color(0xFFF4F7FA), border: const Border(top: BorderSide(color: Color(0xFFE2E7EB)))),
            child: Text(
              'إجمالي: ${summary.isNotExecuted ? 'غير منفذة ${summary.missedCount}' : 'سجلات ${summary.tasks.length}'}  •  نسبة الإنجاز: $completion%  •  ترحيل: ${summary.rolloverCount}  •  معتمدة: $approvedCount',
              textAlign: TextAlign.right,
              style: TextStyle(color: summary.isNotExecuted ? const Color(0xFF9E4247) : AppColors.muted, fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  String _groupLabel(_TaskSummary summary) {
    if (summary.isNotExecuted) return 'لم تُنفذ ${summary.missedCount}';
    if (summary.isApproved) return 'معتمدة';
    if (summary.isWaitingReview) return 'بانتظار المراجعة';
    if (summary.isDelayed) return 'متأخرة';
    return 'قيد التنفيذ';
  }

  Color _groupColor(_TaskSummary summary) {
    if (summary.isNotExecuted) return const Color(0xFFC74650);
    if (summary.isApproved) return const Color(0xFF16845F);
    if (summary.isWaitingReview || summary.isDelayed) return const Color(0xFF9A6A16);
    return AppColors.navy;
  }

  Widget _recordsTable(List<_Task> tasks) {
    final headers = const ['التاريخ', 'الإرسال', 'عدم التنفيذ', 'التنفيذ', 'الاعتماد', 'الترحيل', 'الحالة'];
    final widths = const <int, TableColumnWidth>{
      0: FlexColumnWidth(1.35), 1: FlexColumnWidth(.9), 2: FlexColumnWidth(1.05),
      3: FlexColumnWidth(.9), 4: FlexColumnWidth(.9), 5: FlexColumnWidth(.8),
      6: FlexColumnWidth(1.0),
    };
    return Table(
      columnWidths: widths,
      border: const TableBorder(horizontalInside: BorderSide(color: Color(0xFFE1E5E9))),
      children: [
        TableRow(
          decoration: const BoxDecoration(color: Color(0xFFF0F2F5)),
          children: [for (final header in headers) _tableCell(header, header: true)],
        ),
        for (final task in tasks)
          TableRow(
            children: [
              _tableCell(_formatDate(task.sentAt)),
              _tableCell(_formatShortDate(task.sentAt)),
              _tableCell(task.missedDates.isEmpty ? '0' : '${task.missedDates.length}', color: task.missedDates.isEmpty ? null : const Color(0xFFC74650), icon: task.missedDates.isEmpty ? null : Icons.warning_rounded),
              _tableCell(task.isDone ? _formatShortDate(task.completedAt) : '--'),
              _tableCell(_isTaskApproved(task) ? _formatShortDate(task.reportReviewedAt.isNotEmpty ? task.reportReviewedAt : task.completedAt) : '--'),
              _tableCell(task.rolloverCount == 0 ? '0' : '${task.rolloverCount}', color: task.rolloverCount == 0 ? null : const Color(0xFF9A6A16), icon: task.rolloverCount == 0 ? null : Icons.sync),
              _tableCell(_taskStatus(task), statusColor: _statusColor(task)),
            ],
          ),
      ],
    );
  }

  Widget _tableCell(String value, {bool header = false, Color? color, Color? statusColor, IconData? icon}) => Container(
    alignment: Alignment.center,
    constraints: const BoxConstraints(minHeight: 38),
    padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
    child: statusColor != null
        ? Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4), decoration: BoxDecoration(color: statusColor.withValues(alpha: .12), borderRadius: BorderRadius.circular(6)), child: Text(value, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: statusColor, fontSize: 11, fontWeight: FontWeight.w800)))
        : icon != null
        ? Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: Text(value, textAlign: TextAlign.center, style: TextStyle(color: color ?? AppColors.navy, fontSize: 12, fontWeight: FontWeight.w700))), const SizedBox(width: 2), Icon(icon, size: 13, color: color)])
        : Text(value, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: RegExp(r'^\d').hasMatch(value) ? TextDirection.ltr : null, style: TextStyle(color: color ?? (header ? AppColors.navy : const Color(0xFF202B36)), fontSize: header ? 12 : 11.5, fontWeight: header ? FontWeight.w800 : FontWeight.w500)),
  );

  Color _statusColor(_Task task) {
    if (_isTaskApproved(task)) return const Color(0xFF16845F);
    if (task.missedDates.isNotEmpty || (task.isDelayed && !task.isDone)) return const Color(0xFFC74650);
    if (task.isDelayed || _isTaskSubmitted(task)) return const Color(0xFF9A6A16);
    if (task.isDone) return const Color(0xFF16845F);
    return AppColors.navy;
  }

  Widget _statusChip(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(7)),
    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w800)),
  );

  String _formatShortDate(String raw) {
    final value = DateTime.tryParse(raw)?.toLocal();
    if (value == null) return '--';
    return '${value.month.toString().padLeft(2, '0')}/${value.day.toString().padLeft(2, '0')}';
  }

  String _formatDate(String raw) {
    final value = DateTime.tryParse(raw)?.toLocal();
    if (value == null) return '--';
    return '${value.year}/${value.month.toString().padLeft(2, '0')}/${value.day.toString().padLeft(2, '0')}';
  }
}
