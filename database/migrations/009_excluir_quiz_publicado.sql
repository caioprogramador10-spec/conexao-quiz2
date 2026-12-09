-- =============================================================================
-- CONEXÃO QUIZ — 009_excluir_quiz_publicado.sql
-- Permite excluir quizzes já publicados e já jogados (autor ou administrador).
-- A exclusão apaga o quiz, as perguntas, as partidas e as tentativas.
-- Os pontos já conquistados podem ser mantidos nos rankings (padrão) ou apagados.
-- Execute DEPOIS da 008. Pode ser executado mais de uma vez.
-- =============================================================================

drop function if exists public.delete_quiz(uuid);

create or replace function public.delete_quiz(p_quiz_id uuid, p_keep_scores boolean default true)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_title text;
begin
  perform public.assert_active_user();
  if not public.can_edit_quiz(p_quiz_id) then
    raise exception 'Você não tem permissão para excluir este quiz.' using errcode = '42501';
  end if;
  select title into v_title from public.quizzes where id = p_quiz_id for update;
  if not found then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.rooms
             where quiz_id = p_quiz_id and status in ('question', 'reveal', 'leaderboard')) then
    raise exception 'Há uma partida deste quiz acontecendo agora. Encerre-a antes de excluir.';
  end if;

  if not coalesce(p_keep_scores, true) then
    delete from public.user_scores where quiz_id = p_quiz_id
       or room_id in (select id from public.rooms where quiz_id = p_quiz_id);
  end if;
  -- Com p_keep_scores, os resultados ficam no ranking e no histórico
  -- (quiz_id/room_id/attempt_id viram nulos; o título fica guardado no resultado).
  delete from public.rooms where quiz_id = p_quiz_id;
  delete from public.quizzes where id = p_quiz_id;

  perform public.log_activity('quiz.delete', 'quiz', p_quiz_id,
    jsonb_build_object('titulo', v_title, 'manteve_pontos', coalesce(p_keep_scores, true)));
end;
$$;

revoke execute on function public.delete_quiz(uuid, boolean) from public, anon;
grant execute on function public.delete_quiz(uuid, boolean) to authenticated;
