
// The Deno Edge runtime resolves npm specifiers.
// @ts-ignore - npm specifier resolved by Supabase Edge Runtime/Deno.
import { createClient } from "npm:@supabase/supabase-js@2";

// Provided by the Supabase/Deno Edge runtime.
declare const Deno: {
  env: {
    get(name: string): string | undefined;
  };
  serve(handler: (request: Request) => Response | Promise<Response>): void;
};

// Provided by the Supabase Edge runtime.
declare const EdgeRuntime: {
  waitUntil(promise: Promise<unknown>): void;
} | undefined;

class FcmSendError extends Error {
  constructor(
    public status: number,
    public code: string,
    public detail: string,
  ) {
    super(`Firebase send failed with status ${status} (${code}).`);
  }
}

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const jsonResponse = (
  body: Record<string, unknown>,
  status = 200,
) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
    },
  });

const encoder = new TextEncoder();

let cachedAccessToken: {
  value: string;
  expiresAt: number;
} | null = null;

function base64Url(bytes: Uint8Array): string {
  let binary = "";

  for (const byte of bytes) {
    binary += String.fromCharCode(byte);
  }

  return btoa(binary)
    .replace(/=/g, "")
    .replace(/\+/g, "-")
    .replace(/\//g, "_");
}

function pemToBytes(pem: string): Uint8Array {
  const base64 = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s/g, "");

  const binary = atob(base64);

  return Uint8Array.from(
    binary,
    (char) => char.charCodeAt(0),
  );
}

async function getGoogleAccessToken(
  serviceAccount: {
    client_email: string;
    private_key: string;
  },
): Promise<string> {
  if (
    cachedAccessToken &&
    cachedAccessToken.expiresAt > Date.now() + 60_000
  ) {
    return cachedAccessToken.value;
  }

  const now = Math.floor(Date.now() / 1000);

  const header = base64Url(
    encoder.encode(
      JSON.stringify({
        alg: "RS256",
        typ: "JWT",
      }),
    ),
  );

  const claims = base64Url(
    encoder.encode(
      JSON.stringify({
        iss: serviceAccount.client_email,
        scope:
          "https://www.googleapis.com/auth/firebase.messaging",
        aud: "https://oauth2.googleapis.com/token",
        iat: now,
        exp: now + 3600,
      }),
    ),
  );

  const unsigned = `${header}.${claims}`;

  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToBytes(serviceAccount.private_key) as unknown as BufferSource,
    {
      name: "RSASSA-PKCS1-v1_5",
      hash: "SHA-256",
    },
    false,
    ["sign"],
  );

  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    encoder.encode(unsigned),
  );

  const assertion =
    `${unsigned}.${base64Url(new Uint8Array(signature))}`;

  const response = await fetch(
    "https://oauth2.googleapis.com/token",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
      },
      body: new URLSearchParams({
        grant_type:
          "urn:ietf:params:oauth:grant-type:jwt-bearer",
        assertion,
      }),
    },
  );

  const result = await response.json();

  if (
    !response.ok ||
    typeof result.access_token !== "string"
  ) {
    console.error(
      "Google OAuth token request failed:",
      result.error ?? response.status,
    );

    throw new Error(
      "Could not authenticate with Firebase Cloud Messaging.",
    );
  }

  cachedAccessToken = {
    value: result.access_token,
    expiresAt:
      Date.now() +
      Number(result.expires_in ?? 3600) * 1000,
  };

  return cachedAccessToken.value;
}

