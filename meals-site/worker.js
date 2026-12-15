/* The meal plans website on its own domain (pangeaphuket.com): the page is meals.html, which app.phuketking.com already serves.
   This Worker only fetches it, so the site always matches the app's Meal plans page. Domain: Cloudflare, this Worker,
   Settings, Domains and Routes, Custom domain. */

const ORIGIN = "https://app.phuketking.com";
const PAGE = "/meals.html";

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.hostname.startsWith("www.")) return Response.redirect("https://" + url.hostname.slice(4) + url.pathname + url.search, 301);
    const p = url.pathname;
    if (p === "/robots.txt") return new Response("User-agent: *\nAllow: /\nSitemap: " + url.origin + "/sitemap.xml\n", { headers: { "content-type": "text/plain" } });
    if (p === "/sitemap.xml") return new Response('<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>' + url.origin + '/</loc></url></urlset>', { headers: { "content-type": "application/xml" } });
    if (p !== "/" && p !== "/index.html" && p !== "/meals" && p !== "/meal-plans") return Response.redirect(url.origin + "/" + url.search, 302);
    const res = await fetch(ORIGIN + PAGE + url.search, { headers: { "accept": "text/html" } });
    const r = new Response(res.body, res);
    r.headers.set("Cache-Control", "public, max-age=300");
    r.headers.set("Strict-Transport-Security", "max-age=31536000");
    r.headers.set("X-Content-Type-Options", "nosniff");
    r.headers.set("Referrer-Policy", "strict-origin-when-cross-origin");
    return r;
  },
};
