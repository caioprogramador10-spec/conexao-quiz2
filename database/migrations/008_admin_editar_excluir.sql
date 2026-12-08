-- =============================================================================
-- CONEXÃO QUIZ — 008_admin_editar_excluir.sql
-- Funções de administrador para EDITAR e EXCLUIR usuários, quizzes, partidas,
-- resultados e domínios. Todas checam is_admin() no banco e ficam registradas
-- na auditoria. Execute DEPOIS da 007. Pode ser executado mais de uma vez.
-- =============================================================================

-- Garante que quem chama é um administrador ativo
create or replace function public.assert_admin()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.is_admin() then
    raise exception 'Somente administradores podem fazer isso.' using errcode = '42501';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- Usuários
-- -----------------------------------------------------------------------------
create or replace function public.admin_update_user(
  p_user_id uuid, p_display_name text, p_role public.app_role, p_active boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_old public.profiles;
begin
  perform public.assert_admin();
  select * into v_old from public.profiles where id = p_user_id for update;
  if v_old.id is null then
    raise exception 'Usuário não encontrado.' using errcode = 'P0002';
  end if;
  if p_user_id = auth.uid() and (p_role is distinct from v_old.role or p_active is distinct from v_old.active) then
    raise exception 'Você não pode alterar a sua própria permissão ou status.';
  end if;

  update public.profiles
     set display_name = left(coalesce(p_display_name, ''), 40),
         full_name    = left(coalesce(p_display_name, ''), 120),
         role         = coalesce(p_role, v_old.role),
         active       = coalesce(p_active, v_old.active)
   where id = p_user_id;

  perform public.log_activity('admin.update_user', 'profile', p_user_id, jsonb_build_object(
    'nome_antes', v_old.display_name, 'nome', p_display_name,
    'papel_antes', v_old.role, 'papel', coalesce(p_role, v_old.role),
    'ativo', coalesce(p_active, v_old.active)));
end;
$$;

-- Exclui o usuário e todos os dados de jogo dele. Quizzes e salas que ele criou
-- passam para o administrador que fez a exclusão (para não perder conteúdo).
create or replace function public.admin_delete_user(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_name text;
begin
  perform public.assert_admin();
  if p_user_id = auth.uid() then
    raise exception 'Você não pode excluir a sua própria conta.';
  end if;
  select display_name into v_name from public.profiles where id = p_user_id;
  if not found then
    raise exception 'Usuário não encontrado.' using errcode = 'P0002';
  end if;

  update public.quizzes set created_by = auth.uid() where created_by = p_user_id;
  update public.rooms   set host_id    = auth.uid() where host_id    = p_user_id;

  -- Apaga a conta de acesso; o perfil e os dados de jogo saem em cascata
  delete from auth.users where id = p_user_id;
  delete from public.profiles where id = p_user_id;

  perform public.log_activity('admin.delete_user', 'profile', p_user_id, jsonb_build_object('nome', v_name));
end;
$$;

-- -----------------------------------------------------------------------------
-- Quizzes: exclusão definitiva (inclui partidas e resultados desse quiz)
-- -----------------------------------------------------------------------------
create or replace function public.admin_delete_quiz(p_quiz_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_title text;
begin
  perform public.assert_admin();
  select title into v_title from public.quizzes where id = p_quiz_id for update;
  if not found then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.rooms
             where quiz_id = p_quiz_id and status not in ('lobby', 'finished', 'cancelled')) then
    raise exception 'Há uma partida deste quiz acontecendo agora. Encerre-a antes de excluir.';
  end if;

  delete from public.user_scores where quiz_id = p_quiz_id
     or room_id in (select id from public.rooms where quiz_id = p_quiz_id);
  delete from public.rooms where quiz_id = p_quiz_id;
  delete from public.quizzes where id = p_quiz_id;

  perform public.log_activity('admin.delete_quiz', 'quiz', p_quiz_id, jsonb_build_object('titulo', v_title));
end;
$$;

-- -----------------------------------------------------------------------------
-- Partidas
-- -----------------------------------------------------------------------------
create or replace function public.admin_update_room(p_room_id uuid, p_title text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_old text; v_title text := trim(coalesce(p_title, ''));
begin
  perform public.assert_admin();
  if char_length(v_title) < 2 or char_length(v_title) > 120 then
    raise exception 'O título deve ter entre 2 e 120 caracteres.' using errcode = '22023';
  end if;
  select quiz_title into v_old from public.rooms where id = p_room_id for update;
  if not found then
    raise exception 'Partida não encontrada.' using errcode = 'P0002';
  end if;
  update public.rooms set quiz_title = v_title where id = p_room_id;
  update public.user_scores set quiz_title = v_title where room_id = p_room_id;
  perform public.log_activity('admin.update_room', 'room', p_room_id,
    jsonb_build_object('titulo_antes', v_old, 'titulo', v_title));
end;
$$;

-- Exclui a partida, os participantes, as respostas e os pontos dela no ranking
create or replace function public.admin_delete_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_room public.rooms;
begin
  perform public.assert_admin();
  select * into v_room from public.rooms where id = p_room_id for update;
  if v_room.id is null then
    raise exception 'Partida não encontrada.' using errcode = 'P0002';
  end if;
  delete from public.user_scores where room_id = p_room_id;
  delete from public.rooms where id = p_room_id;
  perform public.log_activity('admin.delete_room', 'room', p_room_id,
    jsonb_build_object('titulo', v_room.quiz_title, 'pin', v_room.pin));
end;
$$;

-- -----------------------------------------------------------------------------
-- Resultados (pontuações dos rankings)
-- -----------------------------------------------------------------------------
create or replace function public.admin_update_score(p_score_id uuid, p_points integer, p_correct integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_old public.user_scores;
begin
  perform public.assert_admin();
  select * into v_old from public.user_scores where id = p_score_id for update;
  if v_old.id is null then
    raise exception 'Resultado não encontrado.' using errcode = 'P0002';
  end if;
  if p_points is null or p_points < 0 or p_points > 1000000 then
    raise exception 'Pontuação inválida.' using errcode = '22023';
  end if;
  if p_correct is null or p_correct < 0 or p_correct > v_old.question_count then
    raise exception 'Acertos devem ficar entre 0 e %.', v_old.question_count using errcode = '22023';
  end if;
  update public.user_scores set points = p_points, correct_count = p_correct where id = p_score_id;
  perform public.log_activity('admin.update_score', 'score', p_score_id, jsonb_build_object(
    'pontos_antes', v_old.points, 'pontos', p_points,
    'acertos_antes', v_old.correct_count, 'acertos', p_correct));
end;
$$;

create or replace function public.admin_delete_score(p_score_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_old public.user_scores;
begin
  perform public.assert_admin();
  delete from public.user_scores where id = p_score_id returning * into v_old;
  if v_old.id is null then
    raise exception 'Resultado não encontrado.' using errcode = 'P0002';
  end if;
  perform public.log_activity('admin.delete_score', 'score', p_score_id, jsonb_build_object(
    'usuario', v_old.user_id, 'quiz', v_old.quiz_title, 'pontos', v_old.points));
end;
$$;

-- -----------------------------------------------------------------------------
-- Privilégios
-- -----------------------------------------------------------------------------
revoke execute on function public.assert_admin() from public, anon, authenticated;
revoke execute on function public.admin_update_user(uuid, text, public.app_role, boolean) from public, anon;
revoke execute on function public.admin_delete_user(uuid) from public, anon;
revoke execute on function public.admin_delete_quiz(uuid) from public, anon;
revoke execute on function public.admin_update_room(uuid, text) from public, anon;
revoke execute on function public.admin_delete_room(uuid) from public, anon;
revoke execute on function public.admin_update_score(uuid, integer, integer) from public, anon;
revoke execute on function public.admin_delete_score(uuid) from public, anon;
grant execute on function public.admin_update_user(uuid, text, public.app_role, boolean) to authenticated;
grant execute on function public.admin_delete_user(uuid) to authenticated;
grant execute on function public.admin_delete_quiz(uuid) to authenticated;
grant execute on function public.admin_update_room(uuid, text) to authenticated;
grant execute on function public.admin_delete_room(uuid) to authenticated;
grant execute on function public.admin_update_score(uuid, integer, integer) to authenticated;
grant execute on function public.admin_delete_score(uuid) to authenticated;
