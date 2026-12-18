// Wake On's call server: a Cloudflare Worker that holds the OpenAI key so the app doesn't.
//
// The app sends exactly what it would send OpenAI (POST /v1/live/sessions with the session
// config and the WebRTC offer), with an invite code instead of an API key. The worker checks
// the code, counts calls per code per day, checks the models, and forwards the request to
// OpenAI with the real key. The call's audio then flows straight between the phone and
// OpenAI; it never passes through here.
//
// Bindings (wrangler.toml / `wrangler secret put`):
//   OPENAI_API_KEY       secret, the project key
//   INVITE_KEYS          secret, JSON {"<key id>": "<signing secret>"}: codes signed with a
//                        listed key work; remove a key and its codes stop working
//   REVOKED              secret, comma-separated names whose codes are turned off
//   USAGE                KV namespace: daily counters, and per-person daily totals
//                        (`stats:<day>:<name>`, kept 90 days, with the app build from the
//                        X-Pixie-Build header; scripts/usage.mjs prints them)
//   DAILY_CALLS          calls per code per UTC day (default 40)
//   GLOBAL_DAILY_CALLS   calls per UTC day across everyone (default 300)
//   ALLOWED_MODELS       comma-separated voice models (default gpt-live-1.2,gpt-live-1.1,gpt-live-1)
//   ALLOWED_BACKEND_MODELS comma-separated delegation models (default gpt-6.1-terra,gpt-5.6-terra)
//   DAILY_SUMMARIES      memory summaries per code per UTC day (default 200; about one per note)
//   ADMIN_TOKEN          secret: unlocks GET /v1/admin/summary (cost per person, feedback). Only
//                        the owner's phone builds carry it (deploy-phone.py); unset = no admin
//   PRICES               optional JSON overriding ADMIN_PRICES (dollars per minute / per 1M tokens)
//
// Invite codes are signed, so checking one needs no storage: `<name>-<key id>-<signature>`,
// e.g. `alex-1-7k2mq9xd4r8w`, where the signature is the first 60 bits of
// HMAC-SHA256(signing secret, "<key id>:<name>"). scripts/invite.mjs makes them. The daily
// counts are read while OpenAI sets up the call, so KV adds no time to it.

const OPENAI_URL = "https://api.openai.com/v1/live/sessions";
const MAX_BODY_BYTES = 256 * 1024;
const RESPONSES_URL = "https://api.openai.com/v1/responses";
const SUMMARY_MODEL = "gpt-6.2-sol";
// Kept here so a code can only ask for a summary.
const SUMMARY_EFFORT = "medium";
// The app's Memory.summaryInstructions, after OptMem's merge prompt.
const SUMMARY_INSTRUCTIONS =
  "You compress a voice assistant's memory of its user. Compress the memories you're given, " +
  "oldest first, into one line of at most 280 bytes. Keep what has lasting effect, drop what " +
  "does not. Invent nothing. When they disagree, the later one wins. Reply with the line only.";
const SUMMARY_BYTES = 280;
const SUMMARY_TRIES = 3;
const MAX_SUMMARY_LINES = 16;
const MAX_SUMMARY_LINE = 400;

// Home-screen bubbles (the app's MemoryConcepts): concepts from the memory and recent requests.
const CONCEPT_EFFORT = "low";
// The app's MemoryConcepts.instructions, word for word (MemoryConceptsTests checks).
const CONCEPT_INSTRUCTIONS = "You pick concepts for small bubbles that float around a voice assistant's orb on the user's home screen. The input is the assistant's memory notes about the user and the user's recent requests. Pick up to 12 distinct concepts: interests, places, plans, people the user mentioned, and things the assistant did for them (music played, apps made, reminders set). Prefer recurring and recent ones. For each give: label, 1 to 3 words, at most 22 characters, in Title Case; sources, the numbers of the input lines it comes from (each line starts with its number in brackets); image, a short description of one simple object or small scene that pictures it, with no text, logos or real people; symbol, an SF Symbol name that exists in iOS 17 (such as music.note, airplane, fork.knife, figure.run, calendar, house, book, cart, leaf, pawprint, gamecontroller); prompt, one short thing the user might say to the assistant next about it, in the first person (such as \"What's new with the Leafs?\" or \"Play more Fleetwood Mac\"). Use only what is in the input; never invent facts. Leave out anything sensitive (health, money, passwords, intimate details).";
const CONCEPT_SCHEMA = {
  type: "object",
  properties: {
    concepts: {
      type: "array",
      items: {
        type: "object",
        properties: {
          label: { type: "string" }, sources: { type: "array", items: { type: "integer" } },
          image: { type: "string" }, symbol: { type: "string" }, prompt: { type: "string" },
        },
        required: ["label", "sources", "image", "symbol", "prompt"],
        additionalProperties: false,
      },
    },
  },
  required: ["concepts"],
  additionalProperties: false,
};
const MAX_CONCEPT_LINES = 48;
// Their pictures (the app's MemoryImages): one per concept, made once and kept on the phone.
const IMAGE_MODEL = "gpt-image-2.6-flare";
const IMAGES_URL = "https://api.openai.com/v1/images/generations";
const MAX_IMAGE_SUBJECT = 200;
// The app's MemoryImages.prompt, word for word (MemoryConceptsTests checks).
const imagePrompt = (subject) => `A single ${subject}, as a small simplified sculpture in unglazed matte porcelain, warm white with one muted accent ` +
  "colour (terracotta, sage, indigo or ochre). Lit by a low warm afternoon sun from the upper left: " +
  "soft cream highlights, cool periwinkle-violet shadows, a thin warm rim on the lit edge. Calm, " +
  "slightly hazy air, like an object in a painted anime sky. No gloss, no outline. Isolated on a fully " +
  "transparent background: no backdrop, no floor, no cast shadow, no cloud, no circle or frame. No text, " +
  "letters, logos or faces.";
