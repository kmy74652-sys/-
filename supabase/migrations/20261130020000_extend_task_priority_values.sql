begin;

-- Keep legacy values (important/critical) for existing rows, while allowing
-- the canonical values emitted by the Flutter client (low/high).
alter type public.task_priority add value if not exists 'low';
alter type public.task_priority add value if not exists 'high';

commit;
