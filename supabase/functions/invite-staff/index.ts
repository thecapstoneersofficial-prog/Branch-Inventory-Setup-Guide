import { createClient } from "npm:@supabase/supabase-js@2.119.0";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
Deno.serve(async (request: Request) => {
 if (request.method === "OPTIONS") return new Response("ok", { headers: cors });
 if (request.method !== "POST") return reply(405, { ok: false, message: "Use POST." });
 try {
  const authorization = request.headers.get("Authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) return reply(401, { ok: false, message: "Sign in first." });
  const url = Deno.env.get("SUPABASE_URL")!;
  const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false, autoRefreshToken: false } });
  const { data: identity, error: identityError } = await caller.auth.getUser(authorization.substring(7));
  if (identityError || !identity.user) return reply(401, { ok: false, message: "Session expired." });
  const { data: context, error: contextError } = await caller.rpc("get_app_context");
  if (contextError || context?.profile?.role !== "admin" || context.profile.is_active !== true) return reply(403, { ok: false, message: "Administrator access required." });
  const input = await request.json();
  const email = String(input.email ?? "").trim().toLowerCase();
  const name = String(input.full_name ?? "").trim();
  const branch = String(input.branch_id ?? "");
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || !name || !context.branches.some((b: { id: string; is_active: boolean }) => b.id === branch && b.is_active)) return reply(400, { ok: false, message: "Enter a name, valid email, and active branch." });
  const redirectTo = Deno.env.get("INVITE_REDIRECT_URL");
  if (!redirectTo) return reply(503, { ok: false, message: "Configure INVITE_REDIRECT_URL before sending invitations." });
  const { data: directory, error: directoryError } = await caller.rpc("get_staff_directory");
  if (directoryError) return reply(503, { ok: false, message: "Could not verify existing accounts." });
  if (directory.some((u: { email: string }) => u.email?.toLowerCase() === email)) return reply(409, { ok: false, message: "This account already exists. Use Manage access in Staff." });
  const service = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: invited, error: inviteError } = await service.auth.admin.inviteUserByEmail(email, { redirectTo, data: { full_name: name } });
  if (inviteError || !invited.user) return reply(400, { ok: false, message: "Invitation could not be sent. Refresh Staff before retrying and check the Supabase email configuration." });
  const { error: accessError } = await caller.rpc("set_staff_access", { p_request_id: crypto.randomUUID(), p_expected_version: null, p_payload: { id: invited.user.id, full_name: name, role: "staff", branch_id: branch, is_active: true, can_access_dashboard: true, can_access_delivery: false, can_access_sales: false, can_access_expenses: false, can_access_reports: false } });
  if (accessError) return reply(502, { ok: false, message: "The account was invited, but access was not assigned. Refresh Staff and use Manage access. Do not send another invitation." });
  return reply(200, { ok: true, id: invited.user.id });
 } catch { return reply(500, { ok: false, message: "Invitation was not confirmed. Refresh Staff before retrying." }); }
});
