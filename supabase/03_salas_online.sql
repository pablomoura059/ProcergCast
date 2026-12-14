-- ProcergCast · Cidade Dorme ONLINE: salas com código, cada jogador recebe a carta no próprio celular.
-- O sorteio acontece no servidor (função sortear): ninguém consegue ver a carta dos outros pela rede,
-- só quem é o narrador da rodada.

create table if not exists public.salas (
  id            uuid primary key default gen_random_uuid(),
  codigo        text not null unique check (codigo ~ '^[A-Z]{4}$'),
  host          uuid not null references auth.users(id) on delete cascade,
  rodada        int  not null default 0,
  cnt           jsonb not null default '{"assassino":1,"medico":1,"detetive":1,"narrador":0}' check (jsonb_typeof(cnt) = 'object'),
  host_narra    boolean not null default false,
  criada_em     timestamptz not null default now(),
  atualizada_em timestamptz not null default now()
);

create table if not exists public.sala_jogadores (
  sala      uuid not null references public.salas(id) on delete cascade,
  user_id   uuid not null references auth.users(id) on delete cascade,
  nome      text not null check (char_length(btrim(nome)) between 1 and 16),
  entrou_em timestamptz not null default now(),
  primary key (sala, user_id)
);

create table if not exists public.cartas (
  sala    uuid not null references public.salas(id) on delete cascade,
  rodada  int  not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  nome    text not null,
  funcao  text not null check (funcao in ('assassino','medico','detetive','narrador','civil')),
  primary key (sala, rodada, user_id)
);
create index if not exists cartas_user_idx on public.cartas (sala, user_id, rodada);

-- ajudantes (security definer: evitam recursão nas políticas)
create or replace function public.sou_membro(s uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.sala_jogadores where sala = s and user_id = (select auth.uid()))
$$;
create or replace function public.vejo_todas(s uuid, r int) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.cartas where sala = s and rodada = r and user_id = (select auth.uid()) and funcao = 'narrador')
$$;

alter table public.salas          enable row level security;
alter table public.sala_jogadores enable row level security;
alter table public.cartas         enable row level security;

drop policy if exists "salas: membros veem"        on public.salas;
drop policy if exists "salas: anfitriao edita"     on public.salas;
drop policy if exists "jogadores: membros veem"    on public.sala_jogadores;
drop policy if exists "cartas: a minha ou narrador" on public.cartas;

create policy "salas: membros veem"     on public.salas for select to authenticated using (host = (select auth.uid()) or public.sou_membro(id));
create policy "salas: anfitriao edita"  on public.salas for update to authenticated using (host = (select auth.uid())) with check (host = (select auth.uid()));
create policy "jogadores: membros veem" on public.sala_jogadores for select to authenticated using (public.sou_membro(sala));
create policy "cartas: a minha ou narrador" on public.cartas for select to authenticated
  using (user_id = (select auth.uid()) or public.vejo_todas(sala, rodada));

revoke all on public.salas, public.sala_jogadores, public.cartas from anon, authenticated;
grant select on public.salas, public.sala_jogadores, public.cartas to authenticated;
grant update (cnt, host_narra, atualizada_em) on public.salas to authenticated;

