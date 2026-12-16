-- Ranking dos perfis (contas) no Cidade Dorme online.
-- Pontos: vitórias como assassino, primeiro voto num assassino (por votação) e salvamentos do médico.
-- Quem escreve é só o servidor (_pontua, chamada pelas funções do jogo em 05_partida_online.sql).
create table if not exists public.ranking (
  user_id       uuid primary key references auth.users(id) on delete cascade,
  nome          text not null default 'Jogador',
  vit_assassino int  not null default 0,
  primeiro_voto int  not null default 0,
  salvamentos   int  not null default 0,
  partidas      int  not null default 0,
  atualizado    timestamptz not null default now()
);
alter table public.ranking enable row level security;
drop policy if exists "ranking: todos leem" on public.ranking;
create policy "ranking: todos leem" on public.ranking for select to authenticated using (true);
revoke all on public.ranking from anon, authenticated;
grant select on public.ranking to authenticated;

create or replace function public._pontua(p_user uuid, p_campo text, p_n int default 1) returns void
language plpgsql security definer set search_path = '' as $$
declare nm text; em text;
begin
  if p_campo not in ('vit_assassino','primeiro_voto','salvamentos','partidas') then raise exception 'campo_invalido'; end if;
  select coalesce(nullif(trim(raw_user_meta_data->>'username'), ''), split_part(email, '@', 1)), email into nm, em
    from auth.users where id = p_user;
  if nm is null or em like '%@exemplo.invalid' then return; end if;   -- contas de teste não entram
  insert into public.ranking (user_id, nome) values (p_user, nm)
    on conflict (user_id) do update set nome = excluded.nome;
  execute format('update public.ranking set %I = %I + $1, atualizado = now() where user_id = $2', p_campo, p_campo) using p_n, p_user;
end $$;
revoke all on function public._pontua(uuid, text, int) from public, anon, authenticated;