const MAX_CONCEPT_LINE = 400;

// Saved apps (the app's MiniAppRefresher): a live app's page remade with fresh data.
const REFRESH_MODEL = "gpt-6.1-terra";
// Kept the same as the app's MiniAppRefresher.instructions.
const REFRESH_INSTRUCTIONS =
  "You update a small app saved on the user's phone: one self-contained HTML page. You get the " +
  "request it answers, the current time and the page. Look up fresh data for the request on the " +
  "web, then reply with the complete updated HTML document only, no commentary or code fences: " +
  "keep the layout, style, features and any localStorage keys, and change only the data and " +
  "dates. If you can't find fresh data, return the page unchanged.";
export const REFRESH_DAILY = 40;
const MAX_REFRESH_REQUEST = 300;
const MAX_REFRESH_HTML = 30000;
const MAX_REFRESH_NOW = 120;

export default {
  async fetch(request, env, ctx) {
    return handle(request, env, fetch, ctx);
  },
};

/** The whole worker, with `upstream` standing in for fetch and `ctx` for the Worker's
 * execution context (tests pass fakes). */
export async function handle(request, env, upstream, ctx = { waitUntil: () => {} }) {
  const url = new URL(request.url);
  // The app opens a connection ahead of a call with a HEAD request: answer it cheaply.
  if (request.method === "HEAD") return new Response(null, { status: 204 });
  if (url.pathname === "/health") return json(200, { ok: true });
  // The app checks a code before saving it: same answers as a call, but OpenAI isn't asked
  // and nothing is counted.
  if (url.pathname === "/v1/check" && request.method === "POST") {
    const code = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "").trim();
    if (!code) return error(401, "missing_code", PROBLEMS.invalid_code);
    const check = await checkCode(code, env);
    if (check.problem) return error(401, check.problem, PROBLEMS[check.problem]);
    return json(200, { ok: true, name: check.name });
  }
  if (url.pathname === "/v1/memory/summarize" && request.method === "POST") {
    return summarize(request, env, upstream, ctx);
  }
  if (url.pathname === "/v1/memory/concepts" && request.method === "POST") {
    return concepts(request, env, upstream, ctx);
  }
  if (url.pathname === "/v1/memory/image" && request.method === "POST") {
    return memoryImage(request, env, upstream, ctx);
  }
  if (url.pathname === "/v1/apps/refresh" && request.method === "POST") {
    return refreshApp(request, env, upstream, ctx);
  }
  if (url.pathname === "/v1/usage" && request.method === "POST") {
    return reportUsage(request, env, ctx);
  }
  if (url.pathname === "/v1/feedback" && request.method === "POST") {
    return saveFeedback(request, env);
  }
  if (url.pathname === "/v1/admin/summary" && request.method === "GET") {
    return adminSummary(request, env, url);
  }
  if (url.pathname !== "/v1/live/sessions") return error(404, "not_found", "Unknown path.");
  if (request.method !== "POST") return error(405, "method_not_allowed", "Use POST.");

  // Each step's time goes back in a Server-Timing header, so the app's log shows where the
  // server's share of a call's set-up went (the code itself is never logged).
  const timing = new Timing();
  const code = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!code) return error(401, "missing_code", "Enter your invite code in Settings.");
  const check = await timing.step("code", checkCode(code, env));
  if (check.problem) return error(401, check.problem, PROBLEMS[check.problem]);
  const name = check.name;

  const text = await request.text();
  if (text.length > MAX_BODY_BYTES) return error(413, "too_large", "Request too large.");
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    return error(400, "bad_json", "Request body isn't JSON.");
  }
  const problem = checkSession(body, env);
  if (problem) return error(400, "not_allowed", problem);

  const day = new Date().toISOString().slice(0, 10);
  const perCode = Number(env.DAILY_CALLS || 40);
  const overall = Number(env.GLOBAL_DAILY_CALLS || 300);
  const codeKey = `count:${day}:${name}`;
  const allKey = `count:${day}:all`;

  // Recordings stay off whatever the client asks.
  body.session.store = false;
  // OpenAI sets up the call while the counts are read; over the limit, the answer is held
  // back, so the phone can't connect and no audio is used.
  const safetyId = (await sha256(name)).slice(0, 32);
  const counts = timing.step("limits", Promise.all([count(env, codeKey), count(env, allKey)]));
  const [response, [codeCount, allCount]] = await Promise.all([
    timing.step("openai", upstream(OPENAI_URL, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${env.OPENAI_API_KEY}`,
        "Content-Type": "application/json",
        // Lets OpenAI tell users apart for abuse handling without learning who they are.
        "OpenAI-Safety-Identifier": safetyId,
      },
      body: JSON.stringify(body),
    })),
    counts,
  ]);
  if (codeCount >= perCode) return error(429, "daily_limit", "You've used today's calls.");
  if (allCount >= overall) return error(429, "global_limit", "Out of calls for today.");
  // The writes run after the reply is sent (they took 195-345 ms, all of it on the call's
  // set-up). Two calls at the same moment can then both pass the limit; that's acceptable.
  if (response.ok) {
    const ttl = { expirationTtl: 3 * 24 * 3600 };
    ctx.waitUntil(Promise.all([
      env.USAGE.put(codeKey, String(codeCount + 1), ttl),
      env.USAGE.put(allKey, String(allCount + 1), ttl),
      addStats(env, name, { calls: 1 }, { build: appBuild(request) }),
    ]));
  }
  const headers = new Headers({ "Content-Type": response.headers.get("Content-Type") || "application/json" });
  for (const header of ["x-request-id", "openai-processing-ms"]) {
    const value = response.headers.get(header);
    if (value) headers.set(header, value);
  }
  const colo = request.cf && request.cf.colo;
  headers.set("Server-Timing", timing.header(colo));
  console.log(JSON.stringify({ status: response.status, colo, ms: timing.steps }));
  return new Response(response.body, { status: response.status, headers });
}

/** One line of the assistant's memory from up to 16 lines (see the app's MemoryJob). Only the lines
 * come from the app; the prompt and model are fixed here. Nothing is stored or logged. */
async function summarize(request, env, upstream, ctx) {
  const code = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!code) return error(401, "missing_code", PROBLEMS.invalid_code);
  const check = await checkCode(code, env);
  if (check.problem) return error(401, check.problem, PROBLEMS[check.problem]);
  let lines;
  try {
    lines = (await request.json()).lines;
  } catch {
    return error(400, "bad_json", "Request body isn't JSON.");
  }
  if (!Array.isArray(lines) || lines.length === 0 || lines.length > MAX_SUMMARY_LINES ||
      !lines.every((line) => typeof line === "string" && line.length <= MAX_SUMMARY_LINE)) {
    return error(400, "not_allowed", `Send 1 to ${MAX_SUMMARY_LINES} lines of at most ${MAX_SUMMARY_LINE} characters.`);
  }
  const key = `summaries:${new Date().toISOString().slice(0, 10)}:${check.name}`;
  const used = await count(env, key);
  if (used >= Number(env.DAILY_SUMMARIES || 200)) return error(429, "daily_limit", "Enough summaries for today.");
  // A line over the limit is sent back with "too long" and written again (as OptMem does), never cut.
  const input = [{ role: "user", content: lines.join("\n") }];
  let text = "";
  const tokens = { summaries: 1, summary_input_tokens: 0, summary_output_tokens: 0 };
  for (let attempt = 0; attempt < SUMMARY_TRIES; attempt++) {
    const response = await upstream(RESPONSES_URL, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${env.OPENAI_API_KEY}`,
        "Content-Type": "application/json",
        "OpenAI-Safety-Identifier": (await sha256(check.name)).slice(0, 32),
      },
      body: JSON.stringify({
        model: SUMMARY_MODEL, instructions: SUMMARY_INSTRUCTIONS, input,
        store: false, max_output_tokens: 2000, reasoning: { effort: SUMMARY_EFFORT },
      }),
    });
    if (!response.ok) return error(502, "upstream", `OpenAI answered ${response.status}.`);
    const reply = await response.json();
    tokens.summary_input_tokens += (reply.usage && reply.usage.input_tokens) || 0;
    tokens.summary_output_tokens += (reply.usage && reply.usage.output_tokens) || 0;
    text = (reply.output || []).flatMap((item) => item.content || [])
      .filter((part) => part.type === "output_text").map((part) => part.text).join("").trim();
    if (!text) return error(502, "upstream", "OpenAI sent no text.");
    const bytes = new TextEncoder().encode(text).length;
    if (bytes <= SUMMARY_BYTES) break;
    if (attempt === SUMMARY_TRIES - 1) return error(502, "too_long", "The summary stayed too long.");
    input.push({ role: "assistant", content: text },
      { role: "user", content: `Too long: ${bytes} bytes, limit ${SUMMARY_BYTES}. Accented characters cost 2 bytes. Compress it further.` });
  }
  ctx.waitUntil(Promise.all([
    env.USAGE.put(key, String(used + 1), { expirationTtl: 3 * 24 * 3600 }),
    addStats(env, check.name, tokens, { build: appBuild(request) }),
  ]));
  return json(200, { text });
}

