// WhatsApp reminders before a booking (feature wa_reminders). See supabase/sql/wa_reminders.sql.
// The timer (x-sync-token), every 5 minutes:
//   POST {mode:'run'}         sends the reminders that are due, each once, and puts each one in the customer's WhatsApp chat
// A manager in the app (signed in):
//   POST {mode:'template'}    asks Meta to create the reminder message template (WhatsApp checks it, usually within minutes to a day)
//   POST {mode:'status'}      is the template approved yet
//   POST {mode:'test', to}    sends the reminder to one number now, to try it
// WhatsApp only lets a business start a chat with an approved template. The template has four values:
//   {{1}} first name, {{2}} what is booked, {{3}} business name, {{4}} time.

import { createClient } from "npm:@supabase/supabase-js@2";

const URL_ = Deno.env.get("SUPABASE_URL")!, ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const G = "https://graph.facebook.com/v23.0";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-sync-token", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

type Cfg = { minutes: number; kinds: string[]; template: string; lang: string; cc: string; what: string };
type Due = { kind: string; id: string; to: string | null; name: string; full_name: string | null; what: string; time: string; customer_id: string | null };

async function featOn(key: string, def: boolean) {
  const { data } = await admin.from("app_settings").select("value").eq("key", "features").maybeSingle();
  try { const f = JSON.parse(data?.value ?? "{}"); return typeof f[key] === "boolean" ? f[key] : def; } catch { return def; }
}
async function cfg(): Promise<Cfg> {
  const { data } = await admin.from("app_settings").select("value").eq("key", "wa_remind").maybeSingle();
  let c: Partial<Cfg> = {}; try { c = JSON.parse(data?.value ?? "{}"); } catch { /* defaults */ }
  return { minutes: 60, kinds: ["private", "class"], template: "booking_reminder", lang: "en", cc: "66", what: "private lesson", ...c };
}
async function wa() {
  const { data } = await admin.rpc("wa_get");
  const l = (data ?? {}) as { phone_id?: string; waba_id?: string; token?: string };
  return { phone: l.phone_id ?? "", waba: l.waba_id ?? "", tok: l.token || (Deno.env.get("WA_TOKEN") ?? "").trim() };
}
async function biz() {
  const { data } = await admin.from("app_settings").select("value").eq("key", "acc_names").maybeSingle();
  try { const n = JSON.parse(data?.value ?? "{}"); return String(n.main || "us").trim(); } catch { return "us"; }
}
async function graph(path: string, tok: string, method = "GET", body?: unknown) {
  const r = await fetch(`${G}/${path}`, { method, headers: { Authorization: `Bearer ${tok}`, ...(body ? { "Content-Type": "application/json" } : {}) }, body: body ? JSON.stringify(body) : undefined });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || j.error) throw new Error(j?.error?.error_user_msg ?? j?.error?.error_data?.details ?? j?.error?.message ?? `WhatsApp said ${r.status}`);
  return j;
}
// the reminder as the customer reads it (the same words as the template), kept in their chat
const words = (d: { name: string; what: string; time: string }, b: string) =>
  `Hi ${d.name || "there"}, a reminder of your ${d.what} at ${b} today at ${d.time}. See you soon. If you need to change anything, just reply here.`;

async function sendOne(w: { phone: string; tok: string }, c: Cfg, b: string, d: { to: string; name: string; what: string; time: string }) {
  const j = await graph(`${w.phone}/messages`, w.tok, "POST", {
    messaging_product: "whatsapp", to: d.to, type: "template",
    template: { name: c.template, language: { code: c.lang }, components: [{ type: "body", parameters: [d.name || "there", d.what, b, d.time].map((t) => ({ type: "text", text: String(t).slice(0, 60) })) }] },
  });
  return (j.messages?.[0]?.id ?? null) as string | null;
}

