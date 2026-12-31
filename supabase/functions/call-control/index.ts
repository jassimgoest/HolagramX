// Server-side call orchestration and LiveKit access-token generation.
// LiveKit API secrets are only read inside this Edge Function.
import { createClient } from "npm:@supabase/supabase-js@2";
import { AccessToken } from "npm:livekit-server-sdk@2.21.0";

declare const Deno: {
  env: { get(name: string): string | undefined };
  serve(handler: (request: Request) => Response | Promise<Response>): void;
};

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function asObject(value: unknown): Record<string, unknown> | null {
  if (value && typeof value === "object" && !Array.isArray(value)) {
    return value as Record<string, unknown>;
  }
  return null;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed." }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return json({ error: "Supabase call service is not configured." }, 503);
  }

  const authorization = request.headers.get("Authorization") ?? "";
  const jwt = authorization.replace(/^Bearer\s+/i, "");
  if (!jwt) return json({ error: "Unauthorized." }, 401);

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: `Bearer ${jwt}` } },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: authData, error: authError } = await userClient.auth.getUser(jwt);
  const userId = authData.user?.id;
  if (authError || !userId) return json({ error: "Unauthorized." }, 401);

  let body: Record<string, unknown>;
  try {
    const parsed = asObject(await request.json());
    if (!parsed) return json({ error: "Invalid request body." }, 400);
    body = parsed;
  } catch {
    return json({ error: "Invalid JSON body." }, 400);
  }

  const action = String(body.action ?? "");
  const callId = String(body.call_id ?? "");
  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  try {
    if (action === "start") {
      const conversationId = String(body.conversation_id ?? "");
      const callType = String(body.call_type ?? "");
      if (!conversationId || !["audio", "video"].includes(callType)) {
        return json({ error: "A valid conversation and call type are required." }, 400);
      }

      const { data: call, error } = await userClient.rpc("create_direct_call", {
        p_conversation_id: conversationId,
        p_call_type: callType,
      });
      if (error || !call) {
        const message = error?.message ?? "Could not create call.";
        const status = message.toLowerCase().includes("already in a call") ? 409 : 400;
        return json({ error: message }, status);
      }

      // Send a data-only, high-priority invitation. The existing notification
      // function validates the caller again and looks up recipient devices.
      try {
        const notifyResponse = await fetch(`${supabaseUrl}/functions/v1/send-message-notification`, {
          method: "POST",
          headers: {
            Authorization: `Bearer ${jwt}`,
            apikey: anonKey,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ kind: "call", call_id: call.id }),
        });
        if (!notifyResponse.ok) {
          console.error("Incoming call push was not accepted:", notifyResponse.status);
        }
      } catch (notifyError) {
        console.error("Incoming call push failed:", notifyError);
      }

      return json({ call });
    }

    if (!callId) return json({ error: "Call id is required." }, 400);

    const { data: call, error: callError } = await admin
      .from("calls")
      .select("*")
      .eq("id", callId)
      .maybeSingle();
    if (callError) throw callError;
    if (!call) return json({ error: "Call not found." }, 404);

    const isCaller = call.caller_id === userId;
    const isCallee = call.callee_id === userId;
    if (!isCaller && !isCallee) return json({ error: "Forbidden." }, 403);

    if (action === "accept") {
      if (!isCallee) return json({ error: "Only the recipient can accept this call." }, 403);
      const { data: updated, error } = await admin
        .from("calls")
        .update({ status: "accepted", accepted_at: new Date().toISOString() })
        .eq("id", callId)
        .eq("callee_id", userId)
        .eq("status", "ringing")
        .gt("expires_at", new Date().toISOString())
        .select("*")
        .maybeSingle();
      if (error) throw error;
      if (!updated) return json({ error: "This call has expired or is no longer ringing." }, 409);
      return await createJoinCredentials(updated, userId, admin);
    }

    if (action === "join") {
      if (call.status !== "accepted") return json({ error: "The call has not been accepted." }, 409);
      return await createJoinCredentials(call, userId, admin);
    }

    if (action === "decline") {
      if (!isCallee) return json({ error: "Only the recipient can decline this call." }, 403);
      const { data: updated, error } = await admin
        .from("calls")
        .update({ status: "rejected", ended_at: new Date().toISOString() })
        .eq("id", callId)
        .eq("status", "ringing")
        .select("id, status")
        .maybeSingle();
      if (error) throw error;
      return json({ call: updated ?? { id: callId, status: call.status } });
    }

    if (action === "timeout") {
      let timeoutQuery = admin
        .from("calls")
        .update({ status: "missed", ended_at: new Date().toISOString() })
        .eq("id", callId)
        .eq("status", "ringing")
        .lte("expires_at", new Date().toISOString());
      timeoutQuery = isCaller
        ? timeoutQuery.eq("caller_id", userId)
        : timeoutQuery.eq("callee_id", userId);
      const { data: missed, error } = await timeoutQuery
        .select("id, status")
        .maybeSingle();
      if (error) throw error;
      return json({ call: missed ?? { id: callId, status: call.status } });
    }

    if (action === "cancel") {
      if (!isCaller) return json({ error: "Only the caller can cancel this call." }, 403);
      const nextStatus = call.status === "ringing" ? "cancelled" : "ended";
      const { data: updated, error } = await admin
        .from("calls")
        .update({ status: nextStatus, ended_at: new Date().toISOString() })
        .eq("id", callId)
        .in("status", ["ringing", "accepted"])
        .select("id, status")
        .maybeSingle();
      if (error) throw error;
      return json({ call: updated ?? { id: callId, status: call.status } });
    }

    if (action === "end") {
      if (!["ringing", "accepted"].includes(call.status)) {
        return json({ call: { id: callId, status: call.status } });
      }
      const nextStatus = call.status === "ringing" && isCaller ? "cancelled" : "ended";
      const { data: updated, error } = await admin
        .from("calls")
        .update({ status: nextStatus, ended_at: new Date().toISOString() })
        .eq("id", callId)
        .in("status", ["ringing", "accepted"])
        .select("id, status")
        .maybeSingle();
      if (error) throw error;
      return json({ call: updated ?? { id: callId, status: call.status } });
    }

    return json({ error: "Unsupported call action." }, 400);
  } catch (error) {
    console.error("Call control failed:", error);
    const message = error instanceof Error ? error.message : "Call service failed.";
    return json({ error: message }, 500);
  }
});

