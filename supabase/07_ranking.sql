-- Ranking da SALA no Cidade Dorme online: começa zerado em cada sala e soma as partidas jogadas nela.
-- Some junto com a sala. Pontos: vitórias como assassino, primeiro voto num assassino (por votação)
-- e salvamentos do médico. Quem escreve é só o servidor (_pontua, chamada pelas funções do 05).
drop table if exists public.ranking;                       -- versão antiga (ranking geral por conta)
drop function if exists public._pontua(uuid, text, int);

create table if not exists public.ranking_sala (
  sala          uuid not null references public.salas(id) on delete cascade,
  user_id       uuid not null references auth.users(id) on delete cascade,
  nome          text not null default 'Jogador',
  vit_assassino int  not null default 0,
  primeiro_voto int  not null default 0,
  salvamentos   int  not null default 0,
  partidas      int  not null default 0,
  atualizado    timestamptz not null default now(),
  primary key (sala, user_id)
);
alter table public.ranking_sala enable row level security;
drop policy if exists "ranking_sala: membros leem" on public.ranking_sala;
create policy "ranking_sala: membros leem" on public.ranking_sala for select to authenticated using (public.sou_membro(sala));
revoke all on public.ranking_sala from anon, authenticated;
grant select on public.ranking_sala to authenticated;

create or replace function public._pontua(p_sala uuid, p_user uuid, p_campo text, p_n int default 1) returns void
language plpgsql security definer set search_path = '' as $$
declare nm text;
begin
  if p_campo not in ('vit_assassino','primeiro_voto','salvamentos','partidas') then raise exception 'campo_invalido'; end if;
  select coalesce((select nome from public.sala_jogadores where sala = p_sala and user_id = p_user),
                  (select nome from public.cartas where sala = p_sala and user_id = p_user order by rodada desc limit 1), 'Jogador') into nm;
  insert into public.ranking_sala (sala, user_id, nome) values (p_sala, p_user, nm)
    on conflict (sala, user_id) do update set nome = excluded.nome;
  execute format('update public.ranking_sala set %I = %I + $1, atualizado = now() where sala = $2 and user_id = $3', p_campo, p_campo)
    using p_n, p_sala, p_user;
end $$;
revoke all on function public._pontua(uuid, uuid, text, int) from public, anon, authenticated;
