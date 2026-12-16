-- ProcergCast · Cidade Dorme: PARTIDA ONLINE COMPLETA (o app é o narrador).
-- Noite (assassinos matam, médico salva, detetive investiga) → Dia (conversa no chat) → Votação → ... até alguém vencer.
-- Tudo é decidido no servidor; os prazos ficam em salas.fase_ate e qualquer celular pode chamar avancar() quando o tempo acaba.

alter table public.salas
  add column if not exists fase     text not null default 'lobby',
  add column if not exists fase_ate timestamptz,
  add column if not exists dia      int  not null default 0,
  add column if not exists modo     text not null default 'online',
  add column if not exists tempos   jsonb not null default '{"noite":45,"dia":120,"voto":45}',
  add column if not exists vencedor text;
do $$ begin
  alter table public.salas add constraint salas_fase_check check (fase in ('lobby','noite','dia','votacao','fim'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.salas add constraint salas_modo_check check (modo in ('cartas','online'));
exception when duplicate_object then null; end $$;
grant update (cnt, host_narra, atualizada_em, modo, tempos) on public.salas to authenticated;

-- quem está vivo na partida (público para a sala; a função só aparece em "revelada" quando a partida acaba)
create table if not exists public.partida (
  sala     uuid not null references public.salas(id) on delete cascade,
  rodada   int  not null,
  user_id  uuid not null references auth.users(id) on delete cascade,
  nome     text not null,
  vivo     boolean not null default true,
  revelada text,
  morreu   text,
  primary key (sala, rodada, user_id)
);
-- ações: noite (matar/salvar/investigar) e votos
create table if not exists public.acoes (
  sala      uuid not null references public.salas(id) on delete cascade,
  rodada    int  not null,
  dia       int  not null,
  user_id   uuid not null references auth.users(id) on delete cascade,
  tipo      text not null check (tipo in ('matar','salvar','investigar','votar')),
  alvo      uuid,
  resultado boolean,
  criado_em timestamptz not null default now(),
  primary key (sala, rodada, dia, user_id, tipo)
);

create or replace function public.sou_assassino(s uuid, r int) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.cartas where sala = s and rodada = r and user_id = (select auth.uid()) and funcao = 'assassino')
$$;

alter table public.partida enable row level security;
alter table public.acoes   enable row level security;
drop policy if exists "partida: membros veem" on public.partida;
drop policy if exists "acoes: minhas, votos e parceiros" on public.acoes;
create policy "partida: membros veem" on public.partida for select to authenticated using (public.sou_membro(sala));
-- votos são abertos; as ações da noite só quem fez vê (e os assassinos veem as escolhas uns dos outros)
create policy "acoes: minhas, votos e parceiros" on public.acoes for select to authenticated using (
  user_id = (select auth.uid()) or (tipo = 'matar' and public.sou_assassino(sala, rodada)));  -- (06 troca por voto anônimo)
-- assassinos se conhecem
drop policy if exists "cartas: a minha ou narrador" on public.cartas;
create policy "cartas: a minha ou narrador" on public.cartas for select to authenticated using (
  user_id = (select auth.uid()) or public.vejo_todas(sala, rodada) or (funcao = 'assassino' and public.sou_assassino(sala, rodada)));
revoke all on public.partida, public.acoes from anon, authenticated;
grant select on public.partida, public.acoes to authenticated;

-- chat: mensagens do narrador automático + quem pode falar
alter table public.sala_msgs alter column user_id drop not null;
alter table public.sala_msgs add column if not exists sistema boolean not null default false;
alter table public.sala_msgs drop constraint if exists sala_msgs_texto_check;
alter table public.sala_msgs add constraint sala_msgs_texto_check check (char_length(btrim(texto)) between 1 and 600);
create or replace function public.pode_falar(s uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select case
    when x.modo = 'online' and x.fase = 'noite' then false
    when x.modo = 'online' and x.fase in ('dia','votacao') then exists (
      select 1 from public.partida p where p.sala = s and p.rodada = x.rodada and p.user_id = (select auth.uid()) and p.vivo)
    else true end
  from public.salas x where x.id = s
$$;
drop policy if exists "chat: membros escrevem" on public.sala_msgs;
create policy "chat: membros escrevem" on public.sala_msgs for insert to authenticated with check (
  user_id = (select auth.uid()) and not sistema and char_length(texto) <= 200 and public.pode_falar(sala) and exists (
    select 1 from public.sala_jogadores j where j.sala = sala_msgs.sala and j.user_id = (select auth.uid()) and j.nome = sala_msgs.nome));

create or replace function public._nome_funcao(f text) returns text language sql immutable set search_path = '' as $$
  select case f when 'assassino' then 'Assassino' when 'medico' then 'Médico' when 'detetive' then 'Detetive' when 'narrador' then 'Narrador' else 'Civil' end
$$;
create or replace function public._msg(s uuid, t text) returns void language sql security definer set search_path = '' as $$
  insert into public.sala_msgs (sala, user_id, nome, texto, sistema) values (s, null, 'Narrador', left(t, 600), true)
$$;

-- sorteio (usado pelo modo "só cartas" e pela partida online)
create or replace function public._distribuir(p_sala uuid, p_online boolean) returns int
language plpgsql security definer set search_path = '' as $$
declare
  s public.salas; r int; livres uuid[]; n int; slots text[] := '{}'; k text; esc uuid;
  a int; m int; d int; nr int;
begin
  select * into s from public.salas where id = p_sala for update;
  r := s.rodada + 1;
  select coalesce(array_agg(user_id order by random()), '{}') into livres
    from public.sala_jogadores where sala = p_sala and not (not p_online and s.host_narra and user_id = s.host);
  n  := cardinality(livres);
  a  := greatest(0, coalesce((s.cnt->>'assassino')::int, 0));
  m  := greatest(0, coalesce((s.cnt->>'medico')::int, 0));
  d  := greatest(0, coalesce((s.cnt->>'detetive')::int, 0));
  nr := case when p_online or s.host_narra then 0 else least(1, greatest(0, coalesce((s.cnt->>'narrador')::int, 0))) end;
  if n < (case when p_online then 4 else 3 end) then raise exception 'poucos_jogadores'; end if;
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
      case when not p_online and s.host_narra and j.user_id = s.host then 'narrador' else coalesce(t.funcao, 'civil') end
    from public.sala_jogadores j left join _sorteio t on t.user_id = j.user_id
    where j.sala = p_sala;
  delete from public.cartas  where sala = p_sala and rodada < r - 3;
  delete from public.partida where sala = p_sala and rodada < r;
  delete from public.acoes   where sala = p_sala and rodada < r;
  update public.salas set rodada = r, atualizada_em = now() where id = p_sala;
  return r;
end $$;

create or replace function public.sortear(p_sala uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare s public.salas;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found or s.host <> auth.uid() then raise exception 'so_anfitriao'; end if;
  if s.fase not in ('lobby','fim') then raise exception 'partida_em_andamento'; end if;
  update public.salas set fase = 'lobby', fase_ate = null, dia = 0, vencedor = null where id = p_sala;
  return public._distribuir(p_sala, false);
end $$;

create or replace function public._checa_fim(p_sala uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare s public.salas; a int; o int; v text; lista text;
begin
  select * into s from public.salas where id = p_sala;
  select count(*) filter (where c.funcao = 'assassino'), count(*) filter (where c.funcao <> 'assassino') into a, o
    from public.partida p join public.cartas c using (sala, rodada, user_id)
    where p.sala = p_sala and p.rodada = s.rodada and p.vivo;
  if a = 0 then v := 'cidade'; elsif a >= o then v := 'assassinos'; else return false; end if;
  update public.partida p set revelada = c.funcao from public.cartas c
    where c.sala = p.sala and c.rodada = p.rodada and c.user_id = p.user_id and p.sala = p_sala and p.rodada = s.rodada;
  update public.salas set fase = 'fim', fase_ate = null, vencedor = v, atualizada_em = now() where id = p_sala;
  -- ranking (07_ranking.sql): partida jogada para todos; vitória para os assassinos se eles ganharam
  perform public._pontua(p_sala, p.user_id, 'partidas') from public.partida p where p.sala = p_sala and p.rodada = s.rodada;
  if v = 'assassinos' then
    perform public._pontua(p_sala, c.user_id, 'vit_assassino') from public.cartas c where c.sala = p_sala and c.rodada = s.rodada and c.funcao = 'assassino';
  end if;
  select string_agg(public._nome_funcao(funcao) || ': ' || nomes, ' · ' order by ord) into lista from (
    select funcao, string_agg(nome, ', ' order by nome) nomes,
           case funcao when 'assassino' then 1 when 'detetive' then 2 when 'medico' then 3 else 4 end ord
    from public.cartas where sala = p_sala and rodada = s.rodada and funcao <> 'civil' group by funcao) x;
  perform public._msg(p_sala, case when v = 'cidade'
    then '🏆 A CIDADE VENCEU! Todos os assassinos foram pegos. 🎉'
    else '🔪 OS ASSASSINOS VENCERAM! A cidade não teve chance. 😈' end
    || ' Quem era quem → ' || coalesce(lista, '') || ' · o resto era civil.');
  return true;
end $$;

create or replace function public._tenta_avancar(p_sala uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s public.salas; r int; d int; completo boolean; vit uuid; vnome text; vfunc text; salvo boolean; nv int; nn int;
        t1 uuid; n1 int; n2 int; placar text; pulos int;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found or s.modo <> 'online' or s.fase not in ('noite','dia','votacao') then return; end if;
  r := s.rodada; d := s.dia;

  if s.fase = 'noite' then
    select not exists (
      select 1 from public.partida p join public.cartas c using (sala, rodada, user_id)
      where p.sala = p_sala and p.rodada = r and p.vivo and c.funcao in ('assassino','medico','detetive')
        and not exists (select 1 from public.acoes a where a.sala = p_sala and a.rodada = r and a.dia = d and a.user_id = p.user_id
          and a.tipo = case c.funcao when 'assassino' then 'matar' when 'medico' then 'salvar' else 'investigar' end))
    into completo;
    if not completo and now() < s.fase_ate then return; end if;
    -- vítima: a mais escolhida pelos assassinos vivos (empate: sorteio)
    select a.alvo, count(*) into vit, nv from public.acoes a
      join public.partida k on k.sala = a.sala and k.rodada = a.rodada and k.user_id = a.user_id and k.vivo
      join public.partida v on v.sala = a.sala and v.rodada = a.rodada and v.user_id = a.alvo and v.vivo
      where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'matar'
      group by a.alvo order by count(*) desc, random() limit 1;
    -- assassino pode escolher "não matar ninguém" (alvo vazio): se empatar ou ganhar, ninguém morre
    select count(*) into nn from public.acoes a
      join public.partida k on k.sala = a.sala and k.rodada = a.rodada and k.user_id = a.user_id and k.vivo
      where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'matar' and a.alvo is null;
    if vit is not null and nn >= nv then vit := null; end if;
    salvo := vit is not null and exists (select 1 from public.acoes a
      join public.partida k on k.sala = a.sala and k.rodada = a.rodada and k.user_id = a.user_id and k.vivo
      where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'salvar' and a.alvo = vit);
    if vit is null then
      perform public._msg(p_sala, '☀️ Amanheceu… e ninguém morreu esta noite. Os assassinos dormiram no ponto? 🤔');
    elsif salvo then
      perform public._msg(p_sala, '☀️ Amanheceu! Os assassinos atacaram, mas o médico chegou a tempo e salvou a vítima! 💉');
      -- ranking: ponto para o(s) médico(s) que salvaram quem ia morrer
      perform public._pontua(p_sala, a.user_id, 'salvamentos') from public.acoes a
        join public.partida k on k.sala = a.sala and k.rodada = a.rodada and k.user_id = a.user_id and k.vivo
        where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'salvar' and a.alvo = vit;
    else
      select c.nome, c.funcao into vnome, vfunc from public.cartas c where c.sala = p_sala and c.rodada = r and c.user_id = vit;
      update public.partida set vivo = false, morreu = 'Noite ' || d where sala = p_sala and rodada = r and user_id = vit;
      perform public._msg(p_sala, format('☀️ Amanheceu… 💀 %s foi encontrado(a) sem vida. A carta só aparece no fim do jogo. 🤐', vnome));
    end if;
    if public._checa_fim(p_sala) then return; end if;
    update public.salas set fase = 'dia', fase_ate = now() + make_interval(secs => coalesce((s.tempos->>'dia')::int, 120)), atualizada_em = now() where id = p_sala;
    perform public._msg(p_sala, format('🗣️ Dia %s: conversem e descubram os assassinos! A votação começa quando o tempo acabar.', d));

  elsif s.fase = 'dia' then
    select not exists (select 1 from public.partida p where p.sala = p_sala and p.rodada = r and p.vivo
      and not exists (select 1 from public.acoes a where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'pronto' and a.user_id = p.user_id))
    into completo;
    if not completo and now() < s.fase_ate then return; end if;
    if completo and now() < s.fase_ate then perform public._msg(p_sala, '🙋 Todo mundo pronto!'); end if;
    update public.salas set fase = 'votacao', fase_ate = now() + make_interval(secs => coalesce((s.tempos->>'voto')::int, 45)), atualizada_em = now() where id = p_sala;
    perform public._msg(p_sala, '🗳️ Hora da votação! Toque em quem você acha que é assassino. Dá pra mudar o voto até o tempo acabar.');

  else -- votação
    select not exists (select 1 from public.partida p where p.sala = p_sala and p.rodada = r and p.vivo
      and not exists (select 1 from public.acoes a where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'votar' and a.user_id = p.user_id))
    into completo;
    if not completo and now() < s.fase_ate then return; end if;
    select x.alvo, x.n, lead(x.n) over (order by x.n desc) into t1, n1, n2 from (
      select a.alvo, count(*) n from public.acoes a
        join public.partida pv on pv.sala = a.sala and pv.rodada = a.rodada and pv.user_id = a.user_id and pv.vivo
        join public.partida pa on pa.sala = a.sala and pa.rodada = a.rodada and pa.user_id = a.alvo and pa.vivo
        where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'votar' and a.alvo is not null
        group by a.alvo) x
      order by x.n desc limit 1;
    select string_agg(x.nome || ' ' || x.n, ' · ' order by x.n desc, x.nome) into placar from (
      select pa.nome, count(*) n from public.acoes a
        join public.partida pv on pv.sala = a.sala and pv.rodada = a.rodada and pv.user_id = a.user_id and pv.vivo
        join public.partida pa on pa.sala = a.sala and pa.rodada = a.rodada and pa.user_id = a.alvo and pa.vivo
        where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'votar' and a.alvo is not null
        group by pa.nome) x;
    -- "pular voto" conta como opção: se tiver tantos votos quanto o mais votado (ou mais), ninguém sai
    select count(*) into pulos from public.acoes a
      join public.partida pv on pv.sala = a.sala and pv.rodada = a.rodada and pv.user_id = a.user_id and pv.vivo
      where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'votar' and a.alvo is null;
    if pulos > 0 then placar := concat_ws(' · ', placar, 'Pular ' || pulos); end if;
    -- ranking: quem (não sendo assassino) votou primeiro num assassino nesta votação
    perform public._pontua(p_sala, x.user_id, 'primeiro_voto') from (
      select a.user_id from public.acoes a
        join public.partida pv on pv.sala = a.sala and pv.rodada = a.rodada and pv.user_id = a.user_id and pv.vivo
        join public.cartas ca on ca.sala = a.sala and ca.rodada = a.rodada and ca.user_id = a.alvo and ca.funcao = 'assassino'
        join public.cartas cv on cv.sala = a.sala and cv.rodada = a.rodada and cv.user_id = a.user_id and cv.funcao <> 'assassino'
        where a.sala = p_sala and a.rodada = r and a.dia = d and a.tipo = 'votar'
        order by a.criado_em limit 1) x;
    if placar is not null then perform public._msg(p_sala, '📊 Placar (anônimo): ' || placar); end if;
    if t1 is not null and pulos >= n1 then
      perform public._msg(p_sala, format('🤷 Pular voto ganhou (%s contra %s). Ninguém sai hoje!', pulos, n1));
    elsif t1 is null then
      perform public._msg(p_sala, '🤷 Ninguém recebeu voto. Ninguém sai hoje.');
    elsif n1 = coalesce(n2, 0) then
      perform public._msg(p_sala, '⚖️ Deu empate na votação! Ninguém foi eliminado.');
    else
      select c.nome, c.funcao into vnome, vfunc from public.cartas c where c.sala = p_sala and c.rodada = r and c.user_id = t1;
      update public.partida set vivo = false, morreu = 'Votação ' || d where sala = p_sala and rodada = r and user_id = t1;
      perform public._msg(p_sala, format('🗳️ A cidade decidiu: %s foi eliminado(a) com %s voto(s). Era assassino ou não? Só no fim do jogo… 🤫', vnome, n1));
    end if;
    if public._checa_fim(p_sala) then return; end if;
    update public.salas set fase = 'noite', dia = d + 1,
      fase_ate = now() + make_interval(secs => coalesce((s.tempos->>'noite')::int, 45)), atualizada_em = now() where id = p_sala;
    perform public._msg(p_sala, format('🌙 Noite %s: a cidade dorme… Assassinos, médico e detetive: façam suas escolhas.', d + 1));
  end if;
end $$;

create or replace function public.iniciar_partida(p_sala uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare s public.salas; r int; na int; nj int;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found or s.host <> auth.uid() then raise exception 'so_anfitriao'; end if;
  if s.fase not in ('lobby','fim') then raise exception 'partida_em_andamento'; end if;
  update public.salas set modo = 'online' where id = p_sala;
  r := public._distribuir(p_sala, true);
  insert into public.partida (sala, rodada, user_id, nome) select sala, rodada, user_id, nome from public.cartas where sala = p_sala and rodada = r;
  select count(*), count(*) filter (where funcao = 'assassino') into nj, na from public.cartas where sala = p_sala and rodada = r;
  update public.salas set fase = 'noite', dia = 1, vencedor = null,
    fase_ate = now() + make_interval(secs => coalesce((s.tempos->>'noite')::int, 45) + 15), atualizada_em = now() where id = p_sala;
  perform public._msg(p_sala, format('🎮 Partida começou! %s jogadores, %s assassino(s) escondido(s) na cidade. Olhem suas cartas…', nj, na));
  perform public._msg(p_sala, '🌙 Noite 1: a cidade dorme… Assassinos, médico e detetive: façam suas escolhas.');
  return r;
end $$;

-- ação da noite: assassino → matar (ou ninguém, com alvo vazio) · médico → salvar (a si mesmo só 1 vez) · detetive → investigar (resposta na hora: em casa = civil, na rua = tem função)
create or replace function public.acao_noite(p_sala uuid, p_alvo uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s public.salas; f text; t text; res boolean;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found or s.modo <> 'online' or s.fase <> 'noite' then raise exception 'fora_da_hora'; end if;
  if now() >= s.fase_ate then perform public._tenta_avancar(p_sala); raise exception 'tempo_acabou'; end if;
  select c.funcao into f from public.cartas c join public.partida p using (sala, rodada, user_id)
    where c.sala = p_sala and c.rodada = s.rodada and c.user_id = auth.uid() and p.vivo;
  if f is null then raise exception 'voce_morreu'; end if;
  t := case f when 'assassino' then 'matar' when 'medico' then 'salvar' when 'detetive' then 'investigar' end;
  if t is null then raise exception 'sem_acao'; end if;
  if p_alvo is null and t <> 'matar' then raise exception 'alvo_invalido'; end if;  -- só o assassino pode "não matar ninguém"
  if p_alvo is not null and not exists (select 1 from public.partida where sala = p_sala and rodada = s.rodada and user_id = p_alvo and vivo) then raise exception 'alvo_invalido'; end if;
  -- médico só pode se salvar uma vez por partida
  if t = 'salvar' and p_alvo = auth.uid() and exists (select 1 from public.acoes where sala = p_sala and rodada = s.rodada and dia < s.dia
       and user_id = auth.uid() and tipo = 'salvar' and alvo = auth.uid()) then raise exception 'ja_se_salvou'; end if;
  if t in ('matar','investigar') and p_alvo = auth.uid() then raise exception 'alvo_invalido'; end if;
  if t = 'investigar' then
    if exists (select 1 from public.acoes where sala = p_sala and rodada = s.rodada and dia = s.dia and user_id = auth.uid() and tipo = 'investigar') then
      raise exception 'ja_investigou'; end if;
    -- civil fica em casa; quem tem função (médico, assassino, detetive) estava na rua
    select funcao <> 'civil' into res from public.cartas where sala = p_sala and rodada = s.rodada and user_id = p_alvo;
  end if;
  insert into public.acoes (sala, rodada, dia, user_id, tipo, alvo, resultado) values (p_sala, s.rodada, s.dia, auth.uid(), t, p_alvo, res)
    on conflict (sala, rodada, dia, user_id, tipo) do update set alvo = excluded.alvo, criado_em = now();
  perform public._tenta_avancar(p_sala);
  return jsonb_build_object('tipo', t, 'resultado', res);
end $$;

create or replace function public.votar(p_sala uuid, p_alvo uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s public.salas;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found or s.modo <> 'online' or s.fase <> 'votacao' then raise exception 'fora_da_hora'; end if;
  if now() >= s.fase_ate then perform public._tenta_avancar(p_sala); raise exception 'tempo_acabou'; end if;
  if not exists (select 1 from public.partida where sala = p_sala and rodada = s.rodada and user_id = auth.uid() and vivo) then raise exception 'voce_morreu'; end if;
  if p_alvo is not null and (p_alvo = auth.uid() or not exists (
      select 1 from public.partida where sala = p_sala and rodada = s.rodada and user_id = p_alvo and vivo)) then raise exception 'alvo_invalido'; end if;
  insert into public.acoes (sala, rodada, dia, user_id, tipo, alvo) values (p_sala, s.rodada, s.dia, auth.uid(), 'votar', p_alvo)
    on conflict (sala, rodada, dia, user_id, tipo) do update set alvo = excluded.alvo, criado_em = now();
  perform public._tenta_avancar(p_sala);
end $$;

-- qualquer membro chama quando o tempo acaba
create or replace function public.avancar(p_sala uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.sou_membro(p_sala) then raise exception 'sala_nao_existe'; end if;
  perform public._tenta_avancar(p_sala);
end $$;

-- anfitrião: pular a conversa e ir direto pra votação / encerrar a partida
create or replace function public.ir_votacao(p_sala uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s public.salas;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found or s.host <> auth.uid() then raise exception 'so_anfitriao'; end if;
  if s.fase <> 'dia' then return; end if;
  update public.salas set fase_ate = now() where id = p_sala;
  perform public._tenta_avancar(p_sala);
end $$;
create or replace function public.encerrar_partida(p_sala uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s public.salas;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found or s.host <> auth.uid() then raise exception 'so_anfitriao'; end if;
  if s.fase in ('noite','dia','votacao') then perform public._msg(p_sala, '⛔ O anfitrião encerrou a partida.'); end if;
  update public.salas set fase = 'lobby', fase_ate = null, atualizada_em = now() where id = p_sala;
end $$;

create or replace function public.hora() returns timestamptz language sql stable set search_path = '' as $$ select now() $$;

-- sair no meio da partida: a pessoa morre (e a partida continua)
create or replace function public.sair_sala(p_sala uuid, p_user uuid default null) returns void
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_alvo uuid := coalesce(p_user, auth.uid()); s public.salas; v_novo uuid; vnome text; vfunc text;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found then return; end if;
  if v_alvo <> v_uid and s.host <> v_uid then raise exception 'so_anfitriao'; end if;
  if s.modo = 'online' and s.fase in ('noite','dia','votacao') then
    select c.nome, c.funcao into vnome, vfunc from public.cartas c join public.partida p using (sala, rodada, user_id)
      where c.sala = p_sala and c.rodada = s.rodada and c.user_id = v_alvo and p.vivo;
    if vnome is not null then
      update public.partida set vivo = false, morreu = 'Saiu' where sala = p_sala and rodada = s.rodada and user_id = v_alvo;
      perform public._msg(p_sala, format('🚪 %s saiu da partida.', vnome));
    end if;
  end if;
  delete from public.sala_jogadores where sala = p_sala and user_id = v_alvo;
  if v_alvo = s.host then
    select user_id into v_novo from public.sala_jogadores where sala = p_sala order by entrou_em limit 1;
    if v_novo is null then delete from public.salas where id = p_sala; return;
    else update public.salas set host = v_novo, host_narra = false, atualizada_em = now() where id = p_sala; end if;
  else
    update public.salas set atualizada_em = now() where id = p_sala;
  end if;
  if s.modo = 'online' and s.fase in ('noite','dia','votacao') and not public._checa_fim(p_sala) then perform public._tenta_avancar(p_sala); end if;
end $$;

revoke all on function public._distribuir(uuid,boolean), public._checa_fim(uuid), public._tenta_avancar(uuid), public._msg(uuid,text) from public, anon, authenticated;
revoke all on function public.iniciar_partida(uuid), public.acao_noite(uuid,uuid), public.votar(uuid,uuid), public.avancar(uuid),
  public.ir_votacao(uuid), public.encerrar_partida(uuid), public.hora(), public.sou_assassino(uuid,int), public.pode_falar(uuid),
  public.sortear(uuid), public.sair_sala(uuid,uuid) from public, anon;
grant execute on function public.iniciar_partida(uuid), public.acao_noite(uuid,uuid), public.votar(uuid,uuid), public.avancar(uuid),
  public.ir_votacao(uuid), public.encerrar_partida(uuid), public.hora(), public.sou_assassino(uuid,int), public.pode_falar(uuid),
  public.sortear(uuid), public.sair_sala(uuid,uuid) to authenticated;

do $$ begin alter publication supabase_realtime add table public.partida; exception when duplicate_object then null; when undefined_object then null; end $$;
do $$ begin alter publication supabase_realtime add table public.acoes;   exception when duplicate_object then null; when undefined_object then null; end $$;