// The bubbles around the orb: the app sends its compressed memory and recent requests, and gets
// back the model's JSON as text. The prompt and schema live here, so a code can't ask for
// anything else.
async function concepts(request, env, upstream, ctx) {
  const code = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!code) return error(401, "missing_code", PROBLEMS.invalid_code);
  const check = await checkCode(code, env);
  if (check.problem) return error(401, check.problem, PROBLEMS[check.problem]);
  let lines;
  try {
    lines = (await request.json()).lines;
  } catch {
    return error(400, "bad_json", "Request body isn't JSON.");
  }
  if (!Array.isArray(lines) || lines.length === 0 || lines.length > MAX_CONCEPT_LINES ||
      !lines.every((line) => typeof line === "string" && line.length <= MAX_CONCEPT_LINE)) {
    return error(400, "not_allowed", `Send 1 to ${MAX_CONCEPT_LINES} lines of at most ${MAX_CONCEPT_LINE} characters.`);
  }
  const key = `concepts:${new Date().toISOString().slice(0, 10)}:${check.name}`;
  const used = await count(env, key);
  if (used >= Number(env.DAILY_CONCEPTS || 24)) return error(429, "daily_limit", "Enough bubbles for today.");
  const response = await upstream(RESPONSES_URL, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${env.OPENAI_API_KEY}`,
      "Content-Type": "application/json",
      "OpenAI-Safety-Identifier": (await sha256(check.name)).slice(0, 32),
    },
    body: JSON.stringify({
      model: SUMMARY_MODEL, instructions: CONCEPT_INSTRUCTIONS, input: lines.join("\n"),
      store: false, max_output_tokens: 2000, reasoning: { effort: CONCEPT_EFFORT },
      text: { format: { type: "json_schema", name: "concepts", strict: true, schema: CONCEPT_SCHEMA } },
    }),
  });
  if (!response.ok) return error(502, "upstream", `OpenAI answered ${response.status}.`);
  const reply = await response.json();
  const text = (reply.output || []).flatMap((item) => item.content || [])
    .filter((part) => part.type === "output_text").map((part) => part.text).join("").trim();
  if (!text) return error(502, "upstream", "OpenAI sent no text.");
  const tokens = { concepts: 1, concept_input_tokens: (reply.usage && reply.usage.input_tokens) || 0,
    concept_output_tokens: (reply.usage && reply.usage.output_tokens) || 0 };
  ctx.waitUntil(Promise.all([
    env.USAGE.put(key, String(used + 1), { expirationTtl: 3 * 24 * 3600 }),
    addStats(env, check.name, tokens, { build: appBuild(request) }),
  ]));
  return json(200, { text });
}

// One bubble picture, in the fixed style, from a short description of what it shows.
async function memoryImage(request, env, upstream, ctx) {
  const code = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!code) return error(401, "missing_code", PROBLEMS.invalid_code);
  const check = await checkCode(code, env);
  if (check.problem) return error(401, check.problem, PROBLEMS[check.problem]);
  let subject;
  try {
    subject = (await request.json()).subject;
  } catch {
    return error(400, "bad_json", "Request body isn't JSON.");
  }
  if (typeof subject !== "string" || !subject.trim() || subject.length > MAX_IMAGE_SUBJECT) {
    return error(400, "not_allowed", `Send a subject of 1 to ${MAX_IMAGE_SUBJECT} characters.`);
  }
  const key = `images:${new Date().toISOString().slice(0, 10)}:${check.name}`;
  const used = await count(env, key);
  if (used >= Number(env.DAILY_IMAGES || 36)) return error(429, "daily_limit", "Enough pictures for today.");
  const response = await upstream(IMAGES_URL, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${env.OPENAI_API_KEY}`,
      "Content-Type": "application/json",
      "OpenAI-Safety-Identifier": (await sha256(check.name)).slice(0, 32),
    },
    body: JSON.stringify({
      model: IMAGE_MODEL, prompt: imagePrompt(subject.trim()), size: "1024x1024", quality: "low", n: 1,
      background: "transparent", output_format: "png",
    }),
  });
  if (!response.ok) return error(502, "upstream", `OpenAI answered ${response.status}.`);
  const reply = await response.json();
  const image = reply.data && reply.data[0] && reply.data[0].b64_json;
  if (!image) return error(502, "upstream", "OpenAI sent no picture.");
  const tokens = { images: 1, image_output_tokens: (reply.usage && reply.usage.output_tokens) || 0 };
  ctx.waitUntil(Promise.all([
    env.USAGE.put(key, String(used + 1), { expirationTtl: 3 * 24 * 3600 }),
    addStats(env, check.name, tokens, { build: appBuild(request) }),
  ]));
  return json(200, { image });
}

