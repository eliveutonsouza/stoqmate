-- Mantém a empresa demo apresentável (gravação de vídeo, defesa, captura nova).
-- Rode como `postgres`, quantas vezes quiser — é idempotente no mesmo dia.
--   1. Estende o trial, que vence 14 dias após o cadastro e bloqueia o painel.
--   2. Desloca as datas operacionais do tenant para a última venda cair hoje
--      (America/Sao_Paulo), mantendo os intervalos entre elas. Sem isso o
--      dashboard e os relatórios "últimos 30 dias" ficam vazios.
-- Mexe só no tenant do proprietário demo. Não toca cobrança/assinatura,
-- convites, perfis nem eventos de ciclo de vida (histórico da plataforma).
begin;

do $$
declare
  v_tenant uuid := (select p.tenant_id from public.profiles p
                     join auth.users u on u.id = p.id
                    where u.email = 'demo-ajuda@stoqmate-qa.com.br');
  v_last  timestamptz;
  v_shift interval;
  r record;
  -- tabela -> colunas de data que andam junto com a operação
  v_cols constant jsonb := '{
    "sales": ["created_at"],
    "payments": ["created_at"],
    "stock_movements": ["created_at"],
    "cash_sessions": ["opened_at", "closed_at"],
    "transfers": ["shipped_at", "received_at"],
    "purchase_orders": ["created_at", "received_at"],
    "stock_counts": ["opened_at", "closed_at"],
    "promotions": ["created_at", "starts_at", "ends_at"],
    "discount_approvals": ["created_at", "expires_at", "used_at"],
    "customer_credit_ledger": ["created_at"],
    "customers": ["created_at"],
    "notifications": ["created_at", "read_at", "emailed_at"],
    "audit_log": ["created_at"],
    "ai_usage_log": ["created_at"],
    "ai_credit_ledger": ["created_at", "refunded_at"]
  }';
  v_col text;
  v_set text;
begin
  if v_tenant is null then
    raise exception 'empresa demo não encontrada (demo-ajuda@stoqmate-qa.com.br)';
  end if;

  update public.tenants
     set trial_ends_at = greatest(trial_ends_at, now() + interval '60 days')
   where id = v_tenant and status = 'trial';

  select max(created_at) into v_last from public.sales where tenant_id = v_tenant;
  if v_last is null then
    raise notice 'demo sem vendas: nada a deslocar';
    return;
  end if;

  v_shift := make_interval(days =>
    (now() at time zone 'America/Sao_Paulo')::date - (v_last at time zone 'America/Sao_Paulo')::date);
  if v_shift <= interval '0' then
    raise notice 'datas já estão em dia';
    return;
  end if;

  for r in select key as tbl, value as cols from jsonb_each(v_cols) loop
    v_set := '';
    for v_col in select jsonb_array_elements_text(r.cols) loop
      v_set := v_set || format('%I = %I + $2, ', v_col, v_col);
    end loop;
    execute format('update public.%I set %s where tenant_id = $1',
                   r.tbl, left(v_set, length(v_set) - 2))
      using v_tenant, v_shift;
  end loop;

  raise notice 'demo deslocada em %', v_shift;
end $$;

commit;