-- criar sala: devolve o código de 4 letras
create or replace function public.criar_sala(p_nome text) returns text
language plpgsql security definer set search_path = '' as $$
declare v_cod text; v_id uuid; v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'sem_login'; end if;
  p_nome := btrim(p_nome);
  if char_length(p_nome) not between 1 and 16 then raise exception 'nome_invalido'; end if;
  delete from public.salas where atualizada_em < now() - interval '2 days';
  loop
    v_cod := '';
    for i in 1..4 loop v_cod := v_cod || substr('ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + floor(random() * 24)::int, 1); end loop;
    exit when not exists (select 1 from public.salas where codigo = v_cod);
  end loop;
  insert into public.salas (codigo, host) values (v_cod, v_uid) returning id into v_id;
  insert into public.sala_jogadores (sala, user_id, nome) values (v_id, v_uid, p_nome);
  return v_cod;
end $$;

-- entrar (ou mudar o próprio nome) numa sala pelo código
create or replace function public.entrar_sala(p_codigo text, p_nome text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'sem_login'; end if;
  p_nome := btrim(p_nome);
  if char_length(p_nome) not between 1 and 16 then raise exception 'nome_invalido'; end if;
  select id into v_id from public.salas where codigo = upper(btrim(p_codigo));
  if v_id is null then raise exception 'sala_nao_existe'; end if;
  if exists (select 1 from public.sala_jogadores where sala = v_id and user_id <> v_uid and lower(nome) = lower(p_nome)) then
    raise exception 'nome_repetido'; end if;
  if not exists (select 1 from public.sala_jogadores where sala = v_id and user_id = v_uid)
     and (select count(*) from public.sala_jogadores where sala = v_id) >= 20 then raise exception 'sala_cheia'; end if;
  insert into public.sala_jogadores (sala, user_id, nome) values (v_id, v_uid, p_nome)
    on conflict (sala, user_id) do update set nome = excluded.nome;
  update public.salas set atualizada_em = now() where id = v_id;
  return v_id;
end $$;

-- sair (ou o anfitrião tirar alguém). Se o anfitrião sai, passa para quem entrou primeiro.
create or replace function public.sair_sala(p_sala uuid, p_user uuid default null) returns void
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_alvo uuid := coalesce(p_user, auth.uid()); v_host uuid; v_novo uuid;
begin
  select host into v_host from public.salas where id = p_sala;
  if v_host is null then return; end if;
  if v_alvo <> v_uid and v_host <> v_uid then raise exception 'so_anfitriao'; end if;
  delete from public.sala_jogadores where sala = p_sala and user_id = v_alvo;
  if v_alvo = v_host then
    select user_id into v_novo from public.sala_jogadores where sala = p_sala order by entrou_em limit 1;
    if v_novo is null then delete from public.salas where id = p_sala;
    else update public.salas set host = v_novo, host_narra = false, atualizada_em = now() where id = p_sala; end if;
  else
    update public.salas set atualizada_em = now() where id = p_sala;
  end if;
end $$;

-- sorteio no servidor. Evita repetir a mesma função para a mesma pessoa (memória de 3 rodadas).
create or replace function public.sortear(p_sala uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare
  s public.salas; r int; livres uuid[]; n int; slots text[] := '{}'; k text; esc uuid;
  a int; m int; d int; nr int;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found or s.host <> auth.uid() then raise exception 'so_anfitriao'; end if;
  r := s.rodada + 1;
  select coalesce(array_agg(user_id order by random()), '{}') into livres
    from public.sala_jogadores where sala = p_sala and not (s.host_narra and user_id = s.host);
  n  := cardinality(livres);
  a  := greatest(0, coalesce((s.cnt->>'assassino')::int, 0));
  m  := greatest(0, coalesce((s.cnt->>'medico')::int, 0));
  d  := greatest(0, coalesce((s.cnt->>'detetive')::int, 0));
  nr := case when s.host_narra then 0 else least(1, greatest(0, coalesce((s.cnt->>'narrador')::int, 0))) end;
  if n < 3 then raise exception 'poucos_jogadores'; end if;
  if a < 1 then raise exception 'sem_assassino'; end if;
  if a + m + d + nr > n then raise exception 'cartas_demais'; end if;
  if a >= n - nr - a then raise exception 'assassinos_demais'; end if;
  for i in 1..a  loop slots := slots || 'assassino'::text; end loop;
  for i in 1..m  loop slots := slots || 'medico'::text;    end loop;
  for i in 1..d  loop slots := slots || 'detetive'::text;  end loop;
  for i in 1..nr loop slots := slots || 'narrador'::text;  end loop;
  select coalesce(array_agg(x order by random()), '{}') into slots from unnest(slots) x;

  create temp table if not exists _sorteio (user_id uuid primary key, funcao text) on commit drop;
  delete from _sorteio where true;  -- (o Supabase exige WHERE em DELETE)
  foreach k in array slots loop
    -- sorteio com peso: -ln(U)/peso escolhe cada um com probabilidade proporcional ao peso
    select u into esc from unnest(livres) u
      left join lateral (
        select max(funcao) filter (where rodada = r - 1) h0, max(funcao) filter (where rodada = r - 2) h1,
               max(funcao) filter (where rodada = r - 3) h2
        from public.cartas c where c.sala = p_sala and c.user_id = u and c.rodada >= r - 3) h on true
      order by -ln(1 - random()) /
        ( (case when h.h0 = k then .1 when h.h1 = k then .35 when h.h2 = k then .7 else 1 end)
        * (case when h.h0 is not null and h.h0 <> 'civil' then .5 else 1 end) )
      limit 1;
    insert into _sorteio values (esc, k);
    livres := array_remove(livres, esc);
  end loop;

  insert into public.cartas (sala, rodada, user_id, nome, funcao)
    select p_sala, r, j.user_id, j.nome,
      case when s.host_narra and j.user_id = s.host then 'narrador' else coalesce(t.funcao, 'civil') end
    from public.sala_jogadores j left join _sorteio t on t.user_id = j.user_id
    where j.sala = p_sala;
  delete from public.cartas where sala = p_sala and rodada < r - 3;
  update public.salas set rodada = r, atualizada_em = now() where id = p_sala;
  return r;
end $$;

revoke all on function public.criar_sala(text), public.entrar_sala(text,text), public.sair_sala(uuid,uuid),
  public.sortear(uuid), public.sou_membro(uuid), public.vejo_todas(uuid,int) from public, anon;
grant execute on function public.criar_sala(text), public.entrar_sala(text,text), public.sair_sala(uuid,uuid),
  public.sortear(uuid), public.sou_membro(uuid), public.vejo_todas(uuid,int) to authenticated;

-- avisos em tempo real (mudança de jogadores / nova rodada)
do $$ begin
  alter publication supabase_realtime add table public.salas;
exception when duplicate_object then null; when undefined_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.sala_jogadores;
exception when duplicate_object then null; when undefined_object then null; end $$;
