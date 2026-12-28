#!/usr/bin/env python3
"""Repository-level contract checks for the unified/legacy task paths."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


def require(text: str, pattern: str, label: str) -> None:
    if not re.search(pattern, text, re.MULTILINE):
        raise AssertionError(f"missing {label}: {pattern}")


def main() -> None:
    detail_migration = read(
        "supabase/migrations/20261202150000_unified_task_detail_read_api.sql"
    )
    list_migration = read(
        "supabase/migrations/20261202120000_unified_task_read_api.sql"
    )
    list_expansion = read(
        "supabase/migrations/20261202153000_expand_task_list_read_api.sql"
    )
    delete_migration = read(
        "supabase/migrations/20261202160000_admin_unified_task_delete_api.sql"
    )
    group_report_migration = read(
        "supabase/migrations/20261204211000_create_unified_table_group_report.sql"
    )
    group_report_template_migration = read(
        "supabase/migrations/20261204213300_unified_report_designer_template.sql"
    )
    detail_screen = read("apps/flutter/lib/features/tasks/task_detail_screen.dart")
    table_screen = read(
        "apps/flutter/lib/features/home/unified_task_table_screen.dart"
    )
    table_editor = read("apps/flutter/lib/features/home/unified_task_table_editor.dart")
    report_config_editors = read("apps/flutter/lib/features/admin/report_field_config_editors.dart")
    admin_screen = read("apps/flutter/lib/features/admin/task_management_screen.dart")
    admin_dashboard = read("apps/flutter/lib/features/admin/admin_screen.dart")
    home_screen = read("apps/flutter/lib/features/home/home_screen.dart")
    performance_screen = read("apps/flutter/lib/features/admin/performance_analytics_screen.dart")
    tasks_screen = read("apps/flutter/lib/features/tasks/tasks_screen.dart")
    offline_banner = read("apps/flutter/lib/shared/offline_banner.dart")
    app_shell = read("apps/flutter/lib/shared/app_shell.dart")
    visible_task_migration = read(
        "supabase/migrations/20261207194700_exclude_consolidated_reports_from_visible_tasks.sql"
    )
    employee_report_migration = read(
        "supabase/migrations/20261207182500_aggregate_approved_employee_report_fields.sql"
    )
    employee_report_display = read("apps/flutter/lib/features/tasks/task_report_display.dart")
    task_report_workflow_migration = read(
        "supabase/migrations/20261209163900_fix_task_snapshot_report_workflow.sql"
    )
    router = read("apps/flutter/lib/core/router.dart")

    require(detail_migration, r"create or replace function public\.get_visible_task_details", "detail RPC")
    for key in ("'task'", "'fields'", "'steps'", "'snapshots'", "'reports'", "'drafts'"):
        require(detail_migration, re.escape(key), f"detail payload key {key}")
    require(list_migration, r"create or replace function public\.list_visible_tasks", "list RPC")
    require(list_expansion, r"branch_id uuid", "list branch contract")
    require(delete_migration, r"create or replace function public\.admin_delete_unified_task", "unified delete RPC")
    require(delete_migration, r"public\.admin_delete_task\(", "legacy delete delegation")

    require(detail_screen, r"rpc\(\s*['\"]get_visible_task_details['\"]", "details RPC caller")
    task_overview = detail_screen.split("Widget _taskOverviewCard()", 1)[1].split(
        "Widget _detailBadge(", 1
    )[0]
    require(task_overview, r"_taskTitle\(\)[\s\S]{0,900}الحالة:.*_taskStatusLabel", "task overview retains its title and status")
    require(task_overview, r"موعد الاستحقاق:[\s\S]{0,250}_localDateTime", "task overview retains the due date")
    require(
        task_overview,
        r"Semantics\(\s*label: 'موعد الاستحقاق: \$\{_localDateTime\(dueAt\)\}'[\s\S]{0,350}FittedBox\([\s\S]{0,180}BoxFit\.scaleDown[\s\S]{0,250}Text\(\s*_localDateTime\(dueAt\)",
        "task overview shows the full due date and time, scaling to fit without a visible long label",
    )
    due_display = task_overview.split("Semantics(", 1)[1].split(
        "if (_isRolledTaskBlocked)", 1
    )[0]
    if "TextOverflow.ellipsis" in due_display:
        raise AssertionError("task due date and time must not be truncated with an ellipsis")
    if "return Container(" in task_overview:
        raise AssertionError("task overview must not have an outer card container")
    require(
        task_overview,
        r"Row\([\s\S]{0,800}_detailBadge\([\s\S]{0,1800}موعد الاستحقاق:",
        "task status and due date share one responsive row",
    )
    for removed_task_overview_field in ("الأولوية:", "المخرج:", "الوقت:"):
        if removed_task_overview_field in task_overview:
            raise AssertionError(
                "task overview must keep only status and due date besides the task title: "
                + removed_task_overview_field
            )
    task_title_actions = detail_screen.split(
        "Widget? _taskReportTitleActions(", 1
    )[1].split("@override", 1)[0]
    require(task_title_actions, r"spacing: 8,\s*runSpacing: 6", "task title toolbar actions have visible spacing")
    require(
        task_title_actions,
        r"if \(hasMultiForm && status == 'approved'\)[\s\S]{0,350}Text\('معتمد'\)[\s\S]{0,500}tooltip: 'تصدير PDF'",
        "approved report badge appears beside PDF export in the title toolbar",
    )
    if "مكتملة ومعتمدة" in detail_screen:
        raise AssertionError("the separate completed-and-approved badge must be removed")
    for preserved_action in ("_status('in_progress')", "_submitSnapshot(", "_saveSnapshotDraft(", "_shareSnapshotPdf("):
        require(task_title_actions, re.escape(preserved_action), f"task toolbar preserves {preserved_action}")
    require(table_screen, r"rpc\(['\"]list_visible_tasks['\"]", "list RPC caller")
    require(table_screen, r"rpc\(['\"]create_task_with_report_form['\"]", "create RPC caller")
    report_designer = read(
        "apps/flutter/lib/features/admin/report_designer_screen.dart"
    )
    designer_editor = report_designer.split("Widget _editor()", 1)[1].split(
        "Widget _preview()", 1
    )[0]
    if re.search(r"\b_preview\(\)", designer_editor):
        raise AssertionError("employee report preview must not be embedded in the designer")
    require(designer_editor, r"_showFullPreview", "full report preview remains available")
    require(report_designer, r"معاينة التقرير بشكل كامل", "full preview action remains labeled")
    require(report_designer, r"'label': ''", "new report fields start with a blank label")
    require(report_designer, r"'field_type': ''", "new report fields start without a selected type")
    require(report_designer, r"اختر نوعًا صالحًا للحقل", "saving a report field requires selecting a supported type")
    require(report_designer, r"blankNewColumnName: true", "new report table columns start with a blank label")
    require(report_designer, r"preserveBlankTypes: true", "report designer preserves unselected table-column types")
    require(report_designer, r"اختر نوعًا صالحًا لكل عمود", "saving a report table column requires selecting a supported type")
    require(report_designer, r"inputDecorationTheme: InputDecorationTheme", "report designer inputs use a consistent visual style")
    require(
        report_designer,
        r"message\.contains\('role_code'\)[\s\S]{0,220}message\.contains\('23502'\)",
        "missing generic-template database migration gets a specific user-facing explanation",
    )
    require(report_designer, r"'p_role_code': null", "designer saves templates without a role")
    require(
        admin_screen,
        r"r\['role_code'\] == null \|\|\s*_s\(r\['role_code'\]\) == role",
        "task management offers generic role-neutral report templates",
    )
    require(
        admin_screen,
        r"_s\(r\['id'\]\) == reportTemplateId[\s\S]{0,120}r\['role_code'\] == null",
        "changing task role preserves a selected generic report template",
    )
    generic_report_migration = read(
        "supabase/migrations/20261226134200_generic_report_templates_preserve_history.sql"
    )
    require(
        generic_report_migration,
        r"ALTER TABLE public\.report_form_templates ALTER COLUMN role_code DROP NOT NULL",
        "generic report migration allows role-neutral template rows",
    )
    require(
        generic_report_migration,
        r"UPDATE public\.report_form_templates SET role_code = NULL WHERE role_code IS NOT NULL",
        "generic report migration removes template-role association",
    )
    report_field_types = read(
        "apps/flutter/lib/features/admin/report_designer_field_types.dart"
    )
    independent_reports = read(
        "apps/flutter/lib/features/reports/independent_reports_screen.dart"
    )
    automatic_report_migration = read(
        "supabase/migrations/20261211031500_allow_canonical_task_report_types.sql"
    )
    report_update_migration = read(
        "supabase/migrations/20261211103500_allow_canonical_task_report_update.sql"
    )
    designer_type_block = report_field_types.split(
        "const reportDesignerFieldTypes = <String, String>{", 1
    )[1].split("};", 1)[0]
    designer_types = set(re.findall(r"^\s*'([^']+)':", designer_type_block, re.MULTILINE))
    rpc_type_block = automatic_report_migration.split("v_type NOT IN (", 1)[1].split(")", 1)[0]
    rpc_types = set(re.findall(r"'([^']+)'", rpc_type_block))
    missing_rpc_types = sorted(designer_types - rpc_types)
    if missing_rpc_types:
        raise AssertionError(
            "automatic task-report RPC does not accept designer types: "
            + ", ".join(missing_rpc_types)
        )
    update_type_block = report_update_migration.split("v_type not in (", 1)[1].split(") then", 1)[0]
    update_rpc_types = set(re.findall(r"'([^']+)'", update_type_block))
    missing_update_types = sorted(designer_types - update_rpc_types)
    if missing_update_types:
        raise AssertionError(
            "unified task-report update RPC does not accept designer types: "
            + ", ".join(missing_update_types)
        )
    require(automatic_report_migration, r"jsonb_array_length\(p_report_schema\) > 30", "automatic report RPC 30-field limit")
    require(table_editor, r"schema\.length >= 30", "task report editor enforces the 30-field limit")
    require(table_editor, r"maxHeight: MediaQuery\.sizeOf\(context\)\.height \* \.9", "task report editor dialog stays within the mobile viewport")
    require(table_editor, r"backgroundColor: const Color\(0xFFF4F6FA\)", "task report editor uses the task-creation light background")
    if "title: const Text('معاينة وتعديل تقرير المهمة'" in table_editor:
        raise AssertionError("task report editor must not show the removed dialog title")
    require(table_editor, r"validateTaskReportSchemaForStorage", "task report editor validates fields before saving")
    require(table_editor, r"_manualSchemaFor\(UnifiedTaskRowData row\)[\s\S]{0,180}\?\?\s*const <Map<String, dynamic>>\[\]", "task report editor starts with an empty manual schema")
    require(table_editor, r"DropdownMenuItem\(value: 'auto', child: Text\('يدوي'\)\)", "report field mode is labeled manual")
    require(table_editor, r"إضافة وتعديل حقول التقرير يدويًا", "report field editor is explicitly opened for manual entry")
    require(table_editor, r"'key': 'column_1', 'label': ''", "new task-report table columns start without an autogenerated name")
    require(table_editor, r"taskEditorStyle: true", "task-report table columns use the task-editor layout")
    require(report_config_editors, r"this\.taskEditorStyle = false", "table editor retains its default designer layout")
    require(report_config_editors, r"'label': blankNewColumnName \|\| taskEditorStyle \? '' : 'عمود \$suffix'", "report designer and task-editor columns do not receive autogenerated names")
    require(report_config_editors, r"'type': blankNewColumnName \? '' : 'short_text'", "report designer table columns start without a selected type")
    require(report_config_editors, r"if \(taskEditorStyle\)\s*taskColumnCard\(index\)", "task-editor columns use the screenshot-style card")
    require(report_field_types, r"'date': 'تاريخ'", "task report table columns include the date type")
    require(report_field_types, r"bool preserveBlankTypes = false", "blank column types are preserved only when explicitly requested")
    require(report_field_types, r"if \(type == 'date'\) return 'short_text'", "date columns use database-compatible text storage without a schema change")
    require(report_field_types, r"column\['input_type'\] = 'date'", "date column presentation survives schema storage")
    require(report_config_editors, r"'input_type': value == 'date' \? 'date' : null", "table editor updates the date input marker when the type changes")
    require(detail_screen, r"if \(type == 'date'\)\s*\{[\s\S]{0,500}showDatePicker", "task report date cells open an editable date picker")
    require(detail_screen, r"'\$\{c\['key'\]\}': c\['type'\] == 'date'[\s\S]{0,250}_canonicalDateValue", "new task report table rows default date cells to today")
    require(independent_reports, r"column\['type'\] == 'date'[\s\S]{0,100}\? _today", "new independent report table rows default date cells to today")
    require(independent_reports, r"if \(type == 'date'\)\s*\{[\s\S]{0,500}showDatePicker", "independent report date cells open an editable date picker")
    require(detail_screen, r"img\.bakeOrientation\(decoded\)[\s\S]{0,100}img\.encodePng\(oriented\)", "task report images honor EXIF orientation without forced mirroring")
    if "img.flipHorizontal(oriented)" in detail_screen:
        raise AssertionError("task report images must not be flipped horizontally unconditionally")
    require(detail_screen, r"builder: \(dialogContext\) => Dialog\.fullscreen[\s\S]{0,600}Navigator\.of\(dialogContext\)\.pop\(\)", "task attachment viewer closes through its own navigator context")
    require(router, r"resizeToAvoidBottomInset: state\.uri\.path\.startsWith\('/tasks/'\)", "task detail route resizes around the keyboard")
    require(app_shell, r"this\.resizeToAvoidBottomInset = false", "keyboard resizing remains opt-in for other routes")
    require(app_shell, r"resizeToAvoidBottomInset: widget\.resizeToAvoidBottomInset", "AppShell applies route-specific keyboard resizing")
    if any(
        marker in table_editor + table_screen
        for marker in (
            "reportSchemaBuilder",
            "_automaticSchemaFor",
            "_automaticReportSchema",
            "_generalSchemaFor",
            "_hasKeyword",
        )
    ):
        raise AssertionError("task reports must not generate fields from task text automatically")
    require(table_screen, r"reportSchemasByTask\[unifiedTaskReportKey\(row\)\][\s\S]{0,250}validateTaskReportSchemaForStorage", "task send validates the manually entered report schema")
    require(table_screen, r"final normalizedSchema = reportSchemaForStorage\(schema\)[\s\S]{0,500}'p_report_schema': normalizedSchema", "unified report update normalizes the schema before RPC")
    if re.search(r"rpc\(['\"]create_unified_table_group_report['\"]", table_screen):
        raise AssertionError("new group report creation must not be called from task creation")
    require(table_screen, r"final reportRequired = draft\.reportRequired", "per-task report requirement")
    require(group_report_migration, r"(?i)create or replace function public\.create_unified_table_group_report", "unified group report RPC")
    require(group_report_migration, r"(?i)insert into public\.task_report_collections", "unified report collection links")
    require(group_report_migration, r"report_required=false", "disable per-task reports in a unified group")
    if re.search(r"DropdownMenuItem\(value:\s*'general'", table_editor):
        raise AssertionError("general report mode must not be selectable for new tasks")
    require(table_editor, r"draft\.reportMode == 'general'[\s\S]{0,180}'ready'[\s\S]{0,80}'auto'", "legacy general report mode normalizes to per-task mode")
    require(table_editor, r"labelText: 'عنوان التقرير'", "task report selector is labeled by report title")
    require(table_editor, r"child: Text\(item\.title, overflow: TextOverflow\.ellipsis\)", "designer template options show only the report title")
    for obsolete_report_copy in (
        "قالب مستقل لكل مهمة",
        "أنشئ قالبًا جديدًا أو عدّل قالبًا",
        "سيُنشأ نموذج مستقل لهذه المهمة",
        "يمكن اختبار القالب ومعاينته، ثم تعديله وإضافة حقول",
    ):
        if obsolete_report_copy in table_editor:
            raise AssertionError(
                "task report selector still contains redundant copy: "
                + obsolete_report_copy
            )
    require(table_screen, r"'p_report_template_id': draft\.reportTemplateId", "selected designer template passed to each task")
    require(table_screen, r"report_form_snapshot_immutable[\s\S]{0,400}التقارير السابقة مرتبطة بمهامها", "immutable report keeps historical task linkage")
    editor_call = table_screen.split("UnifiedTaskTableEditor(", 1)[1].split(
        "\n                        ),", 1
    )[0]
    require(
        editor_call,
        r"initialDraft:\s*_approvedCycle != null[\s\S]{0,150}: _editingTask != null[\s\S]{0,150}: null",
        "new task editor does not inherit previous task rows",
    )
    require(
        editor_call,
        r"onSave:\s*_approvedCycle != null[\s\S]{0,120}: _editingTask != null[\s\S]{0,120}: null",
        "new tasks use the create path instead of bulk-updating selected tasks",
    )
    if re.search(r"_draftFromEmployeeTasks|_updateSelectedEmployeeTasks", table_screen):
        raise AssertionError("previous task rows must not be copied into a new task draft")
    require(
        table_screen,
        r"Future<void> _updateExistingTask[\s\S]{0,900}await _updateTaskReportConfiguration",
        "pencil editing still saves the selected task report configuration",
    )
    if re.search(r"_createUnifiedGroupReport|create_unified_table_group_report", table_screen):
        raise AssertionError("unified group report creator must be removed from task-table flow")
    require(group_report_template_migration, r"p_report_template_id uuid", "unified report template contract")
    require(group_report_template_migration, r"IF p_report_template_id IS NOT NULL[\s\S]{0,700}p_report_template_id", "create unified report from designer template")
    require(table_screen, r"rpc\(['\"]admin_update_unified_task['\"]", "unified update RPC caller")
    require(table_screen, r"rpc\(['\"]admin_update_unified_task_report['\"]", "report update RPC caller")
    require(admin_screen, r"admin_delete_unified_task", "unified admin delete caller")
    require(admin_screen, r"admin_delete_task", "legacy admin delete caller")
    require(admin_screen, r"admin_update_task", "legacy admin update caller")
    require(employee_report_display, r"bool isConsolidatedReportTaskRecord", "shared consolidated-report record filter")
    require(visible_task_migration, r"(?i)create or replace function public\.list_visible_tasks", "server task-list RPC migration")
    require(visible_task_migration, r"(?i)NOT EXISTS\s*\([\s\S]{0,180}c\.report_task_id\s*=\s*t\.id", "server excludes linked report_task_id rows")
    require(visible_task_migration, r"(?i)NOT LIKE 'التقرير الموحد لمهام%'", "server fallback excludes legacy report title")
    require(visible_task_migration, r"(?i)NOT LIKE '%تقرير واحد موحد يغطي جميع مهام الجدول للموظف.%'", "server fallback excludes legacy report marker")
    if re.search(r"c\.source_task_id\s*=\s*t\.id", visible_task_migration):
        raise AssertionError("source_task_id rows must remain visible as operational tasks")
    if re.search(r"(?im)^\s*(insert\s+into|update|delete\s+from)\s+public\.(tasks|task_reports|task_report_collections)", visible_task_migration):
        raise AssertionError("server-side exclusion migration must not mutate historical task/report rows")
    require(admin_screen, r"_loadVisibleTaskRows[\s\S]{0,300}rpc\([\s\S]{0,80}list_visible_tasks", "task-management screen reads the canonical server task list")
    require(admin_screen, r"final taskRows = rawTaskRows", "task-management rows are not filtered locally")
    if re.search(r"\.from\(['\"]tasks['\"]\)", admin_screen):
        raise AssertionError("task-management screen must not bypass the server task-list RPC")
    if re.search(r"get _managedTasks =>[\s\S]{0,120}_isConsolidatedReportTask", admin_screen):
        raise AssertionError("task-management counters must use the server-filtered source")
    summary_loader = home_screen.split("Future<Map<String, int>> _loadSummary(", 1)[1].split("bool _isStandaloneReportTask(", 1)[0]
    require(summary_loader, r"rpc\([\s\S]{0,100}list_visible_tasks", "home task counters read the canonical server task list")
    if re.search(r"\.from\(['\"]tasks['\"]\)", summary_loader):
        raise AssertionError("home task counters must not directly read all task rows")
    require(admin_dashboard, r"rpc\([\s\S]{0,100}list_visible_tasks", "admin dashboard task counts use the canonical server task list")
    require(performance_screen, r"_loadVisibleTasks[\s\S]{0,500}rpc\([\s\S]{0,100}list_visible_tasks", "performance analytics use the canonical server task list")
    require(
        performance_screen,
        r"DateTime\? _toDate = DateTime\.now\(\)",
        "analytics end-date filter defaults to today",
    )
    require(
        performance_screen,
        r"_toDate = DateTime\.now\(\)",
        "clearing analytics filters keeps today's end date",
    )
    if "مقارنة الإنجاز وعدم التنفيذ شهريًا" in performance_screen or "_periodComparisonCharts" in performance_screen:
        raise AssertionError("monthly achievement and non-execution card must be removed")
    analytics_date_filter = performance_screen.split(
        "bool _matchesTaskFilter(", 1
    )[1].split("Future<void> _load()", 1)[0]
    require(
        analytics_date_filter,
        r"Iterable<String> rolloverDates[\s\S]{0,500}\.\.\.rolloverDates[\s\S]{0,250}candidateDates\.any\(_isDateInSelectedRange\)",
        "analytics date filter matches any rollover date in the selected range",
    )
    require(
        performance_screen,
        r"final taskRolloverDates = rolloverDatesByTask\[taskId\][\s\S]{0,150}_matchesTaskFilter\(task, rolloverDates: taskRolloverDates\)",
        "analytics load rollover dates before applying the task date filter",
    )
    require(
        performance_screen,
        r"missedTaskDatesForDispatch\([\s\S]{0,180}\)\.where\(_isDateInSelectedRange\)",
        "analytics displays only missed dates inside the selected date range",
    )
    require(
        performance_screen,
        r"\.inFilter\('action',\s*\[[\s\S]{0,180}'approved_cycle_task_rolled_over'[\s\S]{0,180}'unified_task_rolled_over'",
        "performance analytics include missed dates for both approved-cycle and unified tasks",
    )
    require(
        performance_screen,
        r"List<_TaskRecord> _recordRows\(List<_Task> tasks\)[\s\S]{0,500}for \(final missedDate in task\.missedDates\)[\s\S]{0,180}missedDate: missedDate",
        "analytics create a separate record row for every missed date",
    )
    pdf_status_detail = performance_screen.split(
        "Future<Uint8List> _buildPdfBytes", 1
    )[1].split("pw.TableRow _pdfRow", 1)[0]
    require(
        pdf_status_detail,
        r"final records = _recordRows\(tasks\)[\s\S]{0,6000}for \(final record in records\)[\s\S]{0,400}_recordDate\(record\)",
        "analytics PDF prints each missed date as its own row",
    )
    require(
        performance_screen,
        r"Widget _recordsCard\(List<_TaskSummary> summaries\)[\s\S]{0,3000}_recordsTable\(records\)",
        "analytics screen table renders expanded missed-date record rows",
    )
    require(tasks_screen, r"'تقارير الموظف: \$name'[\s\S]{0,700}'عدد التقارير المعتمدة: \$approvedCount'", "one employee card collects approved independent reports")
    official_table = tasks_screen.split("Widget _officialTableCard(", 1)[1].split(
        "List<Widget> _taskLedgerSlivers", 1
    )[0]
    if re.search(r"_officialCell\(\s*'المخرج'", official_table):
        raise AssertionError("current-task table must not display the output column")
    if re.search(r"section:\s*'المخرج'", official_table):
        raise AssertionError("current-task table must not display output values")
    require(official_table, r"_officialCell\(\s*'الوقت'[\s\S]{0,180}center: true", "current-task time header is centered")
    require(official_table, r"_officialCell\(\s*'المهمة'[\s\S]{0,180}center: true", "current-task title header is centered")
    require(official_table, r"_officialCell\(\s*'الحالة'[\s\S]{0,180}center: true", "current-task status header is centered")
    if "ساعات الدوام والاستثناء الأسبوعي" in official_table or "compactGrid(workFields)" in official_table:
        raise AssertionError("current-task screen must omit the work-hours section and table")
    if "return Card(" in official_table:
        raise AssertionError("current-task list must not be wrapped in an outer Card")
    require(offline_banner, r"'غير متصل'[\s\S]{0,800}'إعادة المحاولة'", "offline banner labels")
    require(offline_banner, r"Color\(0xFF1F2937\)", "offline banner dark label color")
    require(offline_banner, r"Color\(0xFF1D4ED8\)", "offline banner blue retry color")
    require(home_screen, r"if \(_isOffline\)[\s\S]{0,180}OfflineBanner\(onRetry: _load\)", "home displays the shared banner only while offline")
    require(tasks_screen, r"if \(_isOffline\)[\s\S]{0,200}OfflineBanner\(onRetry: \(\) => _load\(\)\)", "tasks displays the shared banner only while offline")
    require(home_screen, r"item\.key == 'reports' && _manageTasks\)[\s\S]{0,100}'/reports\?status=submitted'", "home reports module opens report review instead of the task ledger")
    require(home_screen, r"item\.key == 'reports' && !_manageTasks\)[\s\S]{0,100}'/reports/independent\?tab=history'", "employee home reports module opens the personal report history")
    require(home_screen, r"mobile_list_my_report_history[\s\S]{0,180}report_count", "employee home report metric loads the report-history count")
    require(home_screen, r"canReviewReports[\s\S]{0,200}'/reports\?status=submitted'[\s\S]{0,100}'/reports/independent\?tab=history'", "report metric routes reviewers and employees to the correct report screen")
    require(home_screen, r"bool _metricVisible\(_Metric item\)[\s\S]{0,100}AppCustomizer\.instance\.isVisible", "employee report metric remains visible under the normal dashboard visibility setting")
    require(router, r"path: '/reports/independent'[\s\S]{0,300}initialTab: state\.uri\.queryParameters\['tab'\] == 'history' \? 1 : 0", "employee report route can open directly on report history")
    independent_reports = read("apps/flutter/lib/features/reports/independent_reports_screen.dart")
    require(independent_reports, r"initialIndex: widget\.initialTab\.clamp\(0, 1\)", "employee report screen applies the requested initial tab")
    employee_report_loader = independent_reports.split("Future<void> _load()", 1)[1].split("Future<void> _loadHistory", 1)[0]
    require(employee_report_loader, r"finally\s*\{[\s\S]{0,500}unawaited\(_loadHistory\(reset: true\)\)", "employee report history loads even when today's report forms fail")
    require(independent_reports, r"if \(row\['source'\] == 'task_group'\) return _taskReportGroupCard\(row\)", "employee history renders task reports as one grouped log card")
    evaluation_metrics = performance_screen.split("Widget _evaluationMetrics(", 1)[1].split("Widget _unifiedEvaluationTile(", 1)[0]
    for icon in ("Icons.task_alt", "Icons.schedule_rounded", "Icons.replay_rounded", "Icons.description_outlined"):
        require(evaluation_metrics, re.escape(icon), f"performance summary uses metric icon {icon}")
    require(evaluation_metrics, r"label: 'المهام المكتملة من الإجمالي'", "task icon retains an accessible label")
    require(evaluation_metrics, r"label: 'مهام متأخرة'", "late-task icon retains an accessible label")
    require(evaluation_metrics, r"label: 'مرات الترحيل'", "rollover icon retains an accessible label")
    require(evaluation_metrics, r"label: 'التقارير المعتمدة من الإجمالي'", "reports icon retains an accessible label")
    if "تعذر تحديث الرئيسية" in home_screen:
        raise AssertionError("home must not show the legacy offline error card")
    if "تُعرض آخر نسخة محفوظة من المهام" in tasks_screen:
        raise AssertionError("tasks must not show the legacy cached-data banner")
    require(home_screen, r"_summary = summary;[\s\S]{0,80}_isOffline = false", "home hides offline notice only after successful refresh")
    require(tasks_screen, r"_error = null;[\s\S]{0,80}_isOffline = false", "tasks hides offline notice only after successful refresh")
    employee_reports = tasks_screen.split("List<Widget> _employeeReportSlivers(", 1)[1].split("List<TaskLedgerBucket>", 1)[0]
    require(employee_reports, r"isApprovedIndependentEmployeeReportTask", "employee report card excludes new, returned, and unapproved records")
    report_date_filter = tasks_screen.split("Widget _employeeReportDateFilter()", 1)[1].split("Future<void> _openTaskSearch", 1)[0]
    require(tasks_screen, r"DateTime _employeeReportEndDate = DateTime\.now\(\)", "report end-date filter defaults to today")
    require(report_date_filter, r"'من تاريخ'[\s\S]{0,250}'إلى تاريخ'", "report log has separate start and end date cards")
    require(tasks_screen, r"Future<void> _selectEmployeeReportDate\([\s\S]{0,700}showDatePicker", "each report date card opens a date picker")
    tab_pos = tasks_screen.index("_sectionTab(value: 'tasks'")
    date_filter_pos = tasks_screen.index("if (_view == 'report_log') _employeeReportDateFilter()", tab_pos)
    toolbar_pos = tasks_screen.index("padding: _view == 'report_log'", date_filter_pos)
    if not tab_pos < date_filter_pos < toolbar_pos:
        raise AssertionError("report date cards must appear below the view tabs and above the toolbar")
    require(tasks_screen, r"get_visible_approved_employee_report_fields[\s\S]{0,250}employeeReportFormsFromApprovedBatch", "employee card loads one approved report-fields bundle")
    require(tasks_screen, r"_view == 'report_log'[\s\S]{0,1200}Icons\.print_outlined[\s\S]{0,400}Icons\.share_outlined", "print and share actions are in the report toolbar")
    require(tasks_screen, r"bool get _employeeSelectionRequired[\s\S]{0,220}_employeeFilter\.isEmpty", "employee-scoped screens require an explicit employee selection")
    require(tasks_screen, r"_employeeReportGroups\(\) \{\s*if \(_employeeSelectionRequired\)", "report history is hidden until an employee is selected")
    if "كل الموظفين" in tasks_screen:
        raise AssertionError("task screen must not offer or label an all-employees filter")
    if "tooltip: 'إعادة تعيين الفلاتر'" in tasks_screen or "tooltip: 'تحديث المهام'" in tasks_screen:
        raise AssertionError("task-screen refresh and reset-filter toolbar actions must be removed")
    if "_resetFilters" in tasks_screen or "عرض جميع المهام" in tasks_screen:
        raise AssertionError("task screen must not expose a reset-all-filters action")
    require(tasks_screen, r"tooltip: _view == 'ledger'[\s\S]{0,350}print: true", "task and ledger tabs expose a real print action")
    require(tasks_screen, r"if \(print\)\s*\{[\s\S]{0,180}Printing\.layoutPdf", "task print action opens the native print flow")
    require(tasks_screen, r"TextField\([\s\S]{0,250}textInputAction: TextInputAction\.search[\s\S]{0,450}onSubmitted: \(query\)", "task search accepts the keyboard search action")
    require(tasks_screen, r"employeeReportTaskIdChunks\(taskIds\)", "large employee histories are sent in bounded RPC batches")
    require(employee_report_display, r"chunkSize = 50", "client batch size matches the RPC limit")
    legacy_report_migration = (ROOT / "supabase/migrations/20261209200000_include_legacy_snapshot_reports.sql").read_text()
    detail_rpc = legacy_report_migration.split("create or replace function public.get_visible_task_details", 1)[1].split("create or replace function public.get_visible_approved_employee_report_fields", 1)[0]
    require(detail_rpc, r"if coalesce\(v_task\.report_flow, ''\) = 'multi_form'\s+or v_task\.report_form_snapshot_id is not null then[\s\S]{0,500}into v_snapshots", "legacy snapshot tasks load their report snapshots")
    require(detail_rpc, r"'report_form_snapshot_id', v_task\.report_form_snapshot_id", "task details expose the snapshot ID to the approved-history RPC")
    require(legacy_report_migration, r"report_form_snapshot_id[\s\S]{0,220}jsonb_array_length[\s\S]{0,200}snapshots", "approved history RPC includes legacy snapshot report history")
    require(tasks_screen, r"_employeeReportTaskSetKeyByEmployee[\s\S]{0,400}taskSetKey", "report detail cache is keyed to the currently filtered task set")
    current_filter = tasks_screen.split("List<Map<String, dynamic>> get _filteredTasks", 1)[1].split("void _resetFilters", 1)[0]
    require(current_filter, r"_employeeNameForTask\(task\)", "current task search includes employee name")
    require(tasks_screen, r"المعروض \$approvedShownCount من \$approvedDisplayCount دورة ومهمة معتمدة", "approved tab count distinguishes visible cycle and rolled-task cards from the full filtered total")
    require(tasks_screen, r"int _approvedCyclesDisplayCount\(\)[\s\S]{0,3200}return cycleCount \+ rolledBuckets\.length", "approved tab count includes filtered cycles and grouped rolled tasks")
    require(tasks_screen, r"عدد التقارير المعتمدة: جارٍ الحساب", "report count does not temporarily show the number of tasks as the report total")
    require(tasks_screen, r"for \(final form in forms\) _employeeReportFormSection\(form\)", "employee card renders all approved reports together")
    require(tasks_screen, r"final filename = groups\.length == 1[\s\S]{0,450}Printing\.sharePdf[\s\S]{0,150}filename: filename", "employee can print and share the filtered report bundle")
    pdf_filename = tasks_screen.split("String _employeeReportsPdfFileName(", 1)[1].split("Future<void> _openEmployeeReportLogPdf", 1)[0]
    require(pdf_filename, r"_employeeName\(employeeId\)[\s\S]{0,300}\$\{safeName\.isEmpty \? 'تقارير الموظف' : safeName\}\.pdf", "employee PDF filename is Arabic and uses the displayed employee name")
    require(tasks_screen, r"'تقارير الموظفين\.pdf'", "multi-employee PDF filename is Arabic")
    pdf_builder = tasks_screen.split("Future<Uint8List> _buildApprovedEmployeeReportsPdf", 1)[1].split("String _employeeReportsPdfFileName", 1)[0]
    require(pdf_builder, r"reportTheme\.taskScreenHeader\([\s\S]{0,300}title: 'كشف تقارير الموظف'[\s\S]{0,350}titleFontSize: 14[\s\S]{0,150}showGoldRules: false[\s\S]{0,100}blueRuleAtBottom: true[\s\S]{0,250}metadata: \[\s*\['الموظف', employeeName\],\s*\['التاريخ', 'من \$startDateLabel إلى \$endDateLabel'\]", "employee report PDF uses a larger title, bottom blue rule, no gold header rules, and employee-first one-line date range")
    pdf_theme = read("apps/flutter/lib/shared/report_pdf_theme.dart")
    header_builder = pdf_theme.split("pw.Widget employeeReportsHeader", 1)[1].split("pw.Widget _metadataCell", 1)[0]
    task_header_builder = pdf_theme.split("pw.Widget taskScreenHeader", 1)[1].split("pw.Widget _metadataCell", 1)[0]
    require(pdf_theme, r"OrganizationBrandingStore\.instance\.forSession\(\)[\s\S]{0,1800}logoUrl[\s\S]{0,700}pw\.MemoryImage\(response\.bodyBytes\)", "shared PDF theme loads the current institution logo from application branding")
    require(header_builder, r"logo == null[\s\S]{0,150}pw\.Image\(logo!", "employee report header renders the institution logo dynamically")
    require(header_builder, r"settings\.reportCompanyName[\s\S]{0,400}settings\.reportEnglishCompanyName", "employee report header uses the institution names configured in the application")
    if "dounhi_pdf_letterhead.png" in pdf_theme or "letterheadBanner" in pdf_theme:
        raise AssertionError("PDF headers must be composed from live branding, not a static banner image")
    require(header_builder, r"border: pw\.TableBorder\.all\(color: officialBorder", "employee report metadata keeps the blue table border")
    require(header_builder, r"for \(final cell in cells\) metadataCell\(cell\[0\], cell\[1\]\)", "employee report metadata keeps the supplied cell order")
    require(task_header_builder, r"pw\.Directionality\([\s\S]{0,120}textDirection: pw\.TextDirection\.ltr[\s\S]{0,180}pw\.Row", "task-screen PDF header places metadata, title, organization and logo in one aligned row")
    require(task_header_builder, r"for \(final item in visibleMetadata\) metadataLine\(item\)", "task-screen PDF header includes employee/date metadata")
    require(task_header_builder, r"fontSize: titleFontSize", "task-screen PDF header supports a larger document title")
    require(task_header_builder, r"if \(showGoldRules\)[\s\S]{0,250}officialGold", "task-screen PDF header can omit gold rules for employee reports")
    require(task_header_builder, r"if \(!blueRuleAtBottom\)[\s\S]{0,120}officialNavy", "task-screen PDF header can move the blue rule from top to bottom")
    require(task_header_builder, r"if \(blueRuleAtBottom\)[\s\S]{0,180}officialNavy", "employee report PDF puts the blue rule beneath the header")
    require(task_header_builder, r"pw\.Image\(logo!, fit: pw\.BoxFit\.contain\)", "task-screen PDF header renders the live organization logo")
    require(tasks_screen, r"String formatIsoDate\(DateTime date\)[\s\S]{0,350}date.month\.toString\(\)\.padLeft\(2, '0'\)[\s\S]{0,150}date.day\.toString\(\)\.padLeft\(2, '0'\)", "employee report dates use the yyyy-MM-dd format")
    require(tasks_screen, r"final startDateLabel = _employeeReportStartDate == null[\s\S]{0,200}final endDateLabel = formatIsoDate\(_employeeReportEndDate\)[\s\S]{0,250}startDateLabel: startDateLabel,[\s\S]{0,100}endDateLabel: endDateLabel", "employee report PDF uses the selected start and end filters separately")
    require(pdf_builder, r"final widgets = <pw\.Widget>\[\s*sectionTitle\(form\.title\)", "each report card title is only the task title")
    require(pdf_builder, r"pw\.Widget answer\(String label, dynamic value\)[\s\S]{0,1300}pw\.TextSpan\([\s\S]{0,250}reportPdfSafeText\(label\)[\s\S]{0,700}formatEmployeeReportValue\(value\)", "all scalar report fields show their field label and value on one line")
    require(pdf_builder, r"pw\.Widget sectionTitle\([\s\S]{0,700}#EAF3FA[\s\S]{0,600}fontSize: 9\.5", "PDF report titles use a compact light background and readable 9.5-point text")
    if re.search(r"pw\.Widget fieldLabel\(String label\)", pdf_builder):
        raise AssertionError("tabular report PDF must not render the field name above its table")
    require(pdf_builder, r"if \(type == 'table'\)[\s\S]{0,2500}pw\.Table\(", "tabular report fields keep the structured table while hiding its field name")
    task_detail_pdf = read("apps/flutter/lib/features/tasks/task_detail_screen.dart").split("Future<void> _shareSnapshotPdf", 1)[1].split("String _", 1)[0]
    require(task_detail_pdf, r"reportTheme\.taskScreenHeader\([\s\S]{0,250}title: 'كشف تقارير الموظف'", "task-detail PDF uses the same header as the task screen")
    require(task_detail_pdf, r"reportTitleForDisplay = taskTitle\.isNotEmpty[\s\S]{0,200}reportHeading", "task-detail PDF prefers the task title over the report form name")
    require(task_detail_pdf, r"showLabel: false", "task-detail PDF hides only the table field name")
    require(tasks_screen, r"\.timeout\(const Duration\(seconds: 25\)\)", "employee report bundle fetch has a bounded timeout")
    require(employee_reports, r"SliverChildListDelegate", "employee reports are one group per employee")
    if re.search(r"_openLedgerDetails|_taskTitlePreview|_employeeReportTaskDetails|ExpansionTile", employee_reports):
        raise AssertionError("employee report card must show report fields without task details or task rows")
    require(tasks_screen, r"if \(_view == 'ledger'\)\s*\{\s*return (?:_applyA4Mode\()?CustomScrollView", "ledger uses a sliver scroll view with optional A4 wrapping")
    require(tasks_screen, r"Widget _applyA4Mode\(Widget content\)\s*\{\s*if \(!_a4Mode\) return content;", "A4 mode applies independently of the active task tab")
    require(tasks_screen, r"if \(_view == 'report_log'\)\s*\{\s*return _applyA4Mode\(CustomScrollView", "report log is wrapped in the same A4 page")
    require(tasks_screen, r"return _applyA4Mode\(ListView\(", "current and approved task views use the same A4 page")
    require(tasks_screen, r"final fitScale = \(constraints\.maxWidth / _a4PageWidth\)\s*\.clamp\(\.2, 1\.0\)", "minimum A4 zoom on the task screen fills the available phone width")
    require(performance_screen, r"final fitScale = \(constraints\.maxWidth / pageWidth\)\s*\.clamp\(\.2, 1\.0\)", "minimum A4 zoom on task-status analytics fills the available phone width")
    for label, viewer, controller in (
        (
            "task screen",
            tasks_screen.split("Widget _applyA4Mode", 1)[1].split("Widget _sectionTab", 1)[0],
            "_a4TransformationController",
        ),
        (
            "task status analytics",
            performance_screen.split("class _EmployeeTaskStatusScreenState", 1)[1],
            "_zoomController",
        ),
    ):
        viewer = viewer.split("return GestureDetector(", 1)[1]
        require(viewer, r"onDoubleTap: reset(?:View|Zoom)", f"{label} supports double-tap fit reset")
        require(viewer, r"boundaryMargin: EdgeInsets\.zero", f"{label} prevents panning into blank outside-page space")
        require(viewer, rf"{re.escape(controller)}\.value\.getMaxScaleOnAxis\(\) <=\s*fitScale \+ \.02[\s\S]{{0,100}}reset(?:View|Zoom)\(\)", f"{label} snaps back to fit scale when zooming out")
    require(tasks_screen, r"if \(_a4Mode && _a4IsZoomed\)[\s\S]{0,180}_a4InitialScaleSet = false", "A4 toolbar resets a zoomed task page before exiting A4 mode")
    require(tasks_screen, r"\.\.\._employeeReportSlivers\(displayedReportGroups\)", "employee reports are integrated into the main scroll view in bounded display batches")
    employee_card = tasks_screen.split("Widget _employeeReportCard(", 1)[1].split("List<TaskLedgerBucket>", 1)[0]
    require(employee_card, r"_employeeReportDetailsContent\(employeeId, tasks\)", "employee report details are permanently visible beneath the count card")
    if "_expandedEmployeeReportCards" in tasks_screen or "expand_more" in employee_card or "onTap:" in employee_card:
        raise AssertionError("employee report count cards must remain static and expanded")
    if "ListView.builder" in employee_card or "shrinkWrap: true" in employee_card:
        raise AssertionError("employee report cards must not nest a shrink-wrapped scroll view")
    if re.search(r"for \(final task in tasks\) _employeeReportTaskDetails\(task\)", tasks_screen):
        raise AssertionError("employee report rows must not be recreated as task rows")
    if re.search(r"تقرير واحد لكل المهام|reportMode': 'general'", tasks_screen):
        raise AssertionError("task screen must not offer new unified report creation")
    if re.search(r"_openConsolidatedReportCreator|إنشاء تقرير موحد للمهام", admin_screen):
        raise AssertionError("task management must not offer new unified report creation")
    require(table_editor, r"widget\.initialEmployeeUserId != null[\s\S]*?matches\.first\.name", "task creation preselects employee from originating task screen")
    require(tasks_screen, r"bool _isUnifiedGroupReportTask\([\s\S]{0,300}تقرير واحد موحد يغطي جميع مهام الجدول للموظف", "unified group report identification")
    if "العودة إلى المهام المعتمدة" in table_screen or "label: const Text('إدارة المهام')" in table_screen:
        raise AssertionError("the unified task creation screen must not show the removed navigation buttons")
    require(home_screen, r"_Module\(\s*'taskManagement',\s*'إدارة المهام'[\s\S]{0,180}'/admin/tasks'", "task management entry is on the home screen")
    require(home_screen, r"case 'taskManagement':\s*return _manageTasks", "home task management entry requires task-management permission")
    require(home_screen, r"if \(item\.key == 'taskManagement'\) return '/admin/tasks\?status=all'", "home task management entry opens the task list")
    require(app_shell, r"_ShellTab\(\s*'/admin/unified-tasks',\s*'إنشاء المهام'", "bottom navigation names the task creation screen")
    require(admin_screen, r"List<Map<String, dynamic>> get _visibleTasks => _tasks\.where", "single task list includes general and unified tasks")
    require(admin_screen, r"List<Map<String, dynamic>> get _managedTasks => _tasks", "task summary consumes server-filtered task records directly")
    require(admin_screen, r"_consolidatedTaskIds\.contains\(_s\(task\['id'\]\)\)", "task editor recognizes linked unified collection members")
    require(admin_screen, r"bool _isConsolidatedReportTask\(Map<String, dynamic> task\)", "consolidated report task identification")
    require(admin_screen, r"if \(_isConsolidatedReportTask\(task\)\) return false", "group report is not routed through unified table delete RPC")
    require(admin_screen, r"'report_task_id'", "report-task IDs are distinguished from source task IDs")
    require(admin_screen, r"ستبقى المهام الأصلية للمجموعة كما هي", "deleting a group report explicitly preserves source tasks")
    require(detail_screen, r"_usesSnapshotReports && _forms\.isEmpty[\s\S]{0,500}إعادة إرفاق النموذج قبل الإرسال", "required snapshot task cannot submit without its attached form")
    require(detail_screen, r"title: 'نموذج التقرير'[\s\S]{0,300}نموذج التقرير المختار غير متاح", "employee sees an explicit missing selected report form state")
    require(detail_screen, r"taskHasSnapshotReport\(\s*_task!,\s*hasSnapshotRows: snapshots\.isNotEmpty,?\s*\)", "task details render attached snapshots even when report_flow is legacy")
    require(task_report_workflow_migration, r"v_template\.title,0,coalesce\(p_report_required", "new snapshots persist the selected report template name")
    require(task_report_workflow_migration, r"'title', coalesce\(s\.title, t\.title\)[\s\S]{0,250}left join public\.report_form_templates t", "older snapshots resolve the selected report name without rewriting task rows")
    require(admin_screen, r"title: 'المهام',[\s\S]{0,100}إنشاء ومتابعة جميع المهام وتقاريرها من مكان واحد", "task management uses one unified page title")
    require(router, r"path: '/admin/tasks',[\s\S]{0,500}initialTaskFilter: state\.uri\.queryParameters\['status'\] \?\? 'all'", "canonical task route includes every status and type")
    require(router, r"path: '/admin/task-management',[\s\S]{0,250}redirect:[\s\S]{0,250}Uri\(path: '/admin/tasks'", "legacy management route redirects to canonical task page")
    require(router, r"path: '/admin/unified-task-management',[\s\S]{0,180}redirect:[\s\S]{0,100}'/admin/tasks\?status=all'", "unified management route redirects to the same task page")

    require(tasks_screen, r"List<Map<String, dynamic>> _visibleTaskRows[\s\S]{0,400}!_isUnifiedGroupReportTask\(task\)", "unified report task records are excluded from task screen data")
    require(tasks_screen, r"\.where\(\(row\) => !_isUnifiedGroupReportTask\(row\)\)[\s\S]{0,200}_approvedCycles = rows;", "approved task cycles exclude report records without deleting source cycles")
    require(tasks_screen, r"if \(_isUnifiedGroupReportTask\(task\)\) return false", "cached unified report records are filtered from all task tabs")
    require(tasks_screen, r"if \(_isUnifiedGroupReportTask\(cycle\)\) return false", "unified report cycles are filtered from approved tasks")
    if re.search(r"['\"]التقرير الموحد['\"]|_unifiedReportCard|يغطي \$coveredTaskCount|_consolidatedReportByTask|consolidated_report_task_id", tasks_screen):
        raise AssertionError("unified report labels, cards, and link data must not appear in TasksScreen")
    if re.search(r"report_task_id[\s\S]{0,180}\.(delete|update)\(", tasks_screen):
        raise AssertionError("hiding unified reports must not mutate or delete their stored records")
    require(group_report_migration, r"(?i)insert into public\.task_report_collections", "unified report history and source-task links remain stored")
    require(employee_report_migration, r"create or replace function public\.get_visible_approved_employee_report_fields", "approved report-only batch RPC")
    require(employee_report_migration, r"public\.get_visible_task_details\(v_task_id\)", "batch RPC reuses per-task authorization")
    require(employee_report_migration, r"report_row\.value ->> 'status' = 'approved'", "batch RPC returns approved reports only")
    require(employee_report_migration, r"c\.report_task_id = v_task_id", "batch RPC excludes linked unified report tasks")
    if re.search(r"'task_title'|'task_description'|'due_at'", employee_report_migration):
        raise AssertionError("report-only RPC must not return task titles or task dates")

    # The migrated task screens may retain compatibility reads for duplicate
    # detection, but must not directly mutate the tasks source table.
    for relative in (
        "apps/flutter/lib/features/home/unified_task_table_screen.dart",
        "apps/flutter/lib/features/tasks/task_detail_screen.dart",
    ):
        source = read(relative)
        if re.search(r"\.from\(['\"]tasks['\"]\)[\s\S]{0,240}\.(insert|update|upsert|delete)\(", source):
            raise AssertionError(f"direct tasks mutation remains in {relative}")

    print("task unification contract checks: PASS")


if __name__ == "__main__":
    main()
