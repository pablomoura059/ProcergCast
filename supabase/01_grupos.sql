-- ProcergCast · Cidade Dorme: grupos de jogadores salvos por usuário.
-- Rode uma vez no Supabase: SQL Editor → New query → cole tudo → Run.

create table if not exists public.grupos (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null default auth.uid() references auth.users(id) on delete cascade,
  nome          text not null check (char_length(btrim(nome)) between 1 and 30),
  jogadores     text[] not null check (array_length(jogadores, 1) between 4 and 20),
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  unique (user_id, nome)
);

create index if not exists grupos_user_id_idx on public.grupos (user_id, atualizado_em desc);

-- Segurança: cada usuário só enxerga e altera os próprios grupos.
alter table public.grupos enable row level security;

drop policy if exists "grupos: ver os meus"     on public.grupos;
drop policy if exists "grupos: criar os meus"   on public.grupos;
drop policy if exists "grupos: editar os meus"  on public.grupos;
drop policy if exists "grupos: apagar os meus"  on public.grupos;

create policy "grupos: ver os meus"    on public.grupos for select to authenticated using ((select auth.uid()) = user_id);
create policy "grupos: criar os meus"  on public.grupos for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "grupos: editar os meus" on public.grupos for update to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy "grupos: apagar os meus" on public.grupos for delete to authenticated using ((select auth.uid()) = user_id);

grant select, insert, update, delete on public.grupos to authenticated;