async function manager(req: Request) {
  const user = createClient(URL_, ANON, { global: { headers: { Authorization: req.headers.get("authorization") ?? "" } }, auth: { persistSession: false } });
  const { data } = await user.auth.getUser();
  if (!data?.user) return false;
  const { data: s } = await admin.from("staff").select("role").eq("user_id", data.user.id).eq("active", true).maybeSingle();
  return s?.role === "manager";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST" }, 405);
  const b = await req.json().catch(() => ({})) as Record<string, unknown>;
  try {
    if (b.mode === "run") {
      const { data: ok } = await admin.rpc("sync_token_ok", { p_token: req.headers.get("x-sync-token") ?? "" });
      if (ok !== true) return json({ error: "Not allowed." }, 401);
      if (!(await featOn("wa_reminders", false))) return json({ ok: true, off: true });
      const w = await wa(); if (!w.phone || !w.tok) return json({ ok: true, no_whatsapp: true });
      const c = await cfg(), name = await biz();
      const { data: due } = await admin.rpc("wa_remind_due");
      const out = { sent: 0, failed: 0, no_number: 0 };
      for (const d of (due ?? []) as Due[]) {
        if (!d.to) { await admin.rpc("wa_remind_done", { p_kind: d.kind, p_id: d.id, p_status: "no_number" }); out.no_number++; continue; }
        try {
          const mid = await sendOne(w, c, name, { to: d.to, name: d.name, what: d.what, time: d.time });
          await admin.rpc("wa_remind_done", { p_kind: d.kind, p_id: d.id, p_status: "sent", p_to: d.to, p_mid: mid });
          // into their WhatsApp chat, linked to the customer
          const { data: r } = await admin.rpc("meta_incoming", { p: { kind: "wa", social_id: d.to, mid, text: words(d, name), echo: true, name: d.full_name ?? "" } });
          const chat = (r as { chat_id?: string } | null)?.chat_id;
          if (chat && d.customer_id) await admin.from("chats").update({ customer_id: d.customer_id }).eq("id", chat).is("customer_id", null);
          out.sent++;
        } catch (e) {
          const m = (e as Error).message;
          // the reminder message is not approved yet (or was renamed): keep the booking for the next run instead of giving up on it
          if (/template|132001|132000|132005|132007|132015|132016/i.test(m)) { out.failed++; return json({ ok: true, waiting_for_template: m, ...out }); }
          await admin.rpc("wa_remind_done", { p_kind: d.kind, p_id: d.id, p_status: "failed", p_error: m, p_to: d.to });
          out.failed++;
        }
      }
      return json({ ok: true, ...out });
    }

    if (!(await manager(req))) return json({ error: "Only a manager can do this." }, 401);
    const w = await wa(); if (!w.phone || !w.waba || !w.tok) return json({ error: "Connect WhatsApp first (Messages, Channels and settings)." });
    const c = await cfg();
    if (b.mode === "template") {
      const name = await biz();
      try {
        await graph(`${w.waba}/message_templates`, w.tok, "POST", {
          name: c.template, language: c.lang, category: "UTILITY",
          components: [{ type: "BODY", text: "Hi {{1}}, a reminder of your {{2}} at {{3}} today at {{4}}. See you soon. If you need to change anything, just reply here.",
            example: { body_text: [["Sam", "private lesson", name, "16:00"]] } }],
        });
      } catch (e) { if (!/already exists|duplicate/i.test((e as Error).message)) throw e; }
      return json({ ok: true });
    }
    if (b.mode === "status") {
      const j = await graph(`${w.waba}/message_templates?name=${encodeURIComponent(c.template)}&fields=name,status,language,rejected_reason`, w.tok);
      const t = (j.data ?? []).find((x: { language?: string }) => x.language === c.lang) ?? (j.data ?? [])[0];
      return json({ ok: true, status: t?.status ?? "MISSING", reason: t?.rejected_reason ?? null });
    }
    if (b.mode === "test") {
      let to = String(b.to ?? "").replace(/\D/g, "");
      if (to.startsWith("00")) to = to.slice(2); else if (to.startsWith("0")) to = (c.cc || "66") + to.slice(1);
      if (to.length < 8) return json({ error: "Type a WhatsApp number." });
      const mid = await sendOne(w, c, await biz(), { to, name: "there", what: c.what, time: "16:00" });
      return json({ ok: true, mid });
    }
    return json({ error: "Unknown request." }, 400);
  } catch (e) { return json({ error: (e as Error).message }); }
});
