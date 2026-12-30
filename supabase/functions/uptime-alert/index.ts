// Uptime alert: the app's watchdogs call this when the app stops answering, when it was restarted, and when it is back.
//   {what:'down'|'up'}            from the watchdog job in another database (checks every 5 minutes)
//   {what:'restarted'|'still_down'} from the GitHub watchdog that restarts the project when it is stuck
// It emails the business (ALERT_TO, else the reply-to address) and, when app_settings key 'uptime_alert' has {"wa":["<number>", ...]} (up to 5),
// sends a WhatsApp from the business number (approved template 'app_alert'). The WhatsApp texts are fixed: callers cannot put words in them.
// At most one of each kind every 30 minutes. It must work when the data service is stuck, so it reads the database directly (SUPABASE_DB_URL), never through the REST API.
//   {mode:'template'} asks WhatsApp to create the 'app_alert' template; {mode:'status'} says if it is approved; {mode:'test'} sends a test WhatsApp to the alert number.
import postgres from "npm:postgres@3.4.4";

const RESEND = () => (Deno.env.get("RESEND_API_KEY") ?? "").trim();
const TO = () => (Deno.env.get("ALERT_TO") ?? "").trim() || "hello@phuketking.com";
const FROM = () => (Deno.env.get("ALERT_FROM") ?? "").trim() || "App watchdog <hello@app.phuketking.com>";
const WA_TOKEN = () => (Deno.env.get("WA_TOKEN") ?? "").trim();
const G = "https://graph.facebook.com/v23.0";
const TPL = "app_alert";
const last: Record<string, number> = {};
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });

// what the business set up, read straight from Postgres (works when the REST API is down)
async function setup() {
  const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 1, connect_timeout: 10, idle_timeout: 2 });
  try {
    const [w] = await sql`select phone_id, waba_id, token from private.wa_link limit 1`;
    const [a] = await sql`select value from public.app_settings where key = 'uptime_alert'`;
    const [n] = await sql`select value from public.app_settings where key = 'acc_names'`;
    let to: string[] = [], biz = "your business";
    try { const w = JSON.parse(a?.value ?? "{}").wa; to = (Array.isArray(w) ? w : [w]).map((x) => String(x ?? "").replace(/\D/g, "")).filter(Boolean)
      .map((x) => x.startsWith("00") ? x.slice(2) : x.startsWith("0") ? "66" + x.slice(1) : x).filter((x) => x.length >= 8).slice(0, 5); } catch { /* none */ }
    try { biz = String(JSON.parse(n?.value ?? "{}").main || biz).trim(); } catch { /* default */ }
    return { phone: w?.phone_id ?? "", waba: w?.waba_id ?? "", tok: (w?.token || WA_TOKEN()) as string, to, biz };
  } finally { await sql.end({ timeout: 2 }).catch(() => {}); }
}

async function graph(path: string, tok: string, method = "GET", body?: unknown) {
  const r = await fetch(`${G}/${path}`, { method, headers: { Authorization: `Bearer ${tok}`, ...(body ? { "Content-Type": "application/json" } : {}) }, body: body ? JSON.stringify(body) : undefined });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || j.error) throw new Error(j?.error?.error_user_msg ?? j?.error?.message ?? `WhatsApp said ${r.status}`);
  return j;
}

const bkk = () => new Date().toLocaleString("en-GB", { timeZone: "Asia/Bangkok", hour: "2-digit", minute: "2-digit", day: "numeric", month: "short" });
const WA_TEXT: Record<string, () => string> = {
  down: () => `The app stopped answering (${bkk()} Thailand time). The watchdog will try to restart it within a few minutes.`,
  restarted: () => `The app was stuck and has been restarted automatically (${bkk()} Thailand time). It is working again, nothing to do.`,
  still_down: () => `The app was restarted but is still not answering (${bkk()} Thailand time). Please open the Supabase dashboard and restart the project.`,
  up: () => `The app is answering normally again (${bkk()} Thailand time).`,
  test: () => `Test message: WhatsApp alerts are set up (${bkk()} Thailand time).`,
};

