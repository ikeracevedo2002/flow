// POST /functions/v1/mcp
//
// Flow as an MCP server (Streamable HTTP, stateless JSON responses), so
// Claude can read and edit the user's synced finances:
//
//   claude mcp add --transport http flow \
//     https://<project>.supabase.co/functions/v1/mcp \
//     --header "Authorization: Bearer flw_..."
//
// The token must have the "mcp:read" scope; write tools also need
// "mcp:write". Create one in Flow › Automatic payments › Claude.
import {
  adminClient,
  authenticateCaller,
  corsHeaders,
} from "../_shared/ingest.ts";
import { handleRpc, supabaseRepo } from "../_shared/mcp.ts";

const headers = {
  ...corsHeaders,
  "Access-Control-Allow-Headers": `${
    corsHeaders["Access-Control-Allow-Headers"]
  }, mcp-session-id, mcp-protocol-version, accept`,
  "Access-Control-Expose-Headers": "mcp-session-id, www-authenticate",
};

const json = (body: unknown, status = 200, extra: HeadersInit = {}) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...headers, "Content-Type": "application/json", ...extra },
  });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers });
  // No server-sent events: every answer comes back in the POST response.
  if (req.method !== "POST") {
    return new Response(null, {
      status: 405,
      headers: { ...headers, Allow: "POST" },
    });
  }

  const db = adminClient();
  const caller = await authenticateCaller(db, req, { scope: "mcp:read" });
  if (!caller) {
    return json(
      {
        jsonrpc: "2.0",
        id: null,
        error: {
          code: -32001,
          message:
            "Missing or invalid Flow token: create a Claude token in Flow › Automatic payments.",
        },
      },
      401,
      { "WWW-Authenticate": 'Bearer realm="flow"' },
    );
  }

  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return json({
      jsonrpc: "2.0",
      id: null,
      error: { code: -32700, message: "Parse error" },
    }, 400);
  }

  const context = {
    repo: supabaseRepo(db, caller.userId),
    scopes: caller.scopes,
  };
  if (Array.isArray(body)) {
    // In order, so a batch of writes is applied as listed.
    const answers = [];
    for (const message of body) {
      const answer = await handleRpc(message, context);
      if (answer) answers.push(answer);
    }
    return answers.length
      ? json(answers)
      : new Response(null, { status: 202, headers });
  }
  const answer = await handleRpc(body, context);
  return answer ? json(answer) : new Response(null, { status: 202, headers });
});
