// Automatic messages by group (feature auto_msgs). See supabase/sql/auto_msgs.sql.
// The timer (x-sync-token), every 15 minutes:
//   POST {mode:'run'}        tags customers into groups and sends the messages that are due, each once per booking
// A manager in the app:
//   POST {mode:'templates'}  sends every WhatsApp message that has no approved template yet to WhatsApp to approve
//   POST {mode:'status'}     which templates WhatsApp approved
//   POST {mode:'test', step_id, to}  sends one message now to a WhatsApp number or an email, with sample words
// The words are the business's own, with {name}, {business}, {date}, {time}, {what}.
// WhatsApp only lets a business start a chat with an approved template, so each message becomes a template once.
// Until it is approved, "WhatsApp, or email" sends the email instead.

import { createClient } from "npm:@supabase/supabase-js@2";

const URL_ = Deno.env.get("SUPABASE_URL")!, ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const RESEND = (Deno.env.get("RESEND_API_KEY") ?? "").trim();
const G = "https://graph.facebook.com/v23.0";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-sync-token", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const escH = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]!));
const VARS = ["name", "business", "date", "time", "what"];

type Due = { step_id: string; flow: string; channel: string; customer_id: string; ref: string; name: string; full_name: string | null; email: string | null; phone: string | null;
  subject: string | null; body: string; wa_template: string | null; wa_params: string[] | null; date: string; time: string; what: string };

async function setting(key: string) {
  const { data } = await admin.from("app_settings").select("value").eq("key", key).maybeSingle();
  try { return JSON.parse(data?.value ?? "{}"); } catch { return {}; }
}
async function featOn(key: string, def: boolean) { const f = await setting("features"); return typeof f[key] === "boolean" ? f[key] : def; }
async function biz() { const n = await setting("acc_names"); return String(n.main || "us").trim(); }
async function wa() {
  const { data } = await admin.rpc("wa_get");
  const l = (data ?? {}) as { phone_id?: string; waba_id?: string; token?: string };
  return { phone: l.phone_id ?? "", waba: l.waba_id ?? "", tok: l.token || (Deno.env.get("WA_TOKEN") ?? "").trim() };
}
async function graph(path: string, tok: string, method = "GET", body?: unknown) {
  const r = await fetch(`${G}/${path}`, { method, headers: { Authorization: `Bearer ${tok}`, ...(body ? { "Content-Type": "application/json" } : {}) }, body: body ? JSON.stringify(body) : undefined });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || j.error) throw new Error(j?.error?.error_user_msg ?? j?.error?.error_data?.details ?? j?.error?.message ?? `WhatsApp said ${r.status}`);
  return j;
}
const fill = (t: string, v: Record<string, string>) => t.replace(/\{(\w+)\}/g, (m, k) => (k in v ? v[k] : m));

// a step's words as a WhatsApp template body: {name} becomes {{1}} and so on, in the order they first appear
function toTemplate(body: string) {
  const params: string[] = [];
  const text = body.replace(/\{(\w+)\}/g, (m, k) => { if (!VARS.includes(k)) return m; let i = params.indexOf(k); if (i < 0) { params.push(k); i = params.length - 1; } return `{{${i + 1}}}`; });
  return { text, params };
}

