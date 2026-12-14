-- ProcergCast · Cidade Dorme ONLINE: chat da sala (as reações e cutucadas não ficam salvas, vão direto pelo tempo real).
create table if not exists public.sala_msgs (
  id        bigint generated always as identity primary key,
  sala      uuid not null references public.salas(id) on delete cascade,
  user_id   uuid not null default auth.uid() references auth.users(id) on delete cascade,
  nome      text not null check (char_length(nome) between 1 and 16),
  texto     text not null check (char_length(btrim(texto)) between 1 and 200),
  criado_em timestamptz not null default now()
);
create index if not exists sala_msgs_sala_idx on public.sala_msgs (sala, id desc);

alter table public.sala_msgs enable row level security;
drop policy if exists "chat: membros leem"    on public.sala_msgs;
drop policy if exists "chat: membros escrevem" on public.sala_msgs;
create policy "chat: membros leem" on public.sala_msgs for select to authenticated using (public.sou_membro(sala));
-- só escreve quem está na sala, e com o próprio nome da sala (não dá pra se passar por outro)
create policy "chat: membros escrevem" on public.sala_msgs for insert to authenticated with check (
  user_id = (select auth.uid()) and exists (
    select 1 from public.sala_jogadores j where j.sala = sala_msgs.sala and j.user_id = (select auth.uid()) and j.nome = sala_msgs.nome));

revoke all on public.sala_msgs from anon, authenticated;
grant select on public.sala_msgs to authenticated;
grant insert (sala, nome, texto) on public.sala_msgs to authenticated;

do $$ begin
  alter publication supabase_realtime add table public.sala_msgs;
exception when duplicate_object then null; when undefined_object then null; end $$;