async function refreshApp(request, env, upstream, ctx) {
  const code = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!code) return error(401, "missing_code", PROBLEMS.invalid_code);
  const check = await checkCode(code, env);
  if (check.problem) return error(401, check.problem, PROBLEMS[check.problem]);
  let body;
  try {
    body = await request.json();
  } catch {
    return error(400, "bad_json", "Request body isn't JSON.");
  }
  const { request: ask, html, now } = body || {};
  if (typeof ask !== "string" || !ask.trim() || ask.length > MAX_REFRESH_REQUEST ||
      typeof html !== "string" || !html.includes("<") || html.length > MAX_REFRESH_HTML ||
      typeof now !== "string" || now.length > MAX_REFRESH_NOW) {
    return error(400, "not_allowed", `Send a request of at most ${MAX_REFRESH_REQUEST} characters, the page (at most ${MAX_REFRESH_HTML}) and the time.`);
  }
  const key = `refreshes:${new Date().toISOString().slice(0, 10)}:${check.name}`;
  const used = await count(env, key);
  if (used >= Number(env.REFRESH_DAILY || REFRESH_DAILY)) return error(429, "daily_limit", "Enough refreshes for today.");
  const response = await upstream(RESPONSES_URL, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${env.OPENAI_API_KEY}`,
      "Content-Type": "application/json",
      "OpenAI-Safety-Identifier": (await sha256(check.name)).slice(0, 32),
    },
    body: JSON.stringify({
      model: REFRESH_MODEL, instructions: REFRESH_INSTRUCTIONS,
      input: `${now}\nRequest: ${ask}\n\nCurrent page:\n${html}`,
      tools: [{ type: "web_search" }], store: false, max_output_tokens: 16000,
    }),
  });
  if (!response.ok) return error(502, "upstream", `OpenAI answered ${response.status}.`);
  const reply = await response.json();
  const text = (reply.output || []).flatMap((item) => item.content || [])
    .filter((part) => part.type === "output_text").map((part) => part.text).join("").trim();
  if (!text) return error(502, "upstream", "OpenAI sent no text.");
  ctx.waitUntil(Promise.all([
    env.USAGE.put(key, String(used + 1), { expirationTtl: 3 * 24 * 3600 }),
    addStats(env, check.name, {
      refreshes: 1,
      refresh_input_tokens: (reply.usage && reply.usage.input_tokens) || 0,
      refresh_output_tokens: (reply.usage && reply.usage.output_tokens) || 0,
    }, { build: appBuild(request) }),
  ]));
  return json(200, { text });
}

// The most one call can report; anything above is cut to this (a call is at most a few hours).
const USAGE_LIMITS = { seconds: 4 * 3600, input_tokens: 5_000_000, cached_tokens: 5_000_000, output_tokens: 500_000 };

/** The app's report at hang-up of what a call used: the voice model's billed seconds and the
 * backend's tokens. Reported by the app, so a changed app could send less; the call limits
 * don't depend on it. */
async function reportUsage(request, env, ctx) {
  const code = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!code) return error(401, "missing_code", PROBLEMS.invalid_code);
  const check = await checkCode(code, env);
  if (check.problem) return error(401, check.problem, PROBLEMS[check.problem]);
  let body;
  try {
    body = await request.json();
  } catch {
    return error(400, "bad_json", "Request body isn't JSON.");
  }
  const add = { reports: 1 };
  for (const [field, limit] of Object.entries(USAGE_LIMITS)) {
    const value = Number(body && body[field]);
    if (!Number.isFinite(value) || value < 0) return error(400, "not_allowed", `${field} must be a number of at least 0.`);
    add[field] = Math.min(value, limit);
  }
  ctx.waitUntil(addStats(env, check.name, add, { build: appBuild(request) }));
  return json(200, { ok: true });
}

export const FEEDBACK_DAILY = 20;
const MAX_FEEDBACK = 2000;
const MAX_WARNINGS = 12;
const MAX_SETTINGS = 24;
const FEEDBACK_DAYS = 365;

/** Feedback a person asked Pixie to send: their words, Pixie's note on what happened, the
 * app's build, the warnings the app was showing and its settings ("Hey Pixie: listening"). Kept a year for review (`scripts/feedback.mjs`); a few a day per person. */
async function saveFeedback(request, env) {
  const code = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!code) return error(401, "missing_code", PROBLEMS.invalid_code);
  const check = await checkCode(code, env);
  if (check.problem) return error(401, check.problem, PROBLEMS[check.problem]);
  let body;
  try {
    body = await request.json();
  } catch {
    return error(400, "bad_json", "Request body isn't JSON.");
  }
  const text = (field, max) => String((body && body[field]) || "").trim().slice(0, max);
  const feedback = text("feedback", MAX_FEEDBACK);
  if (!feedback) return error(400, "not_allowed", "feedback is empty.");
  const at = new Date();
  const countKey = `feedbackcount:${at.toISOString().slice(0, 10)}:${check.name}`;
  const sent = await count(env, countKey);
  if (sent >= FEEDBACK_DAILY) return error(429, "too_much_feedback", "That's a lot of feedback for one day. Try again tomorrow.");
  // What the app was warning about when it was sent ("Weak connection", "Voice note waiting").
  const warnings = (Array.isArray(body?.warnings) ? body.warnings : []).slice(0, MAX_WARNINGS)
    .map((w) => String(w).trim().slice(0, 200)).filter(Boolean);
  // Pixie's own settings at the time ("Hey Pixie: listening", "Call started by: wake_word").
  const settings = (Array.isArray(body?.settings) ? body.settings : []).slice(0, MAX_SETTINGS)
    .map((s) => String(s).trim().slice(0, 120)).filter(Boolean);
  const entry = { at: at.toISOString(), name: check.name, feedback, context: text("context", MAX_FEEDBACK), app: text("app", 200), warnings, settings };
  const id = crypto.randomUUID().slice(0, 8);
  await Promise.all([
    env.USAGE.put(`feedback:${entry.at}:${check.name}:${id}`, JSON.stringify(entry), { expirationTtl: FEEDBACK_DAYS * 24 * 3600 }),
    env.USAGE.put(countKey, String(sent + 1), { expirationTtl: 2 * 24 * 3600 }),
  ]);
  return json(200, { ok: true });
}

/** The app's build from its X-Pixie-Build header ("0.1.0 (202611271426) fae64eb"), or "" from
 * builds made before it was sent. Printable ASCII only, so a stored value can't be odd. */
export function appBuild(request) {
  return (request.headers.get("X-Pixie-Build") || "").replace(/[^\x20-\x7e]/g, "").trim().slice(0, 80);
}

/** Adds to a person's totals for today, and keeps the app build they last used (so
 * scripts/usage.mjs shows who is on which build). Two writes at the same moment can lose one;
 * fine for a rough count. */
export async function addStats(env, name, add, { build = "", day = new Date().toISOString().slice(0, 10) } = {}) {
  const key = `stats:${day}:${name}`;
  let stats = {};
  try {
    stats = JSON.parse((await env.USAGE.get(key)) || "{}");
  } catch {
    stats = {};
  }
  for (const [field, value] of Object.entries(add)) {
    stats[field] = Math.round(((stats[field] || 0) + value) * 10) / 10;
  }
  if (build) stats.build = build;
  await env.USAGE.put(key, JSON.stringify(stats), { expirationTtl: 90 * 24 * 3600 });
}

/** Estimated prices, dollars: the voice model per billed minute and text models per 1M tokens.
 * Null where no price is known yet (shown as "no price" in the admin view); PRICES overrides. */
export const ADMIN_PRICES = {
  voice_minute: 0.05, // gpt-live-1.2 and 1.1, active audio
  lookup: { input: 1.0, cached: 0.05, output: 5.0 }, // gpt-6.1-terra
  refresh: { input: 1.0, output: 5.0 }, // gpt-6.1-terra
  summary: { input: null, output: null }, // gpt-6.2-sol
  concept: { input: null, output: null }, // gpt-6.2-sol
  image: { output: null }, // gpt-image-2.6-flare
};

/** One day's stats for one person in dollars, by part; parts with no price are left out and
 * named in `unpriced`. */
export function costOf(s, prices = ADMIN_PRICES) {
  const parts = {}, unpriced = [];
  const per = (rate, n) => (rate == null ? null : (rate * (n || 0)) / 1e6);
  const add = (part, used, values) => {
    if (!used) return;
    if (values.some((v) => v == null)) { unpriced.push(part); return; }
    parts[part] = (parts[part] || 0) + values.reduce((a, b) => a + b, 0);
  };
  add("voice", s.seconds, [prices.voice_minute == null ? null : (prices.voice_minute * (s.seconds || 0)) / 60]);
  const uncached = Math.max(0, (s.input_tokens || 0) - (s.cached_tokens || 0));
  add("lookups", s.input_tokens || s.output_tokens, [per(prices.lookup.input, uncached), per(prices.lookup.cached, s.cached_tokens), per(prices.lookup.output, s.output_tokens)]);
  add("summaries", s.summaries, [per(prices.summary.input, s.summary_input_tokens), per(prices.summary.output, s.summary_output_tokens)]);
  add("concepts", s.concepts, [per(prices.concept.input, s.concept_input_tokens), per(prices.concept.output, s.concept_output_tokens)]);
  add("pictures", s.images, [per(prices.image.output, s.image_output_tokens)]);
  add("app refreshes", s.refreshes, [per(prices.refresh.input, s.refresh_input_tokens), per(prices.refresh.output, s.refresh_output_tokens)]);
  return { parts, unpriced, total: Object.values(parts).reduce((a, b) => a + b, 0) };
}

async function listKeys(env, prefix) {
  const names = [];
  let cursor;
  do {
    const page = await env.USAGE.list({ prefix, cursor });
    names.push(...page.keys.map((k) => k.name));
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);
  return names;
}

/** The owner's view: each person's usage and estimated cost over the last `days` (default 30,
 * at most 90), cost per day, and the newest feedback (at most 100). */
async function adminSummary(request, env, url) {
  const token = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!env.ADMIN_TOKEN || !token || !sameText(await sha256(token), await sha256(env.ADMIN_TOKEN))) {
    return error(401, "not_admin", "Not allowed.");
  }
  let prices = ADMIN_PRICES;
  try { if (env.PRICES) prices = { ...ADMIN_PRICES, ...JSON.parse(env.PRICES) }; } catch {}
  const days = Math.min(90, Math.max(1, Number(url.searchParams.get("days")) || 30));
  const since = new Date(Date.now() - (days - 1) * 86400_000).toISOString().slice(0, 10);
  const statKeys = (await listKeys(env, "stats:")).filter((k) => k.split(":")[1] >= since).sort();
  const people = {}, daily = {};
  const unpriced = new Set();
  await Promise.all(statKeys.map(async (key) => {
    const [, day, name] = key.split(":");
    let s = {};
    try { s = JSON.parse((await env.USAGE.get(key)) || "{}"); } catch {}
    const cost = costOf(s, prices);
    cost.unpriced.forEach((u) => unpriced.add(u));
    const p = people[name] || (people[name] = { name, cost: 0, parts: {}, calls: 0, minutes: 0, lastDay: "", build: "" });
    p.cost += cost.total;
    for (const [part, v] of Object.entries(cost.parts)) p.parts[part] = (p.parts[part] || 0) + v;
    p.calls += s.calls || 0;
    p.minutes += (s.seconds || 0) / 60;
    if (day >= p.lastDay) { p.lastDay = day; if (s.build) p.build = s.build; }
    daily[day] = (daily[day] || 0) + cost.total;
  }));
  const round = (n) => Math.round(n * 10000) / 10000;
  const list = Object.values(people).map((p) => ({ ...p, cost: round(p.cost), minutes: Math.round(p.minutes * 10) / 10,
    parts: Object.fromEntries(Object.entries(p.parts).map(([k, v]) => [k, round(v)])) }))
    .sort((a, b) => b.cost - a.cost);
  const feedbackKeys = (await listKeys(env, "feedback:")).sort().reverse().slice(0, 100);
  const feedback = (await Promise.all(feedbackKeys.map(async (key) => {
    try { return JSON.parse(await env.USAGE.get(key)); } catch { return null; }
  }))).filter(Boolean);
  return json(200, {
    days, since, prices, unpriced: [...unpriced].sort(),
    total: round(list.reduce((a, p) => a + p.cost, 0)),
    people: list,
    daily: Object.entries(daily).sort().map(([day, cost]) => ({ day, cost: round(cost) })),
    feedback,
  });
}

const PROBLEMS = {
  invalid_code: "That invite code isn't valid.",
  expired_code: "That invite code has expired.",
  revoked_code: "That invite code was turned off.",
};

/** Checks a signed invite code: {name} or {problem}. No storage is read. */
export async function checkCode(code, env) {
  const parts = code.toLowerCase().split("-");
  if (parts.length !== 3) return { problem: "invalid_code" };
  const [name, keyId, signature] = parts;
  let keys;
  try {
    keys = JSON.parse(env.INVITE_KEYS || "{}");
  } catch {
    keys = {};
  }
  if (!keys[keyId]) return { problem: /^\d+$/.test(keyId) ? "expired_code" : "invalid_code" };
  if (!sameText(signature, await sign(keys[keyId], keyId, name))) return { problem: "invalid_code" };
  const revoked = String(env.REVOKED || "").split(",").map((item) => item.trim().toLowerCase());
  if (revoked.includes(name)) return { problem: "revoked_code" };
  return { name };
}

/** A name's signature with one key: 12 base32 characters (60 bits). */
export async function sign(secret, keyId, name) {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${keyId}:${name}`)));
  const alphabet = "0123456789abcdefghjkmnpqrstvwxyz";
  let bits = 0n;
  for (const byte of mac.slice(0, 8)) bits = (bits << 8n) | BigInt(byte);
  let out = "";
  for (let i = 0; i < 12; i++) out += alphabet[Number((bits >> BigInt(59 - i * 5)) & 31n)];
  return out;
}

