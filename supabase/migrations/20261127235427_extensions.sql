-- PostGIS für Gebiete, Kacheln und Spurpunkte (ST_Contains statt H3 zur Laufzeit).
create extension if not exists postgis with schema extensions;

-- pg_cron für die Jobs: Runden beenden, fremde Wertungen freigeben, Mitternacht, Löschfristen.
create extension if not exists pg_cron with schema pg_catalog;