async function createJoinCredentials(
  call: Record<string, unknown>,
  userId: string,
  admin: ReturnType<typeof createClient>,
): Promise<Response> {
  const livekitUrl = Deno.env.get("LIVEKIT_URL");
  const livekitApiKey = Deno.env.get("LIVEKIT_API_KEY");
  const livekitApiSecret = Deno.env.get("LIVEKIT_API_SECRET");
  if (!livekitUrl || !livekitApiKey || !livekitApiSecret) {
    return json({ error: "LiveKit is not configured on the server." }, 503);
  }

  const profile = await admin
    .from("profiles")
    .select("full_name, username")
    .eq("id", userId)
    .maybeSingle();
  const name = profile.data?.full_name?.trim() || profile.data?.username || "HolagramX user";

  const accessToken = new AccessToken(livekitApiKey, livekitApiSecret, {
    identity: userId,
    name,
    ttl: "2h",
  });
  accessToken.addGrant({
    roomJoin: true,
    room: String(call.room_name),
    canPublish: true,
    canSubscribe: true,
    canPublishData: true,
  });
  const token = await accessToken.toJwt();

  return json({
    call: {
      id: call.id,
      room_name: call.room_name,
      call_type: call.call_type,
      status: call.status,
    },
    livekit_url: livekitUrl,
    token,
  });
}
