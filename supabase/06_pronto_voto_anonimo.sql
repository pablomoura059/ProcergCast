-- ProcergCast · Cidade Dorme online: "pronto pra votar" de todo mundo + votação anônima.

alter table public.acoes drop constraint if exists acoes_tipo_check;
alter table public.acoes add constraint acoes_tipo_check check (tipo in ('matar','salvar','investigar','votar','pronto'));

-- voto anônimo: cada um só enxerga as próprias ações (assassinos continuam vendo as escolhas dos parceiros)
drop policy if exists "acoes: minhas, votos e parceiros" on public.acoes;
drop policy if exists "acoes: minhas e parceiros" on public.acoes;
create policy "acoes: minhas e parceiros" on public.acoes for select to authenticated using (
  user_id = (select auth.uid()) or (tipo = 'matar' and public.sou_assassino(sala, rodada)));

-- quantos estão prontos / já votaram (sem dizer quem votou em quem)
create or replace function public.progresso(p_sala uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare s public.salas; v int; pr int; vt int;
begin
  if not public.sou_membro(p_sala) then return null; end if;
  select * into s from public.salas where id = p_sala;
  select count(*) into v from public.partida where sala = p_sala and rodada = s.rodada and vivo;
  select count(*) filter (where a.tipo = 'pronto'), count(*) filter (where a.tipo = 'votar') into pr, vt
    from public.acoes a join public.partida p on p.sala = a.sala and p.rodada = a.rodada and p.user_id = a.user_id and p.vivo
    where a.sala = p_sala and a.rodada = s.rodada and a.dia = s.dia;
  return jsonb_build_object('vivos', v, 'prontos', pr, 'votaram', vt);
end $$;

-- marcar / desmarcar "pronto pra votar"
create or replace function public.pronto(p_sala uuid, p_on boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare s public.salas;
begin
  select * into s from public.salas where id = p_sala for update;
  if not found or s.modo <> 'online' or s.fase <> 'dia' then raise exception 'fora_da_hora'; end if;
  if not exists (select 1 from public.partida where sala = p_sala and rodada = s.rodada and user_id = auth.uid() and vivo) then raise exception 'voce_morreu'; end if;
  if p_on then
    insert into public.acoes (sala, rodada, dia, user_id, tipo) values (p_sala, s.rodada, s.dia, auth.uid(), 'pronto') on conflict do nothing;
  else
    delete from public.acoes where sala = p_sala and rodada = s.rodada and dia = s.dia and user_id = auth.uid() and tipo = 'pronto';
  end if;
  perform public._tenta_avancar(p_sala);
end $$;

revoke all on function public.progresso(uuid), public.pronto(uuid,boolean) from public, anon;
grant execute on function public.progresso(uuid), public.pronto(uuid,boolean) to authenticated;
-- (a função _tenta_avancar atualizada, com o "todos prontos" e o placar anônimo, está em 05_partida_online.sql)
