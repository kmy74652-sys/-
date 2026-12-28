#!/usr/bin/env python3
"""Contract checks for per-employee, UI-only screen availability settings."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def require(text: str, pattern: str, label: str) -> None:
    if not re.search(pattern, text, re.MULTILINE):
        raise AssertionError(f"missing {label}: {pattern}")


def main() -> None:
    service = read("apps/flutter/lib/shared/employee_screen_access.dart")
    settings = read("apps/flutter/lib/features/settings/settings_screen.dart")
    router = read("apps/flutter/lib/core/router.dart")
    shell = read("apps/flutter/lib/shared/app_shell.dart")
    home = read("apps/flutter/lib/features/home/home_screen.dart")
    tasks = read("apps/flutter/lib/features/tasks/tasks_screen.dart")
    migration = read(
        "supabase/migrations/20261228130500_employee_screen_access_settings.sql"
    )

    keys = {
        "screen.tasks",
        "tasks.current",
        "tasks.ledger",
        "tasks.report_log",
        "tasks.approved_cycles",
        "tasks.details",
        "screen.task_management",
        "screen.task_creation",
        "screen.reports",
        "screen.independent_reports",
        "screen.performance",
        "screen.report_designer",
        "screen.attachments",
        "screen.campaign_calculator",
        "screen.agreements",
        "screen.administration",
    }
    for key in keys:
        require(service, re.escape(f"'{key}'"), f"Flutter access key {key}")
        require(migration, re.escape(f"'{key}'"), f"database access key {key}")

    require(migration, r"create table if not exists public\.employee_screen_access", "employee-scoped policy table")
    require(migration, r"alter table public\.employee_screen_access enable row level security", "RLS on policy storage")
    require(migration, r"create or replace function public\.get_employee_screen_access", "read RPC")
    require(migration, r"create or replace function public\.set_employee_screen_access", "management write RPC")
    require(migration, r"has_org_permission\(p_organization_id, 'employees\.manage'", "server-side management authorization")
    require(migration, r"m\.id = p_membership_id[\s\S]{0,160}m\.organization_id = p_organization_id", "organization-scoped membership validation")
    for forbidden_write in (r"insert\s+into\s+public\.tasks", r"update\s+public\.tasks", r"delete\s+from\s+public\.tasks", r"insert\s+into\s+public\.role_assignments", r"delete\s+from\s+public\.role_assignments"):
        if re.search(forbidden_write, migration, re.IGNORECASE):
            raise AssertionError(f"screen access migration must not change data permissions: {forbidden_write}")

    for key in (
        "tasks",
        "taskDetails",
        "taskManagement",
        "taskCreation",
        "reports",
        "independentReports",
        "performance",
        "reportDesigner",
        "attachments",
        "campaignCalculator",
        "agreements",
        "administration",
    ):
        require(router, rf"EmployeeScreenAccessKeys\.{key}", f"route gate for {key}")
    require(settings, r"صلاحيات الشاشات للموظفين", "settings entry point")
    require(settings, r"لهذا الموظف فقط[\s\S]{0,200}لا يغيّر صلاحيات البيانات أو الإجراءات", "UI-only explanation")
    require(settings, r"saveEmployee\(", "per-employee settings save")
    require(shell, r"EmployeeScreenAccessKeys\.tasks", "conditional task navigation tab")
    require(shell, r"EmployeeScreenAccessKeys\.taskCreation", "conditional task-creation navigation tab")
    require(shell, r"hasExplicitSetting\(\s*EmployeeScreenAccessKeys\.taskCreation", "screen-only override for task-creation navigation")
    require(shell, r"addListener\(_onScreenAccessChanged\)", "navigation refreshes when screen settings change")
    require(service, r"bool hasExplicitSetting\(String key\)", "explicit employee screen setting detection")
    require(home, r"EmployeeScreenAccessKeys\.tasks", "home cards respect task screen availability")
    require(
        home,
        r"_Module\(\s*'agreements',\s*'اتفاقيات الموظفين'[\s\S]{0,260}'/agreement',\s*\)",
        "well-labeled agreement card is present on the home screen",
    )
    require(
        home,
        r"'agreements'\s*=>\s*EmployeeScreenAccessKeys\.agreements",
        "agreement card follows employee screen availability",
    )
    if re.search(r"'/hr'|EmployeeScreenAccessKeys\.hr|'hr',\s*'الموارد البشرية'", home):
        raise AssertionError("HR screen card must be removed from home")
    if re.search(r"/hr|HrScreen|features/hr/hr_screen\.dart", router):
        raise AssertionError("HR screen route must be removed from Flutter router")
    agreements = read("apps/flutter/lib/features/agreements/agreements_screen.dart")
    if re.search(r"/hr|فتح الموارد البشرية|الموارد البشرية", agreements):
        raise AssertionError("Agreement screen must not link to removed HR feature")
    require(home, r"loadFromProfile\(\s*profile,\s*force: true", "home reloads latest employee screen settings")
    require(
        home,
        r"hasExplicitSetting\(accessKey\)[\s\S]{0,100}!_allowed\(item\.key\)",
        "explicit employee screen toggle can control module visibility while role permissions remain separate",
    )
    require(tasks, r"canOpenTaskSection\(view\)", "task section selection guard")
    require(
        tasks,
        r"bool _canShowEmployeeTaskSection\(String view\)[\s\S]{0,300}"
        r"canOpenTaskSection\(view\)[\s\S]{0,150}"
        r"\(_canFilterEmployees \|\| access\.hasExplicitSetting\(accessKey\)\)",
        "explicit section access is separate from cross-employee data permission",
    )
    require(
        tasks,
        r"if \(_canShowEmployeeTaskSection\('report_log'\)\)",
        "report log tab honors explicit employee screen availability",
    )
    require(
        tasks,
        r"if \(_canShowEmployeeTaskSection\('approved_cycles'\)\)",
        "approved tasks tab honors explicit employee screen availability",
    )

    print("Employee screen access contracts passed.")


if __name__ == "__main__":
    main()