// is the customer's WhatsApp chat open (they wrote in the last 24 hours)? Then a normal message is free and needs no template.
async function waOpen(phone: string | null) {
  if (!phone) return false;
  const { data } = await admin.from("chats").select("last_in_at").eq("kind", "wa").eq("social_id", phone).order("last_in_at", { ascending: false, nullsFirst: false }).limit(1).maybeSingle();
  const t = data?.last_in_at ? new Date(data.last_in_at).getTime() : 0;
  return t > 0 && Date.now() - t < 24 * 3600e3 - 10 * 60e3;
}
async function sendWa(w: { phone: string; tok: string }, d: Due, v: Record<string, string>, free = false) {
  if (!free && !d.wa_template) throw new Error("This message is not approved by WhatsApp yet.");
  const j = await graph(`${w.phone}/messages`, w.tok, "POST", free
    ? { messaging_product: "whatsapp", to: d.phone, type: "text", text: { preview_url: true, body: fill(d.body, v).slice(0, 4096) } }
    : { messaging_product: "whatsapp", to: d.phone, type: "template",
    template: { name: d.wa_template, language: { code: "en" }, components: (d.wa_params ?? []).length ? [{ type: "body", parameters: (d.wa_params ?? []).map((k) => ({ type: "text", text: String(v[k] ?? "").slice(0, 200) || "-" })) }] : [] },
  });
  const mid = (j.messages?.[0]?.id ?? null) as string | null;
  const { data: r } = await admin.rpc("meta_incoming", { p: { kind: "wa", social_id: d.phone, mid, text: fill(d.body, v), echo: true, name: d.full_name ?? "" } });
  const chat = (r as { chat_id?: string } | null)?.chat_id;
  if (chat && d.customer_id) await admin.from("chats").update({ customer_id: d.customer_id }).eq("id", chat).is("customer_id", null);
}
async function sendEmail(d: Due, v: Record<string, string>, b: string) {
  if (!RESEND) throw new Error("Email is not set up.");
  if (!d.email) throw new Error("No email address.");
  const mf = await setting("mail_from");
  const text = fill(d.body, v);
  const html = `<div style="font-family:Arial,sans-serif;max-width:560px;margin:auto;color:#22201c;line-height:1.6">${text.split(/\n{2,}/).map((p) => `<p>${escH(p).replace(/\n/g, "<br>")}</p>`).join("")}</div>`;
  const subject = fill(d.subject || `A message from ${b}`, v);
  const r = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${RESEND}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from: mf.from || `${b} <hello@app.phuketking.com>`, to: [d.email], reply_to: mf.reply_to || undefined, subject, html, text }) });
  const j = await r.json().catch(() => ({}));
  await admin.from("sent_emails").insert({ customer_id: d.customer_id, to_email: d.email, to_name: d.full_name, subject, body: text, status: r.ok ? "sent" : "failed",
    error: r.ok ? null : (j?.message ?? `Email service said ${r.status}`), resend_id: j?.id ?? null, sent_at: r.ok ? new Date().toISOString() : null, campaign: "auto:" + d.flow });
  if (!r.ok) throw new Error(j?.message ?? `Email service said ${r.status}`);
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
  const body = await req.json().catch(() => ({})) as Record<string, unknown>;
  try {
    if (body.mode === "run") {
      const { data: ok } = await admin.rpc("sync_token_ok", { p_token: req.headers.get("x-sync-token") ?? "" });
      if (ok !== true) return json({ error: "Not allowed." }, 401);
      if (!(await featOn("auto_msgs", false))) return json({ ok: true, off: true });
      const b = await biz(), w = await wa();
      const { data: due, error } = await admin.rpc("auto_due");
      if (error) throw new Error(error.message);
      const out = { sent: 0, failed: 0, free: 0, waiting: 0 };
      // feature auto_thanks_window: thank you messages (after) go on WhatsApp only while the chat is open (free); otherwise by email, or they wait
      const thanksWin = await featOn("auto_thanks_window", false);
      const trig: Record<string, string> = {};
      for (const d of (due ?? []) as Due[]) {
        const v = { name: d.name || "there", business: b, date: d.date, time: d.time, what: d.what };
        const canWa = !!(w.phone && w.tok && d.phone), tries: string[] = [], errs: string[] = [];
        if (!(d.step_id in trig)) { const { data: st } = await admin.from("auto_steps").select("trigger").eq("id", d.step_id).maybeSingle(); trig[d.step_id] = st?.trigger ?? ""; }
        const open = canWa ? await waOpen(d.phone) : false;
        const winOnly = thanksWin && trig[d.step_id] === "after";
        if (winOnly && !open && !(d.channel !== "wa" && d.email)) { out.waiting++; continue; } // tries again on the next run while the thank you is due
        if (d.channel === "wa" || d.channel === "both" || d.channel === "wa_else_email") {
          if (canWa && (open || !winOnly)) { try { await sendWa(w, d, v, open); tries.push(open ? "wa_free" : "wa"); if (open) out.free++; } catch (e) { errs.push("WhatsApp: " + (e as Error).message); } }
          else if (!canWa) errs.push("WhatsApp: no number");
        }
        if (d.channel === "email" || d.channel === "both" || (d.channel === "wa_else_email" && !tries.some((x) => x.startsWith("wa")))) {
          try { await sendEmail(d, v, b); tries.push("email"); } catch (e) { errs.push("Email: " + (e as Error).message); }
        }
        await admin.rpc("auto_sent_mark", { p_step: d.step_id, p_customer: d.customer_id, p_ref: d.ref, p_channel: tries.join("+") || null, p_status: tries.length ? "sent" : "failed", p_error: tries.length ? null : errs.join(". ") });
        if (tries.length) out.sent++; else out.failed++;
      }
      return json({ ok: true, ...out });
    }

    if (!(await manager(req))) return json({ error: "Only a manager can do this." }, 401);
    const w = await wa();
    if (body.mode === "templates") {
      if (!w.waba || !w.tok) return json({ error: "Connect WhatsApp first." });
      const { data: steps } = await admin.from("auto_steps").select("id,trigger,body,wa_template,flow_id").is("wa_template", null);
      let made = 0; const errs: string[] = []; const b = await biz();
      for (const s of (steps ?? []) as { id: string; trigger: string; body: string }[]) {
        if (!s.body.trim()) continue;
        const t = toTemplate(s.body), name = `auto_${s.trigger}_${s.id.replace(/-/g, "").slice(0, 10)}`;
        const sample: Record<string, string> = { name: "Sam", business: b, date: "Monday 5 January", time: "16:00", what: "private" };
        try {
          await graph(`${w.waba}/message_templates`, w.tok, "POST", { name, language: "en", category: s.trigger === "after" ? "MARKETING" : "UTILITY",
            components: [{ type: "BODY", text: t.text, ...(t.params.length ? { example: { body_text: [t.params.map((k) => sample[k])] } } : {}) }] });
        } catch (e) { if (!/already exists|duplicate/i.test((e as Error).message)) { errs.push((e as Error).message); continue; } }
        await admin.rpc("auto_step_template", { p_step: s.id, p_name: name, p_params: t.params });
        made++;
      }
      return json({ ok: true, made, errors: errs });
    }
    if (body.mode === "status") {
      if (!w.waba || !w.tok) return json({ ok: true, list: {} });
      const j = await graph(`${w.waba}/message_templates?fields=name,status,rejected_reason&limit=200`, w.tok);
      const list: Record<string, string> = {};
      for (const t of j.data ?? []) if (String(t.name).startsWith("auto_")) list[t.name] = t.status + (t.rejected_reason && t.rejected_reason !== "NONE" ? ": " + t.rejected_reason : "");
      return json({ ok: true, list });
    }
    if (body.mode === "test") {
      const { data: s } = await admin.from("auto_steps").select("id,subject,body,wa_template,wa_params,flow_id").eq("id", String(body.step_id ?? "")).maybeSingle();
      if (!s) return json({ error: "Save the message first." });
      const to = String(body.to ?? "").trim(), b = await biz();
      const v = { name: "Sam", business: b, date: "Monday 5 January", time: "16:00", what: "private" };
      const d = { ...s, flow: "test", channel: "", customer_id: null, ref: "", name: "Sam", full_name: null, email: to.includes("@") ? to : null, phone: null, date: v.date, time: v.time, what: v.what } as unknown as Due;
      if (to.includes("@")) { await sendEmail(d, v, b); return json({ ok: true, by: "email" }); }
      let n = to.replace(/\D/g, ""); if (n.startsWith("00")) n = n.slice(2);
      if (n.length < 8 || !to.trim().startsWith("+") && !to.trim().startsWith("00")) return json({ error: "Type a WhatsApp number with the country code, or an email." });
      d.phone = n; await sendWa(w, d, v); return json({ ok: true, by: "whatsapp" });
    }
    return json({ error: "Unknown request." }, 400);
  } catch (e) { return json({ error: (e as Error).message }); }
});
