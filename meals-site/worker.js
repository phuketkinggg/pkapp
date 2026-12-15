/* Pangea Phuket on its own domain (pangeaphuket.com).
   /        the home page (public/, built from pangea-site/phuket.html by tools/build_pangea_phuket.py): Pangea Phuket, part of Pangea Global Wellness
   /food    the meal plans website, meals.html from the app server (app.phuketking.com), so it always matches the app
   /cafe    the cafe's online menu, menu.html from the app server
   /stay    the resort booking page
   Domain: Cloudflare, this Worker, Settings, Domains and Routes, Custom domain. */

const ORIGIN = "https://app.phuketking.com";
const PROXY = { "/food": "/meals.html", "/meals": "/meals.html", "/meal-plans": "/meals.html", "/cafe": "/menu.html", "/menu": "/menu.html" };
const STAY = "https://www.phuketking.com/book";

function secure(res, cache) {
  const r = new Response(res.body, res);
  if (cache) r.headers.set("Cache-Control", cache);
  r.headers.set("Strict-Transport-Security", "max-age=31536000");
  r.headers.set("X-Content-Type-Options", "nosniff");
  r.headers.set("Referrer-Policy", "strict-origin-when-cross-origin");
  return r;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.hostname.startsWith("www.")) return Response.redirect("https://" + url.hostname.slice(4) + url.pathname + url.search, 301);
    const p = url.pathname.replace(/\/+$/, "") || "/";
    if (p === "/stay" || p === "/book" || p === "/stays") return Response.redirect(STAY + url.search, 302);
    if (p.startsWith("/vendor/") && /^\/vendor\/[a-z0-9.\-]+\.js$/.test(p)) return secure(await fetch(ORIGIN + p), "public, max-age=86400");
    if (PROXY[p]) return secure(await fetch(ORIGIN + PROXY[p] + url.search, { headers: { accept: "text/html" } }), "public, max-age=300");
    if (p === "/robots.txt") return new Response("User-agent: *\nAllow: /\nSitemap: " + url.origin + "/sitemap.xml\n", { headers: { "content-type": "text/plain" } });
    if (p === "/sitemap.xml") return new Response('<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
      + ["/", "/food", "/cafe"].map((x) => "<url><loc>" + url.origin + x + "</loc></url>").join("") + "</urlset>", { headers: { "content-type": "application/xml" } });
    if (p === "/" || p === "/index.html") return secure(await env.ASSETS.fetch(new Request(url.origin + "/index.html")), "public, max-age=300");
    const a = await env.ASSETS.fetch(request);
    if (a.status === 404) return Response.redirect(url.origin + "/", 302);
    return secure(a);
  },
};
// build 202612151424