async function sendWa(kind: string) {
  const s = await setup();
  if (!s.to.length || !s.phone || !s.tok) return { wa: "not set up" };
  const text = WA_TEXT[kind]();
  const res = await Promise.all(s.to.map((to) => graph(`${s.phone}/messages`, s.tok, "POST", {
      messaging_product: "whatsapp", to, type: "template",
      template: { name: TPL, language: { code: "en" }, components: [{ type: "body", parameters: [s.biz.slice(0, 60), text].map((t) => ({ type: "text", text: t })) }] },
    }).then(() => "sent", (e) => (e as Error).message)));
  return { wa: res };
}

Deno.serve(async (req) => {
  const b = await req.json().catch(() => ({}));

  if (b.mode === "template" || b.mode === "status") {
    const s = await setup();
    if (!s.waba || !s.tok) return json({ error: "WhatsApp is not connected." });
    if (b.mode === "template") {
      try {
        await graph(`${s.waba}/message_templates`, s.tok, "POST", {
          name: TPL, language: "en", category: "UTILITY",
          components: [{ type: "BODY", text: "Automatic alert from the booking app of {{1}}: {{2}} This message was sent by the app watchdog, no reply needed.",
            example: { body_text: [[s.biz, "The app stopped answering at 03:05 and was restarted. It is working again at 03:12."]] } }],
        });
      } catch (e) { if (!/already exists|duplicate/i.test((e as Error).message)) return json({ error: (e as Error).message }); }
      return json({ ok: true });
    }
    const j = await graph(`${s.waba}/message_templates?name=${TPL}&fields=name,status,language,rejected_reason`, s.tok).catch((e) => ({ error: (e as Error).message }));
    const t = ((j as { data?: { status: string; rejected_reason?: string }[] }).data ?? [])[0];
    return json({ ok: true, status: t?.status ?? "MISSING", reason: t?.rejected_reason ?? (j as { error?: string }).error ?? null, alert_numbers: s.to.length });
  }

  const what = b.mode === "test" ? "test" : (["up", "restarted", "still_down"].includes(b.what) ? b.what : "down");
  if (Date.now() - (last[what] ?? 0) < 30 * 60e3) return json({ ok: true, skipped: true });
  last[what] = Date.now();
  if (what === "test") return json({ ok: true, ...(await sendWa("test")) });

  const detail = String(b.detail ?? "").replace(/[<>]/g, "").slice(0, 300);
  const subject = { down: "The app is not answering", up: "The app is working again", restarted: "The app was restarted automatically", still_down: "The app is still down after a restart" }[what as string]!;
  const text = {
    down: `The app's server stopped answering (checked every 5 minutes, failed twice in a row).\n\n${detail}\n\nThe GitHub watchdog restarts it automatically when it is stuck. If you get no "restarted" or "working again" message within 15 minutes: open supabase.com/dashboard, open the project, Project Settings, General, Restart project.`,
    up: `The app is answering normally again.\n\n${detail}`,
    restarted: `The app's data service was stuck, so the watchdog restarted the project. It is answering again.\n\n${detail}`,
    still_down: `The watchdog restarted the project but the app is still not answering.\n\n${detail}\n\nWhat to do: open supabase.com/dashboard, open the project, Project Settings, General, Restart project, or contact Supabase support.`,
  }[what as string]!;

  const [wa, mail] = await Promise.all([
    sendWa(what),
    RESEND()
      ? fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${RESEND()}`, "Content-Type": "application/json" }, body: JSON.stringify({ from: FROM(), to: [TO()], subject, text }) }).then((r) => r.status).catch(() => 0)
      : Promise.resolve(0),
  ]);
  return json({ ok: true, email: mail, ...wa });
});
