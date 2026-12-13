# CIM CRM

Staff interface for CIM Online and Novara. Static page hosted on GitHub Pages.

- Data lives in Supabase (project `cim-nexus`), schema `crm`, protected by row-level security.
- The page holds only the Supabase *publishable* key; nothing is readable without a staff sign-in.
- Sign-in: email one-time code / link for invited staff only (public sign-ups are off).
- Address: https://crm.cim.ac/ (custom domain; https://foxmancccp.github.io/cim-crm/ redirects here)
