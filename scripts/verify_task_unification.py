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
    admin_screen = read("apps/flutter/lib/features/admin/task_management_screen.dart")
    tasks_screen = read("apps/flutter/lib/features/tasks/tasks_screen.dart")
    router = read("apps/flutter/lib/core/router.dart")

    require(detail_migration, r"create or replace function public\.get_visible_task_details", "detail RPC")
    for key in ("'task'", "'fields'", "'steps'", "'snapshots'", "'reports'", "'drafts'"):
        require(detail_migration, re.escape(key), f"detail payload key {key}")
    require(list_migration, r"create or replace function public\.list_visible_tasks", "list RPC")
    require(list_expansion, r"branch_id uuid", "list branch contract")
    require(delete_migration, r"create or replace function public\.admin_delete_unified_task", "unified delete RPC")
    require(delete_migration, r"public\.admin_delete_task\(", "legacy delete delegation")

    require(detail_screen, r"rpc\(\s*['\"]get_visible_task_details['\"]", "details RPC caller")
    require(table_screen, r"rpc\(['\"]list_visible_tasks['\"]", "list RPC caller")
    require(table_screen, r"rpc\(['\"]create_task_with_report_form['\"]", "create RPC caller")
    require(table_screen, r"rpc\(['\"]create_unified_table_group_report['\"]", "unified group report RPC caller")
    require(table_screen, r"'p_source_task_ids': sourceTaskIds", "unified report source task links")
    require(table_screen, r"memberTaskIds\.length != draft\.rows\.length", "complete group task collection")
    require(table_screen, r"final reportRequired = draft\.reportMode == 'general'\s*\?\s*false", "disable individual reports for unified mode")
    require(group_report_migration, r"(?i)create or replace function public\.create_unified_table_group_report", "unified group report RPC")
    require(group_report_migration, r"(?i)insert into public\.task_report_collections", "unified report collection links")
    require(group_report_migration, r"report_required=false", "disable per-task reports in a unified group")
    require(table_editor, r"إنشاء تقرير واحد لعدة مهام", "unified report card in task creation")
    require(table_editor, r"قالب التقرير الموحد من مصمم التقارير", "designer template picker in task creation")
    require(table_editor, r"قالب مستقل لكل مهمة:", "individual designer template is clearly labeled per task")
    require(table_editor, r"تقرير موحّد واحد لكل مهام الموظف", "unified group report mode is clearly labeled")
    require(table_screen, r"'p_report_template_id': draft\.reportTemplateId", "selected designer template passed to unified report")
    require(table_screen, r"report_form_snapshot_immutable[\s\S]{0,400}تقرير موحّد واحد لكل مهام الموظف", "immutable per-task report error guides user to unified mode")
    require(table_screen, r"if \(!addingRows && draft\.reportMode != 'general'\)\s*\{\s*await _updateTaskReportConfiguration", "unified mode bypasses per-task report replacement")
    require(table_screen, r"final userId = draft\.employeeUserId\.isNotEmpty[\s\S]{0,500}_createUnifiedGroupReport", "unified report on the selected-task save path")
    require(group_report_template_migration, r"p_report_template_id uuid", "unified report template contract")
    require(group_report_template_migration, r"IF p_report_template_id IS NOT NULL[\s\S]{0,700}p_report_template_id", "create unified report from designer template")
    require(table_screen, r"rpc\(['\"]admin_update_unified_task['\"]", "unified update RPC caller")
    require(table_screen, r"rpc\(['\"]admin_update_unified_task_report['\"]", "report update RPC caller")
    require(admin_screen, r"admin_delete_unified_task", "unified admin delete caller")
    require(admin_screen, r"admin_delete_task", "legacy admin delete caller")
    require(admin_screen, r"admin_update_task", "legacy admin update caller")
    require(tasks_screen, r"path: '/admin/unified-tasks',[\s\S]{0,150}if \(action == 'consolidated'\) 'reportMode': 'general'", "consolidated task action opens creation with unified report selected")
    require(router, r"initialReportMode:[\s\S]{0,120}'general'[\s\S]{0,80}'auto'", "route passes initial unified report mode")
    require(table_editor, r"widget\.initialReportMode == 'general'[\s\S]{0,50}_reportMode = 'general'", "creation form preselects unified report mode")
    require(admin_screen, r"Future<void> _openConsolidatedReportCreator\(\)[\s\S]{0,500}'reportMode': 'general'[\s\S]{0,250}path: '/admin/unified-tasks'", "management shortcut opens task creation instead of task management")
    require(table_editor, r"widget\.initialEmployeeUserId != null[\s\S]*?matches\.first\.name", "task creation preselects employee from originating task screen")
    require(tasks_screen, r"bool _isUnifiedGroupReportTask\([\s\S]{0,300}تقرير واحد موحد يغطي جميع مهام الجدول للموظف", "unified group report identification")
    require(tasks_screen, r"isUnifiedReport \? 'التقرير الموحد'", "ledger labels unified report distinctly")
    require(tasks_screen, r"يغطي \$coveredTaskCount مهمة · حالة التقرير:", "ledger shows unified report coverage and status")
    require(tasks_screen, r"final reportSummary = unifiedReportIds\.isEmpty[\s\S]{0,300}التقرير الموحد:", "task table describes linked group report instead of daily report")
    require(table_screen, r"context\.push\('/admin/tasks\?status=all'\)", "task management button opens the unified task list")
    require(admin_screen, r"List<Map<String, dynamic>> get _visibleTasks => _tasks\.where", "single task list includes general and unified tasks")
    require(admin_screen, r"List<Map<String, dynamic>> get _managedTasks => _tasks", "single task summary includes every task")
    require(admin_screen, r"_consolidatedTaskIds\.contains\(_s\(task\['id'\]\)\)", "task editor recognizes linked unified collection members")
    require(admin_screen, r"bool _isConsolidatedReportTask\(Map<String, dynamic> task\)", "consolidated report task identification")
    require(admin_screen, r"if \(_isConsolidatedReportTask\(task\)\) return false", "group report is not routed through unified table delete RPC")
    require(admin_screen, r"'report_task_id'", "report-task IDs are distinguished from source task IDs")
    require(admin_screen, r"ستبقى المهام الأصلية للمجموعة كما هي", "deleting a group report explicitly preserves source tasks")
    require(detail_screen, r"report_flow'\] == 'multi_form' && _forms\.isEmpty[\s\S]{0,500}إعادة إرفاق النموذج قبل الإرسال", "required multi-form task cannot submit without its snapshot")
    require(detail_screen, r"title: 'التقرير الموحد'[\s\S]{0,300}نموذج التقرير غير متاح", "employee sees an explicit missing unified report form state")
    require(admin_screen, r"title: 'المهام',[\s\S]{0,100}إنشاء ومتابعة جميع المهام وتقاريرها من مكان واحد", "task management uses one unified page title")
    require(router, r"path: '/admin/tasks',[\s\S]{0,500}initialTaskFilter: state\.uri\.queryParameters\['status'\] \?\? 'all'", "canonical task route includes every status and type")
    require(router, r"path: '/admin/task-management',[\s\S]{0,250}redirect:[\s\S]{0,250}Uri\(path: '/admin/tasks'", "legacy management route redirects to canonical task page")
    require(router, r"path: '/admin/unified-task-management',[\s\S]{0,180}redirect:[\s\S]{0,100}'/admin/tasks\?status=all'", "unified management route redirects to the same task page")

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
