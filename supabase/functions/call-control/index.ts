// Server-side call orchestration and LiveKit access-token generation.
// LiveKit API secrets are only read inside this Edge Function.
import { createClient } from "npm:@supabase/supabase-js@2";
import { AccessToken } from "npm:livekit-server-sdk@2.21.0";

declare const Deno: {
  env: { get(name: string): string | undefined };
  serve(handler: (request: Request) => Response | Promise<Response>): void;
};

declare const EdgeRuntime: {
  waitUntil(promise: Promise<unknown>): void;
} | undefined;

function scheduleCallPush(
  supabaseUrl: string,
  anonKey: string,
  jwt: string,
  payload: Record<string, string>,
  label: string,
): void {
  const delivery = fetch(`${supabaseUrl}/functions/v1/send-message-notification`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${jwt}`,
      apikey: anonKey,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(payload),
  }).then(async (response) => {
    if (!response.ok) {
      const detail = await response.text().catch(() => "");
      console.error(`${label} push was not accepted:`, response.status, detail);
    }
  }).catch((error) => {
    console.error(`${label} push failed:`, error);
  });

  // Keep delivery alive after returning the call credentials to the caller.
  if (typeof EdgeRuntime !== "undefined") {
    EdgeRuntime.waitUntil(delivery);
  } else {
    void delivery;
  }
}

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
    // Start a multi-person call. Only current members of the target group
    // can start one; recipients are derived from group membership server-side.
    if (action === "start_group") {
      const groupId = String(body.group_id ?? "");
      const callType = String(body.call_type ?? "");
      if (!groupId || !["audio", "video"].includes(callType)) {
        return json({ error: "A valid group and call type are required." }, 400);
      }

      const { data: group, error: groupError } = await admin
        .from("chat_groups")
        .select("id, name")
        .eq("id", groupId)
        .maybeSingle();
      if (groupError) throw groupError;
      if (!group) return json({ error: "Group not found." }, 404);

      const { data: members, error: membersError } = await admin
        .from("chat_group_members")
        .select("user_id")
        .eq("group_id", groupId);
      if (membersError) throw membersError;
      const memberIds = (members ?? []).map((row: { user_id: string }) => row.user_id);
      if (!memberIds.includes(userId)) return json({ error: "You are not a member of this group." }, 403);
      if (memberIds.length < 2) return json({ error: "A group call needs at least two members." }, 400);

      const newCallId = crypto.randomUUID();
      const roomName = `holagramx_group_${newCallId.replaceAll("-", "")}`;
      const { data: groupCall, error: insertCallError } = await admin
        .from("group_calls")
        .insert({
          id: newCallId,
          group_id: groupId,
          created_by: userId,
          call_type: callType,
          status: "active",
          room_name: roomName,
        })
        .select("*")
        .single();
      if (insertCallError) throw insertCallError;

      const participantRows = memberIds.map((memberId: string) => ({
        call_id: newCallId,
        user_id: memberId,
        status: memberId === userId ? "joined" : "invited",
        ...(memberId === userId ? { joined_at: new Date().toISOString() } : {}),
      }));
      const { error: participantsError } = await admin
        .from("group_call_participants")
        .insert(participantRows);
      if (participantsError) {
        await admin.from("group_calls").delete().eq("id", newCallId);
        throw participantsError;
      }

      // Push delivery is best-effort and must not delay opening the caller's
      // call screen. EdgeRuntime keeps this request alive after the response.
      scheduleCallPush(
        supabaseUrl,
        anonKey,
        jwt,
        { kind: "group_call", call_id: newCallId },
        "Group call",
      );

      return await createGroupJoinCredentials(groupCall, userId, group.name, admin);
    }

    // Preserve the one-to-one call creation contract. The database RPC
    // validates conversation membership and prevents overlapping direct calls.
    if (action === "start") {
      const conversationId = String(body.conversation_id ?? "");
      const callType = String(body.call_type ?? "");
      if (!conversationId || !["audio", "video"].includes(callType)) {
        return json({ error: "A valid conversation and call type are required." }, 400);
      }

      const { data: created, error: createError } = await userClient.rpc(
        "create_direct_call",
        {
          p_conversation_id: conversationId,
          p_call_type: callType,
        },
      );
      if (createError) throw createError;
      const createdCall = Array.isArray(created) ? created[0] : created;
      if (!createdCall || typeof createdCall !== "object") {
        return json({ error: "The direct call could not be created." }, 500);
      }

      // Push delivery is best-effort and is scheduled separately so a slow
      // FCM request cannot hold up the caller's outgoing-call screen.
      scheduleCallPush(
        supabaseUrl,
        anonKey,
        jwt,
        {
          kind: "call",
          call_id: String((createdCall as Record<string, unknown>).id ?? ""),
        },
        "Direct call",
      );

      return json({ call: createdCall });
    }

    if (!callId) return json({ error: "Call id is required." }, 400);

    // Group-call actions are kept separate from the original one-to-one call
    // lifecycle so existing direct calls and their database contract remain intact.
    if (action.endsWith("_group")) {
      const { data: groupCall, error: groupCallError } = await admin
        .from("group_calls")
        .select("*")
        .eq("id", callId)
        .maybeSingle();
      if (groupCallError) throw groupCallError;
      if (!groupCall) return json({ error: "Group call not found." }, 404);

      const { data: groupParticipant, error: participantError } = await admin
        .from("group_call_participants")
        .select("call_id, user_id, status")
        .eq("call_id", callId)
        .eq("user_id", userId)
        .maybeSingle();
      if (participantError) throw participantError;
      if (!groupParticipant) return json({ error: "You are not invited to this group call." }, 403);

      if (action === "accept_group" || action === "join_group") {
        if (groupCall.status !== "active") {
          return json({ error: "This group call has ended." }, 409);
        }
        if (["declined", "left"].includes(groupParticipant.status)) {
          return json({ error: "You have already left this group call." }, 409);
        }
        if (groupParticipant.status !== "joined") {
          const { error: updateParticipantError } = await admin
            .from("group_call_participants")
            .update({ status: "joined", joined_at: new Date().toISOString(), left_at: null })
            .eq("call_id", callId)
            .eq("user_id", userId);
          if (updateParticipantError) throw updateParticipantError;
        }
        const { data: group, error: nameError } = await admin
          .from("chat_groups")
          .select("name")
          .eq("id", groupCall.group_id)
          .maybeSingle();
        if (nameError) throw nameError;
        return await createGroupJoinCredentials(groupCall, userId, group?.name ?? "Group call", admin);
      }

      if (action === "decline_group") {
        if (groupParticipant.status === "invited") {
          const { error } = await admin
            .from("group_call_participants")
            .update({ status: "declined", left_at: new Date().toISOString() })
            .eq("call_id", callId)
            .eq("user_id", userId);
          if (error) throw error;
        }
        return json({ call: { id: callId, status: "declined" } });
      }

      if (action === "leave_group") {
        if (groupCall.created_by === userId) {
          const { error: endError } = await admin
            .from("group_calls")
            .update({ status: "ended", ended_at: new Date().toISOString() })
            .eq("id", callId)
            .eq("status", "active");
          if (endError) throw endError;
          const { error: leaveError } = await admin
            .from("group_call_participants")
            .update({ status: "left", left_at: new Date().toISOString() })
            .eq("call_id", callId)
            .in("status", ["invited", "joined"]);
          if (leaveError) throw leaveError;
        } else if (groupParticipant.status !== "left") {
          const { error } = await admin
            .from("group_call_participants")
            .update({ status: "left", left_at: new Date().toISOString() })
            .eq("call_id", callId)
            .eq("user_id", userId);
          if (error) throw error;
        }
        return json({ call: { id: callId, status: "left" } });
      }

      if (action === "end_group") {
        if (groupCall.created_by !== userId) {
          return json({ error: "Only the person who started the group call can end it for everyone." }, 403);
        }
        const { error: endError } = await admin
          .from("group_calls")
          .update({ status: "ended", ended_at: new Date().toISOString() })
          .eq("id", callId)
          .eq("status", "active");
        if (endError) throw endError;
        const { error: leaveError } = await admin
          .from("group_call_participants")
          .update({ status: "left", left_at: new Date().toISOString() })
          .eq("call_id", callId)
          .in("status", ["invited", "joined"]);
        if (leaveError) throw leaveError;
        return json({ call: { id: callId, status: "ended" } });
      }

      return json({ error: "Unsupported group call action." }, 400);
    }

    // Original direct one-to-one call flow.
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
  const profile = await admin
    .from("profiles")
    .select("full_name, username")
    .eq("id", userId)
    .maybeSingle();
  return await createRoomCredentials({
    callId: String(call.id),
    roomName: String(call.room_name),
    callType: String(call.call_type),
    status: String(call.status),
    userId,
    displayName: profile.data?.full_name?.trim() || profile.data?.username || "HolagramX user",
  });
}

async function createGroupJoinCredentials(
  call: Record<string, unknown>,
  userId: string,
  groupName: string,
  admin: ReturnType<typeof createClient>,
): Promise<Response> {
  const profile = await admin
    .from("profiles")
    .select("full_name, username")
    .eq("id", userId)
    .maybeSingle();
  return await createRoomCredentials({
    callId: String(call.id),
    roomName: String(call.room_name),
    callType: String(call.call_type),
    status: String(call.status),
    userId,
    displayName: profile.data?.full_name?.trim() || profile.data?.username || "HolagramX user",
    groupId: String(call.group_id),
    groupName,
  });
}

async function createRoomCredentials(args: {
  callId: string;
  roomName: string;
  callType: string;
  status: string;
  userId: string;
  displayName: string;
  groupId?: string;
  groupName?: string;
}): Promise<Response> {
  const livekitUrl = Deno.env.get("LIVEKIT_URL");
  const livekitApiKey = Deno.env.get("LIVEKIT_API_KEY");
  const livekitApiSecret = Deno.env.get("LIVEKIT_API_SECRET");
  if (!livekitUrl || !livekitApiKey || !livekitApiSecret) {
    return json({ error: "LiveKit is not configured on the server." }, 503);
  }

  const accessToken = new AccessToken(livekitApiKey, livekitApiSecret, {
    identity: args.userId,
    name: args.displayName,
    ttl: "2h",
  });
  accessToken.addGrant({
    roomJoin: true,
    room: args.roomName,
    canPublish: true,
    canSubscribe: true,
    canPublishData: true,
  });
  const token = await accessToken.toJwt();

  return json({
    call: {
      id: args.callId,
      ...(args.groupId ? { group_id: args.groupId, group_name: args.groupName } : {}),
      call_type: args.callType,
      status: args.status,
    },
    livekit_url: livekitUrl,
    token,
  });
}
