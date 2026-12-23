import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const jsonResponse = (body: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

async function hashEmail(email: string, pepper: string): Promise<string> {
  const bytes = new TextEncoder().encode(`${pepper}:${email}`);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((value) => value.toString(16).padStart(2, "0"))
    .join("");
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return jsonResponse({ error: "Method not allowed." }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey =
    Deno.env.get("SUPABASE_ANON_KEY") ??
    Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const pepper = Deno.env.get("RESET_RATE_LIMIT_PEPPER");

  if (!supabaseUrl || !anonKey || !serviceRoleKey || !pepper) {
    console.error("Password reset function is missing required secrets.");
    return jsonResponse({ error: "Password reset is temporarily unavailable." }, 503);
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const publicClient = createClient(supabaseUrl, anonKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  let body: { email?: string; action?: string };
  try {
    body = await request.json();
  } catch {
    return jsonResponse({ error: "Invalid request." }, 400);
  }

  if (body.action === "complete") {
    const authorization = request.headers.get("Authorization") ?? "";
    const token = authorization.replace(/^Bearer\s+/i, "");
    if (!token) return jsonResponse({ error: "Unauthorized." }, 401);

    const { data, error } = await publicClient.auth.getUser(token);
    const email = data.user?.email?.trim().toLowerCase();
    if (error || !email) return jsonResponse({ error: "Unauthorized." }, 401);

    const emailHash = await hashEmail(email, pepper);
    const { error: clearError } = await admin.rpc(
      "clear_password_reset_attempt",
      { p_email_hash: emailHash },
    );
    if (clearError) {
      console.error("Could not clear password reset limiter:", clearError.message);
      return jsonResponse({ error: "Could not complete password reset." }, 500);
    }
    return jsonResponse({ success: true });
  }

  const email = (body.email ?? "").trim().toLowerCase();
  if (
    email.length > 254 ||
    !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)
  ) {
    // Same response shape for invalid and unknown addresses.
    return jsonResponse({
      message: "If an account exists for this email, a reset link has been sent.",
    });
  }

  const emailHash = await hashEmail(email, pepper);
  const { data: allowed, error: limitError } = await admin.rpc(
    "consume_password_reset_attempt",
    { p_email_hash: emailHash },
  );

  if (limitError) {
    console.error("Password reset rate limiter failed:", limitError.message);
    return jsonResponse({ error: "Password reset is temporarily unavailable." }, 503);
  }

  if (allowed === true) {
    const { error: resetError } = await publicClient.auth.resetPasswordForEmail(
      email,
      { redirectTo: "holagramx://reset-password" },
    );

    if (resetError) {
      // Do not reveal whether the address belongs to an account.
      console.error("Supabase password reset request failed:", resetError.message);
    }
  }

  // Do not reveal whether the account exists or whether it is rate-limited.
  return jsonResponse({
    message: "If an account exists for this email, a reset link has been sent.",
  });
});