/** Compares without stopping at the first difference. */
function sameText(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/** Why this session config isn't allowed, or null. Keeps the key to Wake On's own calls. */
export function checkSession(body, env) {
  const session = body && body.session;
  if (!session || typeof session !== "object") return "Missing session.";
  if (!body.transport || body.transport.type !== "webrtc") return "Only WebRTC calls are allowed.";
  const models = list(env.ALLOWED_MODELS, "gpt-live-1.2,gpt-live-1.1,gpt-live-1");
  if (!models.includes(session.model)) return `Model ${session.model} isn't allowed.`;
  const delegation = session.delegation;
  if (delegation) {
    const backend = delegation.responses && delegation.responses.model;
    const backends = list(env.ALLOWED_BACKEND_MODELS, "gpt-6.1-terra,gpt-5.6-terra");
    if (delegation.type !== "responses" || !backends.includes(backend)) {
      return `Backend model ${backend} isn't allowed.`;
    }
  }
  return null;
}

/** Durations of the server's own steps, in ms. (Workers' clock only moves across I/O, which
 * is exactly what these steps are.) */
export class Timing {
  constructor() {
    this.start = Date.now();
    this.steps = {};
  }
  async step(name, promise) {
    const begin = Date.now();
    try {
      return await promise;
    } finally {
      this.steps[name] = Date.now() - begin;
    }
  }
  header(colo) {
    const parts = Object.entries(this.steps).map(([name, ms]) => `${name};dur=${ms}`);
    parts.push(`total;dur=${Date.now() - this.start}`);
    if (colo) parts.push(`colo;desc=${colo}`);
    return parts.join(",");
  }
}

async function count(env, key) {
  return Number((await env.USAGE.get(key)) || 0);
}

function list(value, fallback) {
  return String(value || fallback).split(",").map((item) => item.trim()).filter(Boolean);
}

export async function sha256(text) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function json(status, value) {
  return new Response(JSON.stringify(value), { status, headers: { "Content-Type": "application/json" } });
}

/** Errors in OpenAI's shape, so the app shows the message the same way. */
function error(status, code, message) {
  return json(status, { error: { code, message } });
}
