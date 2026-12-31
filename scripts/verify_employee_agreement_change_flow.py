#!/usr/bin/env python3
"""Static contract checks for employee-approved agreement change requests."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


def require(text: str, pattern: str, label: str) -> None:
    if not re.search(pattern, text, re.MULTILINE | re.IGNORECASE):
        raise AssertionError(f"missing {label}: {pattern}")


def main() -> None:
    screen = read("apps/flutter/lib/features/agreements/agreements_screen.dart")
    migration = read(
        "supabase/migrations/20261231215000_employee_agreement_change_requests.sql"
    )
    base_migration = read("supabase/migrations/063_employee_work_agreements.sql")

    for rpc in (
        "create_employee_agreement",
        "update_employee_agreement_draft",
        "archive_unaccepted_employee_agreement",
        "cancel_employee_agreement_approval",
        "request_employee_agreement_change",
        "respond_employee_agreement_change_request",
        "cancel_employee_agreement_change_request",
    ):
        require(screen, rf"'{rpc}'", f"Flutter RPC call {rpc}")
        sql_source = base_migration if rpc == "create_employee_agreement" else migration
        require(sql_source, rf"function public\.{rpc}\s*\(", f"migration RPC {rpc}")

    require(screen, r"TabController\(length:\s*2", "two-tab agreement controller")
    require(screen, r"TabBarView\([\s\S]{0,500}children:\s*\[", "separate form and saved-agreement tabs")
    require(screen, r"_tabs\.animateTo\(1\)", "route to saved agreements after save")
    require(screen, r"_changeRequestCard\(request, own:\s*own", "employee change-request card")
    require(screen, r"_respondToAgreementChange\(request, 'approved'\)", "employee approval action")
    require(screen, r"_respondToAgreementChange\(request, 'rejected'\)", "employee rejection action")
    require(screen, r"_cancelAgreementChange\(request\)", "request-owner cancellation action")
    require(screen, r"amendment \? null : signatureBytes\(employeeSignature\)", "no reuse of prior employee signature for amendment")

    require(migration, r"request_type text not null check\s*\(request_type in \('amendment','revocation','deletion'\)\)", "limited change request types")
    require(migration, r"status text not null default 'pending_employee' check\s*\(status in \('pending_employee','approved','rejected','cancelled'\)\)", "change request state machine")
    require(migration, r"unique index if not exists employee_agreement_one_pending_change_idx", "single pending request per agreement")
    require(migration, r"for update", "row locking for serialized transitions")
    require(migration, r"employee_agreement_can\(organization_id, 'employee_agreements.manage'", "manager read access for requests")
    require(migration, r"m\.user_id = auth\.uid\(\)[\s\S]{0,180}m\.is_active", "employee membership-scoped access")
    require(migration, r"v_a\.status <> 'accepted'", "accepted-state precondition for change request")
    require(migration, r"v_a\.current_version_id <> v_r\.base_version_id", "stale-version protection")
    require(migration, r"'soft_archive',true", "audited archive rather than physical deletion")
    require(migration, r"grant execute on function public\.respond_employee_agreement_change_request", "authenticated response RPC permission")
    if re.search(r"delete\s+from\s+public\.employee_agreements", migration, re.IGNORECASE):
        raise AssertionError("agreement change flow must never physically delete an agreement")

    print("Employee agreement change-flow contracts passed.")


if __name__ == "__main__":
    main()
