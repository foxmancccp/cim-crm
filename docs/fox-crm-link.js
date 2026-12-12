// FOX ↔ CIM CRM link — code to add to the FOX worker (fox.ali-c5a.workers.dev).
// Needs one secret on the fox worker: CRM_FOX_TOKEN (created by the owner in CIM CRM → Team → FOX link).
// The publishable key below is public by design (it is also in the CRM page); the FOX token is the secret.
// What FOX can do through this link: read the daily CRM figures and the pending approvals, and approve or reject
// one approval when the owner says so by voice. It cannot switch journeys, change people or read card data.

const CRM_URL = 'https://ijmfqdtpqitoitzbmkux.supabase.co/rest/v1/rpc/crm_fox';
const CRM_PUBLIC_KEY = 'sb_publishable_FzmX3lulwGji1ld0Rg_6UA_UyJE2O6s';

async function crmFox(env, cmd, args = {}) {
  if (!env.CRM_FOX_TOKEN) return { error: 'CIM CRM غير مربوط بعد (CRM_FOX_TOKEN)' };
  const r = await fetch(CRM_URL, { method: 'POST',
    headers: { apikey: CRM_PUBLIC_KEY, authorization: 'Bearer ' + CRM_PUBLIC_KEY, 'content-type': 'application/json' },
    body: JSON.stringify({ token: env.CRM_FOX_TOKEN, cmd, args }) });
  const j = await r.json().catch(() => ({}));
  return r.ok ? j : { error: j.message || ('CRM ' + r.status) };
}

// 1) Add to TOOLS:
const CRM_TOOLS = [
  { name: 'crm_brief', description: 'أرقام CIM CRM اليوم (CIM Online وNovara): الموافقات المعلّقة، التسجيلات والمبيعات، الطلاب غير النشطين، التذاكر، المحادثات المصعّدة، الرسائل التلقائية. قراءة فقط، بلا أسماء.',
    input_schema: { type: 'object', properties: {} } },
  { name: 'crm_approvals', description: 'قائمة الموافقات المعلّقة في CIM CRM (استرجاع، وصول، امتحان، حساب، مدرّسين) مع ملخّص كل طلب وفحص الاسترجاع عند وجوده.',
    input_schema: { type: 'object', properties: {} } },
  { name: 'crm_decide', description: 'يوافق على طلب في CIM CRM أو يرفضه. لا تستخدمها إلا بعد أن تقرأ لصاحب العمل ملخّص الطلب ويقول بوضوح «وافق» أو «ارفض» لهذا الطلب بالذات. الموافقة على الاسترجاع تعيد المال فعلاً.',
    input_schema: { type: 'object', properties: { id: { type: 'string' }, approve: { type: 'boolean' }, note: { type: 'string' } }, required: ['id', 'approve'] } }
];

// 2) In useTool(...):
//   if (b.name === 'crm_brief') return JSON.stringify(await crmFox(env, 'brief')).slice(0, 8000);
//   if (b.name === 'crm_approvals') return JSON.stringify(await crmFox(env, 'approvals')).slice(0, 8000);
//   if (b.name === 'crm_decide') return JSON.stringify(await crmFox(env, 'decide', { id: i.id, approve: !!i.approve, note: i.note || '' }));

// 3) In morningBrief(): add the CRM figures to the task text, e.g.
//   let crm = 'غير مربوط'; try { crm = JSON.stringify(await crmFox(env, 'brief')).slice(0, 4000); } catch { }
//   … `— CIM CRM (CIM Online وNovara): ${crm}` …
