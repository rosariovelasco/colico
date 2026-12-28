-- ============================================================
-- COLICO · Reservas de camas  (v3: sin clave, camas por noche)
-- Pegar completo en Supabase > SQL Editor > Run
-- Sirve tanto si ya corriste la versión anterior como si no.
-- ============================================================

create table if not exists colico_reservas (
  id          uuid primary key default gen_random_uuid(),
  responsable text not null,
  check_in    timestamptz not null,
  check_out   timestamptz not null,
  camas       jsonb not null default '[]'::jsonb,  -- [{"bed":"g-mama-1","noches":{"2026-12-04":["Ana","Pedro"],"2026-12-05":["Luz"]}}]
  extras      jsonb not null default '{}'::jsonb,  -- {"colchones":1,"cuna":true,"mascotas":"..","pagado":false,"tipo":"bloqueo"}
  notas       text,
  creado      timestamptz not null default now(),
  actualizado timestamptz not null default now(),
  constraint fechas_ok check (check_out > check_in)
);
alter table colico_reservas enable row level security;

-- Limpia versión anterior con clave
drop function if exists colico_list(text);
drop function if exists colico_save(text, jsonb);
drop function if exists colico_delete(text, uuid);
drop function if exists colico_ok(text);
drop table if exists colico_config;

create or replace function colico_list() returns setof colico_reservas
language sql security definer set search_path = public as $$
  select * from colico_reservas
  where check_out > now() - interval '365 days'
  order by check_in;
$$;

create or replace function colico_save(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id   uuid := nullif(p->>'id', '')::uuid;
  v_in   timestamptz := (p->>'check_in')::timestamptz;
  v_out  timestamptz := (p->>'check_out')::timestamptz;
  v_conf text;
begin
  if v_out <= v_in then raise exception 'El check-out debe ser posterior al check-in'; end if;

  -- Choques: misma cama, misma noche, otra reserva
  select string_agg(distinct (n.y->>'bed') || ' noche ' || k2.d || ' (' || r.responsable || ')', '; ')
    into v_conf
  from colico_reservas r
  cross join lateral jsonb_array_elements(r.camas) c(x)
  cross join lateral jsonb_object_keys(coalesce(c.x->'noches','{}'::jsonb)) k1(d)
  cross join lateral jsonb_array_elements(p->'camas') n(y)
  cross join lateral jsonb_object_keys(coalesce(n.y->'noches','{}'::jsonb)) k2(d)
  where r.id is distinct from v_id
    and c.x->>'bed' = n.y->>'bed'
    and k1.d = k2.d;

  if v_conf is not null then raise exception 'CONFLICTO: %', v_conf; end if;

  if v_id is null then
    insert into colico_reservas (responsable, check_in, check_out, camas, extras, notas)
    values (p->>'responsable', v_in, v_out, coalesce(p->'camas','[]'), coalesce(p->'extras','{}'), p->>'notas')
    returning id into v_id;
  else
    update colico_reservas set
      responsable = p->>'responsable', check_in = v_in, check_out = v_out,
      camas = coalesce(p->'camas','[]'), extras = coalesce(p->'extras','{}'),
      notas = p->>'notas', actualizado = now()
    where id = v_id;
  end if;
  return v_id;
end $$;

create or replace function colico_delete(p_id uuid) returns void
language sql security definer set search_path = public as $$
  delete from colico_reservas where id = p_id;
$$;

grant execute on function colico_list()         to anon;
grant execute on function colico_save(jsonb)    to anon;
grant execute on function colico_delete(uuid)   to anon;
