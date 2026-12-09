-- ProcergCast · Impostor: categorias de palavras criadas pelo usuário.
-- Rode uma vez no Supabase: SQL Editor → New query → cole tudo → Run.

create table if not exists public.categorias (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null default auth.uid() references auth.users(id) on delete cascade,
  nome          text not null check (char_length(btrim(nome)) between 1 and 30),
  palavras      text[] not null check (array_length(palavras, 1) between 3 and 300),
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  unique (user_id, nome)
);

create index if not exists categorias_user_id_idx on public.categorias (user_id, atualizado_em desc);

alter table public.categorias enable row level security;

drop policy if exists "categorias: ver as minhas"    on public.categorias;
drop policy if exists "categorias: criar as minhas"  on public.categorias;
drop policy if exists "categorias: editar as minhas" on public.categorias;
drop policy if exists "categorias: apagar as minhas" on public.categorias;

create policy "categorias: ver as minhas"    on public.categorias for select to authenticated using ((select auth.uid()) = user_id);
create policy "categorias: criar as minhas"  on public.categorias for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "categorias: editar as minhas" on public.categorias for update to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy "categorias: apagar as minhas" on public.categorias for delete to authenticated using ((select auth.uid()) = user_id);

grant select, insert, update, delete on public.categorias to authenticated;
