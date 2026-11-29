// Gift voucher emails (feature gift_vouchers). Called by the database (x-sync-token) when a gift is paid, and from the app (Send again).
// POST {mode:'mail', id}: emails the voucher to the buyer and, when they gave it, to the person it is for.
// The look: a dark card with gold lines, the business logo, the package, who it is for, the number and the date it must be used by.
import { createClient } from "npm:@supabase/supabase-js@2";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const RESEND = (Deno.env.get("RESEND_API_KEY") ?? "").trim();
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
const esc = (s: unknown) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
const longDay = (d: string) => new Date(d + "T00:00:00Z").toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric", timeZone: "UTC" });

type V = { code: string; package: string; to_name: string; to_email: string | null; buyer_name: string; buyer_email: string; message: string | null; valid_until: string;
  status: string; biz: string; detail: string | null; contact: Record<string, string>; card: Record<string, string> };

function voucherHtml(v: V, forBuyer: boolean) {
  const GOLD = "#C9A35B", INK = "#F6ECD8", SOFT = "#CFC5B0", BG = "#0F1A12";
  const logo = v.card?.logo ? `<img src="${esc(v.card.logo)}" alt="${esc(v.biz)}" width="84" height="84" style="display:block;margin:0 auto 14px;border-radius:12px">` : "";
  const contact = [v.contact?.phone, v.contact?.email].filter(Boolean).map(esc).join(" &middot; ");
  const intro = forBuyer
    ? `Thank you for your gift. Here is the voucher for ${esc(v.to_name)}${v.to_email ? `, and we have emailed it to them too` : ``}. Print it or forward this email.`
    : `${esc(v.buyer_name)} has sent you a gift.`;
  const html = `<!doctype html><html><body style="margin:0;padding:0;background:#EDE7DC;font-family:Georgia,'Times New Roman',serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#EDE7DC"><tr><td align="center" style="padding:24px 12px">
<p style="max-width:600px;margin:0 auto 14px;font-family:Arial,sans-serif;font-size:15px;line-height:1.5;color:#3a3a3a;text-align:left">${intro}</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:600px;background:${BG};border-radius:6px">
<tr><td style="padding:10px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="border:1px solid ${GOLD}"><tr><td style="padding:30px 28px 26px;text-align:center">
${logo}
<p style="margin:0 0 6px;font-family:Arial,sans-serif;font-size:11px;letter-spacing:4px;text-transform:uppercase;color:${GOLD}">Gift voucher</p>
<p style="margin:0 0 4px;font-size:15px;color:${SOFT};font-style:italic">${esc(v.biz)}</p>
<h1 style="margin:14px 0 8px;font-size:32px;line-height:1.15;font-weight:normal;color:${INK}">${esc(v.package)}</h1>
${v.detail ? `<p style="margin:0 0 16px;font-family:Arial,sans-serif;font-size:13px;color:${SOFT}">${esc(v.detail)}</p>` : ``}
<p style="margin:18px 0 4px;font-family:Arial,sans-serif;font-size:11px;letter-spacing:3px;text-transform:uppercase;color:${GOLD}">For</p>
<p style="margin:0 0 4px;font-size:24px;color:${INK}">${esc(v.to_name)}</p>
<p style="margin:0 0 18px;font-family:Arial,sans-serif;font-size:13px;color:${SOFT}">From ${esc(v.buyer_name)}</p>
${v.message ? `<p style="margin:0 auto 20px;max-width:440px;font-size:17px;line-height:1.5;font-style:italic;color:${INK}">&ldquo;${esc(v.message)}&rdquo;</p>` : ``}
<table role="presentation" cellpadding="0" cellspacing="0" style="margin:6px auto 0"><tr>
<td style="padding:10px 22px;border-top:1px solid ${GOLD};border-bottom:1px solid ${GOLD};text-align:center">
<span style="display:block;font-family:Arial,sans-serif;font-size:10px;letter-spacing:3px;text-transform:uppercase;color:${GOLD}">Voucher number</span>
<span style="display:block;font-size:26px;letter-spacing:2px;color:${INK}">${esc(v.code)}</span></td>
<td style="width:14px"></td>
<td style="padding:10px 22px;border-top:1px solid ${GOLD};border-bottom:1px solid ${GOLD};text-align:center">
<span style="display:block;font-family:Arial,sans-serif;font-size:10px;letter-spacing:3px;text-transform:uppercase;color:${GOLD}">Use by</span>
<span style="display:block;font-size:20px;color:${INK}">${esc(longDay(v.valid_until))}</span></td></tr></table>
<p style="margin:22px 0 0;font-family:Arial,sans-serif;font-size:12px;line-height:1.6;color:${SOFT}">Show this voucher at reception to start. It must be used by ${esc(longDay(v.valid_until))}. Not exchangeable for cash.${contact ? `<br>${contact}` : ``}</p>
</td></tr></table></td></tr></table>
</td></tr></table></body></html>`;
  const text = `${forBuyer ? `Thank you for your gift. Here is the voucher for ${v.to_name}.` : `${v.buyer_name} has sent you a gift.`}

GIFT VOUCHER, ${v.biz}
${v.package}${v.detail ? `\n${v.detail}` : ""}
For: ${v.to_name}
From: ${v.buyer_name}${v.message ? `\n"${v.message}"` : ""}
Voucher number: ${v.code}
Use by: ${longDay(v.valid_until)}

Show this voucher at reception to start. Not exchangeable for cash.${contact ? `\n${[v.contact?.phone, v.contact?.email].filter(Boolean).join(", ")}` : ""}`;
  return { html, text };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);
  const { data: ok } = await admin.rpc("sync_token_ok", { p_token: req.headers.get("x-sync-token") ?? "" });
  if (ok !== true) return json({ error: "Not allowed." }, 401);
  const b = await req.json().catch(() => ({}));
  const id = String(b.id ?? "");
  if (b.mode !== "mail" || !/^[0-9a-f-]{36}$/i.test(id)) return json({ error: "Bad request." }, 400);
  const { data: v } = await admin.rpc("voucher_for_mail", { p_id: id });
  if (!v) return json({ error: "Voucher not found." }, 404);
  const vv = v as V;
  if (!RESEND) { await admin.rpc("voucher_mailed", { p_id: id, p_error: "Email sending is not set up (RESEND_API_KEY)." }); return json({ error: "No email key." }); }
  const { data: ws } = await admin.from("app_settings").select("value").eq("key", "welcome_email").maybeSingle();
  let s: { from?: string; reply_to?: string } = {}; try { s = JSON.parse(ws?.value ?? "{}"); } catch { /* defaults */ }
  const from = s.from || Deno.env.get("MAIL_FROM") || `${vv.biz} <hello@app.phuketking.com>`;
  const sendTo = async (to: string, forBuyer: boolean) => {
    const m = voucherHtml(vv, forBuyer);
    const subject = forBuyer ? `Your gift voucher ${vv.code} for ${vv.to_name}` : `A gift for you from ${vv.buyer_name}: ${vv.package}`;
    const r = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${RESEND}`, "Content-Type": "application/json" },
      body: JSON.stringify({ from, to: [to], reply_to: s.reply_to || undefined, subject, html: m.html, text: m.text }) });
    return r.ok ? null : `Resend ${r.status}: ${(await r.text()).slice(0, 200)}`;
  };
  const errs: string[] = [];
  if (vv.buyer_email) { const e = await sendTo(vv.buyer_email, true); if (e) errs.push(e); }
  if (vv.to_email && vv.to_email !== vv.buyer_email) { const e = await sendTo(vv.to_email, false); if (e) errs.push(e); }
  await admin.rpc("voucher_mailed", { p_id: id, p_error: errs.length ? errs.join("; ") : null });
  return json({ ok: !errs.length, errors: errs });
});
