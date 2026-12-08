import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

type DeletionRun = {
  id: string;
  requested_by: string;
  task_ids: string[] | null;
  affected_task_ids: string[] | null;
};

type CleanupJob = {
  id: string;
  bucket_id: string;
  object_path: string;
  attempt_count: number;
};

const allowedBuckets = new Set(["task-attachments", "organization-branding"]);
const headers = {
  "Content-Type": "application/json",
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers });
}

function requiredEnv(name: string): string {
  const value = Deno.env.get(name)?.trim();
  if (!value) throw new Error(`missing_secret:${name}`);
  return value;
}

function isUuid(value: unknown): value is string {
  return typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

function retryAt(attemptCount: number): string {
  const seconds = Math.min(6 * 60 * 60, 30 * 2 ** Math.min(attemptCount, 10));
  return new Date(Date.now() + seconds * 1000).toISOString();
}

function validObjectPath(path: string): boolean {
  return path.length > 0 && !path.startsWith("/") &&
    !path.split("/").some((part) => part === ".." || part === "");
}

async function objectExists(
  admin: ReturnType<typeof createClient>,
  bucket: string,
  path: string,
): Promise<boolean> {
  const slash = path.lastIndexOf("/");
  const directory = slash < 0 ? "" : path.slice(0, slash);
  const name = slash < 0 ? path : path.slice(slash + 1);
  const { data, error } = await admin.storage.from(bucket).list(directory, {
    search: name,
    limit: 100,
  });
  if (error) throw new Error(`storage_object_check_failed:${error.message}`);
  return (data ?? []).some((entry) => entry.name === name);
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers });
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  try {
    const authorization = request.headers.get("Authorization") ?? "";
    const token = authorization.match(/^Bearer\s+(.+)$/i)?.[1];
    if (!token) return json({ error: "not_authenticated" }, 401);

    const payload = await request.json().catch(() => null) as { runId?: unknown } | null;
    if (!payload || !isUuid(payload.runId)) {
      return json({ error: "invalid_deletion_run" }, 400);
    }

    const url = requiredEnv("SUPABASE_URL");
    const anonKey = requiredEnv("SUPABASE_ANON_KEY");
    const serviceKey = requiredEnv("SUPABASE_SERVICE_ROLE_KEY");
    const userClient = createClient(url, anonKey, {
      auth: { autoRefreshToken: false, persistSession: false },
      global: { headers: { Authorization: `Bearer ${token}` } },
    });
    const { data: userData, error: authError } = await userClient.auth.getUser(token);
    if (authError || !userData.user) return json({ error: "not_authenticated" }, 401);

    const admin = createClient(url, serviceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const { data: run, error: runError } = await admin
      .from("permanent_deletion_runs")
      .select("id,requested_by,task_ids,affected_task_ids")
      .eq("id", payload.runId)
      .eq("requested_by", userData.user.id)
      .maybeSingle();
    if (runError) throw new Error(`deletion_run_lookup_failed:${runError.message}`);
    if (!run) return json({ error: "deletion_run_not_found" }, 404);

    let removedObjects = 0;
    let failedObjects = 0;
    let processedObjects = 0;
    const maxObjectsPerInvocation = 500;

    // Re-query from the first page because successfully handled rows disappear
    // and failed rows move to a future retry time. This avoids skipping jobs.
    while (processedObjects < maxObjectsPerInvocation) {
      const { data: jobs, error: jobsError } = await admin
        .from("storage_cleanup_jobs")
        .select("id,bucket_id,object_path,attempt_count")
        .eq("run_id", run.id)
        .lte("next_attempt_at", new Date().toISOString())
        .order("created_at", { ascending: true })
        .limit(100);
      if (jobsError) throw new Error(`storage_job_lookup_failed:${jobsError.message}`);
      if (!jobs?.length) break;

      for (const job of jobs as CleanupJob[]) {
        if (processedObjects >= maxObjectsPerInvocation) break;
        processedObjects++;
        if (!allowedBuckets.has(job.bucket_id) || !validObjectPath(job.object_path)) {
          const attempt = job.attempt_count + 1;
          const { error } = await admin.from("storage_cleanup_jobs").update({
            attempt_count: attempt,
            last_error: "invalid_storage_reference",
            next_attempt_at: retryAt(attempt),
          }).eq("id", job.id).eq("run_id", run.id);
          if (error) throw new Error(`storage_job_update_failed:${error.message}`);
          failedObjects++;
          continue;
        }

        const { data: claimed, error: claimError } = await admin.rpc(
          "claim_permanent_storage_cleanup",
          {
            p_run_id: run.id,
            p_bucket_id: job.bucket_id,
            p_object_path: job.object_path,
          },
        );
        if (claimError) {
          const attempt = job.attempt_count + 1;
          const { error: updateError } = await admin.from("storage_cleanup_jobs").update({
            attempt_count: attempt,
            last_error: `storage_path_claim_failed:${claimError.message}`.slice(0, 1000),
            next_attempt_at: retryAt(attempt),
          }).eq("id", job.id).eq("run_id", run.id);
          if (updateError) throw new Error(`storage_job_update_failed:${updateError.message}`);
          failedObjects++;
          continue;
        }
        if (claimed === false) {
          // A remaining database reference proves that this exact path is still
          // owned by another live record; retain the object and clear this job.
          const { error: clearError } = await admin
            .from("storage_cleanup_jobs")
            .delete()
            .eq("id", job.id)
            .eq("run_id", run.id);
          if (clearError) throw new Error(`storage_job_reference_cleanup_failed:${clearError.message}`);
          continue;
        }
        if (claimed !== true) {
          throw new Error("storage_path_claim_invalid_result");
        }

        const { error: removeError } = await admin.storage
          .from(job.bucket_id)
          .remove([job.object_path]);
        if (removeError) {
          // A retry after a successful Storage delete but failed outbox update
          // must be idempotent. Confirm absence via Storage API, never storage.objects.
          let alreadyAbsent = false;
          try {
            alreadyAbsent = !(await objectExists(admin, job.bucket_id, job.object_path));
          } catch (checkError) {
            const attempt = job.attempt_count + 1;
            const { error: updateError } = await admin.from("storage_cleanup_jobs").update({
              attempt_count: attempt,
              last_error: String(checkError).slice(0, 1000),
              next_attempt_at: retryAt(attempt),
            }).eq("id", job.id).eq("run_id", run.id);
            if (updateError) throw new Error(`storage_job_update_failed:${updateError.message}`);
            failedObjects++;
            continue;
          }
          if (!alreadyAbsent) {
            const attempt = job.attempt_count + 1;
            const { error: updateError } = await admin.from("storage_cleanup_jobs").update({
              attempt_count: attempt,
              last_error: removeError.message.slice(0, 1000),
              next_attempt_at: retryAt(attempt),
            }).eq("id", job.id).eq("run_id", run.id);
            if (updateError) throw new Error(`storage_job_update_failed:${updateError.message}`);
            failedObjects++;
            continue;
          }
        }

        const { error: deleteError } = await admin
          .from("storage_cleanup_jobs")
          .delete()
          .eq("id", job.id)
          .eq("run_id", run.id);
        if (deleteError) throw new Error(`storage_job_complete_failed:${deleteError.message}`);
        removedObjects++;
      }
    }

    const { count: pendingObjects, error: pendingError } = await admin
      .from("storage_cleanup_jobs")
      .select("id", { count: "exact", head: true })
      .eq("run_id", run.id);
    if (pendingError) throw new Error(`storage_job_status_failed:${pendingError.message}`);
    if ((pendingObjects ?? 0) === 0) {
      const { error: runDeleteError } = await admin
        .from("permanent_deletion_runs")
        .delete()
        .eq("id", run.id)
        .eq("requested_by", userData.user.id);
      if (runDeleteError) throw new Error(`deletion_run_cleanup_failed:${runDeleteError.message}`);
    }

    return json({
      storageCleanupComplete: failedObjects === 0 && (pendingObjects ?? 0) === 0,
      deletedTaskIds: run.task_ids ?? [],
      affectedTaskIds: run.affected_task_ids ?? [],
      removedObjects,
      pendingObjects: pendingObjects ?? 0,
      processedObjects,
    });
  } catch (error) {
    console.error("permanent_storage_cleanup_failed", error);
    return json({ error: "permanent_storage_cleanup_failed" }, 500);
  }
});
