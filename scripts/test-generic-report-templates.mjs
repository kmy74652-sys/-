import assert from 'node:assert/strict';
import fs from 'node:fs';

const migration = fs.readFileSync(
  'supabase/migrations/20261226134200_generic_report_templates_preserve_history.sql',
  'utf8',
);
const designer = fs.readFileSync(
  'apps/flutter/lib/features/admin/report_designer_screen.dart',
  'utf8',
);

assert.match(migration, /alter column role_code drop not null/i);
assert.match(migration, /update public\.report_form_templates set role_code = null/i);
assert.doesNotMatch(migration, /employee_report_role_assignment_invalid|report_template_role_mismatch|report_template_role_immutable/);
assert.match(migration, /join public\.employee_dynamic_reports assigned[\s\S]*assigned\.employee_user_id=v_user/);
assert.match(migration, /set is_active = false[\s\S]*where id = p_template_id and organization_id = p_organization_id/i);
assert.doesNotMatch(migration, /delete\s+from\s+public\.(report_form_templates|report_form_versions|report_form_version_fields|employee_dynamic_reports|report_submissions|task_report_form_snapshots)/i);
assert.doesNotMatch(designer, /تصفية حسب الدور|الدور الوظيفي|employee_report_role_assignment_invalid|filterReportTemplatesByRole/);
assert.match(designer, /'p_role_code': null/);
assert.match(designer, /الإبقاء على التقارير المرسلة وسجلاتها/);

console.log(JSON.stringify({
  ok: true,
  checks: 9,
  roleAgnosticTemplates: true,
  explicitEmployeeAssignment: true,
  historicalReportsPreserved: true,
}));