async function sendFcm(
  projectId: string,
  accessToken: string,
  fid: string,
  title: string,
  body: string,
  data: Record<string, string>,
  dataOnly = false,
) {
  const fcmMessage: Record<string, unknown> = {
    fid,
    ...(dataOnly ? {} : { notification: { title, body } }),
    data,
    android: {
      priority: "high",
      ttl: dataOnly ? "45s" : "3600s",
    },
    apns: {
      headers: dataOnly
        ? { "apns-priority": "5", "apns-push-type": "background" }
        : { "apns-priority": "10" },
      payload: {
        aps: dataOnly
          ? { "content-available": 1 }
          : { sound: "default" },
      },
    },
  };

  const response = await fetch(
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json; charset=utf-8",
      },
      body: JSON.stringify({ message: fcmMessage }),
    },
  );

  const result = await response.json().catch(() => ({}));

  if (!response.ok) {
    const info = (result as {
      error?: {
        status?: string;
        message?: string;
      };
    }).error;

    console.error(
      "FCM send failed:",
      response.status,
      info?.status ?? "",
      info?.message ?? "",
    );

    throw new FcmSendError(
      response.status,
      info?.status ?? "UNKNOWN",
      String(info?.message ?? "").slice(0, 240),
    );
  }

  return result;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", {
      headers: corsHeaders,
    });
  }

  if (request.method !== "POST") {
    return jsonResponse(
      { error: "Method not allowed." },
      405,
    );
  }

  // Supabase secrets.

  const supabaseUrl = Deno.env.get("SUPABASE_URL");

  const anonKey =
    Deno.env.get("SUPABASE_ANON_KEY") ??
    Deno.env.get("SUPABASE_PUBLISHABLE_KEY");

  const serviceRoleKey =
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  // Firebase secrets.

  const firebaseProjectId =
    Deno.env.get("FIREBASE_PROJECT_ID");

  const firebaseClientEmail =
    Deno.env.get("FIREBASE_CLIENT_EMAIL");

  const firebasePrivateKey = Deno.env
    .get("FIREBASE_PRIVATE_KEY")
    ?.replace(/\\n/g, "\n");

  // Check missing secrets.

  const missingSecrets = [
    ["SUPABASE_URL", supabaseUrl],
    [
      "SUPABASE_ANON_KEY / SUPABASE_PUBLISHABLE_KEY",
      anonKey,
    ],
    ["SUPABASE_SERVICE_ROLE_KEY", serviceRoleKey],
    ["FIREBASE_PROJECT_ID", firebaseProjectId],
    ["FIREBASE_CLIENT_EMAIL", firebaseClientEmail],
    ["FIREBASE_PRIVATE_KEY", firebasePrivateKey],
  ]
    .filter(([, value]) => !value?.trim())
    .map(([name]) => name);

  if (missingSecrets.length > 0) {
    console.error("Missing secrets:", missingSecrets);

    return jsonResponse(
      {
        error: "Notification service is not configured.",
      },
      503,
    );
  }

  const serviceAccount = {
    project_id: firebaseProjectId!,
    client_email: firebaseClientEmail!,
    private_key: firebasePrivateKey!,
  };

  // Authenticate the Supabase user.

  const authorization =
    request.headers.get("Authorization") ?? "";

  const jwt = authorization.replace(
    /^Bearer\s+/i,
    "",
  );

  if (!jwt) {
    return jsonResponse(
      { error: "Unauthorized." },
      401,
    );
  }

  const publicClient = createClient(
    supabaseUrl!,
    anonKey!,
    {
      auth: {
        autoRefreshToken: false,
        persistSession: false,
      },
    },
  );

  const {
    data: authData,
    error: authError,
  } = await publicClient.auth.getUser(jwt);

  const userId = authData.user?.id;

  if (authError || !userId) {
    return jsonResponse(
      { error: "Unauthorized." },
      401,
    );
  }

  // Read request.

  let body: {
    kind?: string;
    message_id?: string;
    call_id?: string;
    delay_seconds?: number;
  };

  try {
    body = await request.json();
  } catch {
    return jsonResponse(
      { error: "Invalid request." },
      400,
    );
  }

  const kind = body.kind;
  const messageId = body.message_id;
  const callId = body.call_id;

  const isTest = kind === "test";
  const isCall = kind === "call" || kind === "group_call";
  const isGroupCall = kind === "group_call";

  if (
    !(
      isTest ||
      (isCall && callId) ||
      (messageId && ["direct", "group"].includes(kind ?? ""))
    )
  ) {
    return jsonResponse(
      { error: "Invalid request." },
      400,
    );
  }

  const admin = createClient(
    supabaseUrl!,
    serviceRoleKey!,
    {
      auth: {
        autoRefreshToken: false,
        persistSession: false,
      },
    },
  );

  try {
    let recipientIds: string[] = [];

    let title = "HolagramX";
    let messageText = "You have a new message";

    let routeData: Record<string, string> = {};

    // Test notification.

    if (isTest) {
      recipientIds = [userId];
      messageText = "✅ الإشعارات تعمل على هذا الجهاز";
      routeData = {
        type: "test",
      };
    }

    // Incoming one-to-one call. The caller is derived from the verified JWT.
    if (kind === "call") {
      const call = await admin
        .from("calls")
        .select("id, conversation_id, caller_id, callee_id, call_type, status, expires_at")
        .eq("id", callId)
        .maybeSingle();

      if (call.error) throw call.error;
      if (!call.data) return jsonResponse({ error: "Call not found." }, 404);
      if (call.data.caller_id !== userId) return jsonResponse({ error: "Forbidden." }, 403);
      if (call.data.status !== "ringing" ||
          new Date(call.data.expires_at).getTime() <= Date.now()) {
        return jsonResponse({ error: "Call is no longer ringing." }, 409);
      }

      const caller = await admin
        .from("profiles")
        .select("full_name, username, avatar_url")
        .eq("id", userId)
        .maybeSingle();
      if (caller.error) throw caller.error;

      const callerName =
        caller.data?.full_name?.trim() || caller.data?.username || "HolagramX user";
      recipientIds = [call.data.callee_id];
      title = callerName;
      messageText = call.data.call_type === "video"
        ? "مكالمة فيديو واردة"
        : "مكالمة صوتية واردة";
      routeData = {
        type: "incoming_call",
        call_id: call.data.id,
        caller_id: userId,
        caller_name: callerName,
        caller_avatar: caller.data?.avatar_url ?? "",
        call_type: call.data.call_type,
        conversation_id: call.data.conversation_id,
        expires_at: call.data.expires_at,
      };
    }

    // Group-call invitations go only to group members that the call creator
    // invited. The client never supplies a recipient list.
    else if (isGroupCall) {
      const groupCall = await admin
        .from("group_calls")
        .select("id, group_id, created_by, call_type, status")
        .eq("id", callId)
        .maybeSingle();
      if (groupCall.error) throw groupCall.error;
      if (!groupCall.data) return jsonResponse({ error: "Group call not found." }, 404);
      if (groupCall.data.created_by !== userId) return jsonResponse({ error: "Forbidden." }, 403);
      if (groupCall.data.status !== "active") {
        return jsonResponse({ error: "Group call is no longer active." }, 409);
      }

      const [group, caller, invited] = await Promise.all([
        admin.from("chat_groups").select("name").eq("id", groupCall.data.group_id).maybeSingle(),
        admin.from("profiles").select("full_name, username, avatar_url").eq("id", userId).maybeSingle(),
        admin.from("group_call_participants").select("user_id")
          .eq("call_id", callId).eq("status", "invited"),
      ]);
      if (group.error) throw group.error;
      if (caller.error) throw caller.error;
      if (invited.error) throw invited.error;

      const callerName =
        caller.data?.full_name?.trim() || caller.data?.username || "HolagramX user";
      recipientIds = (invited.data ?? [])
        .map((row: { user_id: string }) => row.user_id)
        .filter((id: string) => id !== userId);
      title = group.data?.name ?? "Group call";
      messageText = `${callerName} بدأ مكالمة ${groupCall.data.call_type === "video" ? "فيديو" : "صوتية"} في المجموعة`;
      routeData = {
        type: "incoming_call",
        call_id: groupCall.data.id,
        group_id: groupCall.data.group_id,
        group_name: group.data?.name ?? "Group call",
        is_group_call: "true",
        caller_id: userId,
        caller_name: callerName,
        caller_avatar: caller.data?.avatar_url ?? "",
        call_type: groupCall.data.call_type,
        conversation_id: "",
        expires_at: new Date(Date.now() + 45_000).toISOString(),
      };
    }

    // Direct message.

    else if (kind === "direct") {
      const message = await admin
        .from("messages")
        .select(
          "id, conversation_id, sender_id, content, message_type",
        )
        .eq("id", messageId)
        .maybeSingle();

      if (message.error) {
        console.error(
          "DIRECT MESSAGE QUERY ERROR:",
          message.error.code,
          message.error.message,
          message.error.details,
          message.error.hint,
        );

        return jsonResponse(
          {
            error: "Database query failed.",
            code: message.error.code,
          },
          500,
        );
      }

      if (!message.data) {
        console.error(
          "DIRECT MESSAGE NOT FOUND:",
          messageId,
        );

        return jsonResponse(
          { error: "Message not found." },
          404,
        );
      }

      if (message.data.sender_id !== userId) {
        return jsonResponse(
          { error: "Forbidden." },
          403,
        );
      }

      const conversation = await admin
        .from("conversations")
        .select("id, user1_id, user2_id")
        .eq("id", message.data.conversation_id)
        .maybeSingle();

      if (conversation.error) {
        console.error(
          "CONVERSATION QUERY ERROR:",
          conversation.error.code,
          conversation.error.message,
          conversation.error.details,
        );

        return jsonResponse(
          {
            error: "Conversation query failed.",
            code: conversation.error.code,
          },
          500,
        );
      }

      if (!conversation.data) {
        console.error(
          "CONVERSATION NOT FOUND:",
          message.data.conversation_id,
        );

        return jsonResponse(
          { error: "Conversation not found." },
          404,
        );
      }

      const {
        user1_id: user1,
        user2_id: user2,
      } = conversation.data;

      if (user1 !== userId && user2 !== userId) {
        return jsonResponse(
          { error: "Forbidden." },
          403,
        );
      }

      recipientIds = [
        user1 === userId ? user2 : user1,
      ];

      routeData = {
        type: "direct_message",
        conversation_id: message.data.conversation_id,
      };

      messageText =
        message.data.message_type === "image"
          ? "📷 أرسل صورة"
          : message.data.message_type === "video"
            ? "🎥 أرسل فيديو"
            : String(message.data.content ?? "").slice(0, 160);
    }

    // Group message.

    else {
      const message = await admin
        .from("chat_group_messages")
        .select(
          "id, group_id, sender_id, content, message_type",
        )
        .eq("id", messageId)
        .maybeSingle();

      if (message.error) {
        console.error(
          "GROUP MESSAGE QUERY ERROR:",
          message.error.code,
          message.error.message,
          message.error.details,
          message.error.hint,
        );

        return jsonResponse(
          {
            error: "Group message query failed.",
            code: message.error.code,
          },
          500,
        );
      }

      if (!message.data) {
        console.error(
          "GROUP MESSAGE NOT FOUND:",
          messageId,
        );

        return jsonResponse(
          { error: "Message not found." },
          404,
        );
      }

      if (message.data.sender_id !== userId) {
        return jsonResponse(
          { error: "Forbidden." },
          403,
        );
      }

      const membership = await admin
        .from("chat_group_members")
        .select("user_id")
        .eq("group_id", message.data.group_id)
        .eq("user_id", userId)
        .maybeSingle();

      if (membership.error) {
        console.error(
          "GROUP MEMBERSHIP QUERY ERROR:",
          membership.error.code,
          membership.error.message,
        );

        return jsonResponse(
          {
            error: "Group membership query failed.",
            code: membership.error.code,
          },
          500,
        );
      }

      if (!membership.data) {
        return jsonResponse(
          { error: "Forbidden." },
          403,
        );
      }

      const members = await admin
        .from("chat_group_members")
        .select("user_id")
        .eq("group_id", message.data.group_id)
        .neq("user_id", userId);

      if (members.error) {
        console.error(
          "GROUP MEMBERS QUERY ERROR:",
          members.error.message,
        );

        throw members.error;
      }

      recipientIds = (members.data ?? []).map(
        (row: { user_id: string }) => row.user_id,
      );

      const group = await admin
        .from("chat_groups")
        .select("name")
        .eq("id", message.data.group_id)
        .maybeSingle();

      if (group.error) {
        console.error(
          "GROUP QUERY ERROR:",
          group.error.message,
        );

        throw group.error;
      }

      const sender = await admin
        .from("profiles")
        .select("full_name, username")
        .eq("id", userId)
        .maybeSingle();

      if (sender.error) {
        console.error(
          "SENDER PROFILE QUERY ERROR:",
          sender.error.message,
        );

        throw sender.error;
      }

      const senderName =
        sender.data?.full_name?.trim() ||
        sender.data?.username ||
        "عضو";

      title =
        `${senderName} • ${group.data?.name ?? "مجموعة"}`;

      routeData = {
        type: "group_message",
        group_id: message.data.group_id,
      };

      messageText =
        message.data.message_type === "image"
          ? "📷 أرسل صورة"
          : message.data.message_type === "video"
            ? "🎥 أرسل فيديو"
            : String(message.data.content ?? "").slice(0, 160);
    }

    // Check recipients.

    if (recipientIds.length === 0) {
      return jsonResponse({
        sent: 0,
        failed: 0,
        reason: "No recipients found.",
      });
    }

    // Get recipient devices.

    const installations = await admin
      .from("device_installations")
      .select("user_id, installation_id")
      .in("user_id", recipientIds);

    if (installations.error) {
      console.error(
        "DEVICE INSTALLATIONS QUERY ERROR:",
        installations.error.message,
      );

      throw installations.error;
    }

    const devices = (installations.data ?? []).filter(
      (row: { installation_id?: unknown }) =>
        typeof row.installation_id === "string" &&
        row.installation_id.length > 0,
    );

    if (devices.length === 0) {
      return jsonResponse({
        sent: 0,
        failed: 0,
        reason: "No registered devices found.",
      });
    }

    const delaySeconds = isTest
      ? Math.min(
          Math.max(Number(body.delay_seconds ?? 0) || 0, 0),
          30,
        )
      : 0;

    const deliver = async () => {
      const accessToken =
        await getGoogleAccessToken(serviceAccount);

      let sent = 0;

      const errors: {
        status: number;
        code: string;
        detail: string;
      }[] = [];

      const deadInstallations: string[] = [];

      for (const device of devices) {
        try {
          await sendFcm(
            serviceAccount.project_id,
            accessToken,
            device.installation_id as string,
            title,
            messageText || "رسالة جديدة",
            routeData,
            isCall,
          );

          sent++;
        } catch (error) {
          if (error instanceof FcmSendError) {
            errors.push({
              status: error.status,
              code: error.code,
              detail: error.detail,
            });

            // Only remove installations explicitly reported
            // as unregistered by Firebase.
            if (error.code === "UNREGISTERED") {
              deadInstallations.push(
                device.installation_id as string,
              );
            }
          } else {
            errors.push({
              status: 0,
              code: "UNKNOWN",
              detail:
                error instanceof Error
                  ? error.message
                  : String(error),
            });
          }
        }
      }

      if (deadInstallations.length > 0) {
        const cleanup = await admin
          .from("device_installations")
          .delete()
          .in("installation_id", deadInstallations);

        if (cleanup.error) {
          console.error(
            "Could not remove dead devices:",
            cleanup.error.message,
          );
        }
      }

      if (errors.length > 0) {
        console.error(
          "Push failures:",
          JSON.stringify(errors),
        );
      }

      return {
        sent,
        failed: errors.length,
        errors,
      };
    };

    // Delayed test notification.

    if (delaySeconds > 0) {
      const delayed = (async () => {
        await new Promise((resolve) =>
          setTimeout(resolve, delaySeconds * 1000)
        );

        return await deliver();
      })().catch((error) => {
        console.error(
          "Delayed test notification failed:",
          error,
        );
      });

      if (typeof EdgeRuntime !== "undefined") {
        EdgeRuntime.waitUntil(delayed);
      }

      return jsonResponse({
        scheduled: true,
        delay_seconds: delaySeconds,
        devices: devices.length,
      });
    }

    const result = await deliver();

    if (result.sent === 0 && result.failed > 0) {
      return jsonResponse(
        isTest
          ? {
              error: "Could not deliver notifications.",
              devices: devices.length,
              errors: result.errors,
            }
          : {
              error: "Could not deliver notifications.",
              sent: 0,
              failed: result.failed,
            },
        502,
      );
    }

    return jsonResponse(
      isTest
        ? {
            sent: result.sent,
            failed: result.failed,
            devices: devices.length,
            errors: result.errors,
          }
        : {
            sent: result.sent,
            failed: result.failed,
          },
    );
  } catch (error) {
    console.error(
      "send-message-notification failed:",
      error,
    );

    return jsonResponse(
      {
        error: "Could not send notification.",
      },
      500,
    );
  }
});
