-- the country typed at sign up (a name, or a 2 letter code) -> its time zone and currency, so a new gym starts with local prices and time
create or replace function mf.region_for(p_country text) returns jsonb language sql immutable set search_path to '' as $f$
  with c(code, tz, cur, names) as (values
    ('TH','Asia/Bangkok','THB','thailand,thai,ประเทศไทย,ไทย'),
    ('GB','Europe/London','GBP','united kingdom,uk,england,scotland,wales,northern ireland,great britain,britain'),
    ('IE','Europe/Dublin','EUR','ireland'),
    ('US','America/New_York','USD','united states,usa,us,america,united states of america'),
    ('CA','America/Toronto','CAD','canada'),
    ('AU','Australia/Sydney','AUD','australia'),
    ('NZ','Pacific/Auckland','NZD','new zealand'),
    ('SG','Asia/Singapore','SGD','singapore'),
    ('MY','Asia/Kuala_Lumpur','MYR','malaysia'),
    ('ID','Asia/Makassar','IDR','indonesia,bali'),
    ('PH','Asia/Manila','PHP','philippines'),
    ('VN','Asia/Ho_Chi_Minh','VND','vietnam,viet nam'),
    ('AE','Asia/Dubai','AED','united arab emirates,uae,dubai,abu dhabi'),
    ('NL','Europe/Amsterdam','EUR','netherlands,holland'),
    ('DE','Europe/Berlin','EUR','germany,deutschland'),
    ('FR','Europe/Paris','EUR','france'),
    ('ES','Europe/Madrid','EUR','spain,españa'),
    ('PT','Europe/Lisbon','EUR','portugal'),
    ('IT','Europe/Rome','EUR','italy,italia'),
    ('BE','Europe/Brussels','EUR','belgium'),
    ('AT','Europe/Vienna','EUR','austria'),
    ('CH','Europe/Zurich','CHF','switzerland'),
    ('SE','Europe/Stockholm','SEK','sweden'),
    ('NO','Europe/Oslo','NOK','norway'),
    ('DK','Europe/Copenhagen','DKK','denmark'),
    ('PL','Europe/Warsaw','PLN','poland'),
    ('ZA','Africa/Johannesburg','ZAR','south africa'),
    ('JP','Asia/Tokyo','JPY','japan'),
    ('KR','Asia/Seoul','KRW','south korea,korea'),
    ('HK','Asia/Hong_Kong','HKD','hong kong'),
    ('IN','Asia/Kolkata','INR','india'),
    ('MM','Asia/Yangon','MMK','myanmar,burma'),
    ('KH','Asia/Phnom_Penh','USD','cambodia'),
    ('LA','Asia/Vientiane','LAK','laos'),
    ('BR','America/Sao_Paulo','BRL','brazil,brasil'),
    ('MX','America/Mexico_City','MXN','mexico'))
  select coalesce(
    (select jsonb_build_object('country', code, 'tz', tz, 'cur', cur) from c
      where upper(btrim(coalesce(p_country,''))) = code or lower(btrim(coalesce(p_country,''))) = any (string_to_array(names, ',')) limit 1),
    jsonb_build_object('country', 'TH', 'tz', 'Asia/Bangkok', 'cur', 'THB'))
$f$;

-- a new gym starts in its own country: make_gym saves the region (country, time zone, currency) from the country typed at sign up
do $p$
declare d text; n text;
begin
  select pg_get_functiondef('mf.make_gym(text,text,text,uuid,text,text)'::regprocedure) into d;
  if position('mf.region_for' in d) > 0 then raise notice 'region: make_gym already sets the region'; return; end if;
  n := regexp_replace(d, $r$\('plan', %L\)(, \('onboard', '[^']*'\))?\n    on conflict \(key\)$r$, $r$('plan', %L)\1, ('region', %L)
    on conflict (key)$r$);
  n := replace(n, $r$jsonb_build_object('name', 'free', 'members', 15, 'staff', 2)::text);$r$, $r$jsonb_build_object('name', 'free', 'members', 15, 'staff', 2)::text,
    mf.region_for(p_country)::text);$r$);
  if n = d or position('mf.region_for(p_country)' in n) = 0 or position($r$('region', %L)$r$ in n) = 0 then raise exception 'region: make_gym is not as expected, not changed'; end if;
  execute n;
end $p$;
