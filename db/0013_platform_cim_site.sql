-- =====================================================================
-- CIM CRM — 0013: a third platform, the college website cim.ac (run ALONE, then run 0014 in a separate Run:
-- Postgres cannot use a new enum value in the same transaction that adds it)
-- =====================================================================
alter type crm.platform add value if not exists 'cim_site';
