-- =============================================================================
-- QUIZ CORPORATIVO — 003_quiz_functions.sql
-- RPCs do editor de quizzes. Toda escrita em quizzes/questions/alternatives/
-- question_answer_keys passa por estas funções (não há policies de escrita
-- direta), garantindo validação e autorização no backend.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Impede edição de quizzes que estão em uma partida em andamento
-- -----------------------------------------------------------------------------
create or replace function public.assert_quiz_not_in_live_room(p_quiz_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.rooms r
              where r.quiz_id = p_quiz_id
                and r.status not in ('finished', 'cancelled')) then
    raise exception 'Este quiz está em uma partida aberta. Encerre a sala antes de editá-lo.'
      using errcode = 'P0001';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- Leitura completa para o editor (inclui gabarito — somente editores)
-- -----------------------------------------------------------------------------
create or replace function public.get_quiz_for_editor(p_quiz_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  perform public.assert_active_user();
  if not public.can_edit_quiz(p_quiz_id) then
    raise exception 'Você não tem permissão para editar este quiz.' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'id', q.id, 'title', q.title, 'description', q.description, 'cover_url', q.cover_url,
    'status', q.status, 'allow_review', q.allow_review, 'created_by', q.created_by,
    'updated_at', q.updated_at,
    'questions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', qs.id, 'type', qs.type, 'prompt', qs.prompt, 'image_url', qs.image_url,
        'time_limit', qs.time_limit, 'points', qs.points,
        'correct_index', (select a.position from public.question_answer_keys k
                            join public.alternatives a on a.id = k.alternative_id
                           where k.question_id = qs.id),
        'alternatives', coalesce((
          select jsonb_agg(jsonb_build_object('id', a.id, 'text', a.text) order by a.position)
            from public.alternatives a where a.question_id = qs.id), '[]'::jsonb)
      ) order by qs.position)
      from public.questions qs where qs.quiz_id = q.id), '[]'::jsonb)
  ) into v_result
  from public.quizzes q where q.id = p_quiz_id;

  if v_result is null then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  return v_result;
end;
$$;

-- -----------------------------------------------------------------------------
-- Salva (cria ou atualiza) o quiz completo de forma atômica.
-- Payload:
-- { id?, title, description, cover_url, allow_review,
--   questions: [{ id?, type, prompt, image_url, time_limit, points, correct_index,
--                 alternatives: [{ id?, text }] }] }
-- -----------------------------------------------------------------------------
create or replace function public.save_quiz(p_quiz jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid        uuid := auth.uid();
  v_quiz_id    uuid := nullif(p_quiz ->> 'id', '')::uuid;
  v_title      text := trim(coalesce(p_quiz ->> 'title', ''));
  v_desc       text := trim(coalesce(p_quiz ->> 'description', ''));
  v_cover      text := nullif(trim(coalesce(p_quiz ->> 'cover_url', '')), '');
  v_review     boolean := coalesce((p_quiz ->> 'allow_review')::boolean, true);
  v_questions  jsonb := coalesce(p_quiz -> 'questions', '[]'::jsonb);
  v_status     public.quiz_status;
  v_q          jsonb;
  v_q_id       uuid;
  v_q_idx      integer := 0;
  v_type       public.question_type;
  v_alts       jsonb;
  v_alt        jsonb;
  v_alt_id     uuid;
  v_alt_idx    integer;
  v_correct    integer;
  v_correct_id uuid;
  v_keep_q     uuid[] := '{}';
  v_keep_a     uuid[];
begin
  perform public.assert_active_user();
  if not public.is_presenter() then
    raise exception 'Somente administradores e apresentadores podem criar quizzes.' using errcode = '42501';
  end if;

  -- Validações gerais
  if char_length(v_title) < 3 or char_length(v_title) > 120 then
    raise exception 'O título deve ter entre 3 e 120 caracteres.';
  end if;
  if char_length(v_desc) > 1000 then
    raise exception 'A descrição deve ter no máximo 1000 caracteres.';
  end if;
  if jsonb_typeof(v_questions) <> 'array' then
    raise exception 'Formato de perguntas inválido.';
  end if;
  if jsonb_array_length(v_questions) > 100 then
    raise exception 'Um quiz pode ter no máximo 100 perguntas.';
  end if;

  if v_quiz_id is null then
    insert into public.quizzes (title, description, cover_url, allow_review, created_by)
    values (v_title, v_desc, v_cover, v_review, v_uid)
    returning id, status into v_quiz_id, v_status;
    perform public.log_activity('quiz.create', 'quiz', v_quiz_id, jsonb_build_object('title', v_title));
  else
    if not public.can_edit_quiz(v_quiz_id) then
      raise exception 'Você não tem permissão para editar este quiz.' using errcode = '42501';
    end if;
    perform public.assert_quiz_not_in_live_room(v_quiz_id);
    update public.quizzes
       set title = v_title, description = v_desc, cover_url = v_cover, allow_review = v_review
     where id = v_quiz_id
    returning status into v_status;
    perform public.log_activity('quiz.update', 'quiz', v_quiz_id, jsonb_build_object('title', v_title));
  end if;

  -- Ids de perguntas existentes que serão mantidas
  select coalesce(array_agg((e ->> 'id')::uuid), '{}')
    into v_keep_q
    from jsonb_array_elements(v_questions) e
   where nullif(e ->> 'id', '') is not null
     and exists (select 1 from public.questions q
                  where q.id = (e ->> 'id')::uuid and q.quiz_id = v_quiz_id);

  delete from public.questions where quiz_id = v_quiz_id and not (id = any (v_keep_q));

  for v_q in select value from jsonb_array_elements(v_questions)
  loop
    v_type := coalesce(nullif(v_q ->> 'type', ''), 'multiple_choice')::public.question_type;
    v_alts := coalesce(v_q -> 'alternatives', '[]'::jsonb);
    v_correct := (v_q ->> 'correct_index')::integer;

    if char_length(trim(coalesce(v_q ->> 'prompt', ''))) < 1 then
      raise exception 'A pergunta % está sem enunciado.', v_q_idx + 1;
    end if;
    if char_length(trim(v_q ->> 'prompt')) > 300 then
      raise exception 'A pergunta % excede 300 caracteres.', v_q_idx + 1;
    end if;
    if coalesce((v_q ->> 'time_limit')::integer, 20) not in (5, 10, 15, 20, 30, 45, 60) then
      raise exception 'Tempo inválido na pergunta %.', v_q_idx + 1;
    end if;
    if coalesce((v_q ->> 'points')::integer, 1000) not between 0 and 2000 then
      raise exception 'Pontuação inválida na pergunta %.', v_q_idx + 1;
    end if;
    if v_type = 'image' and nullif(trim(coalesce(v_q ->> 'image_url', '')), '') is null then
      raise exception 'A pergunta % é do tipo imagem e precisa de uma imagem.', v_q_idx + 1;
    end if;
    if v_type = 'true_false' then
      if jsonb_array_length(v_alts) <> 2 then
        raise exception 'A pergunta % (verdadeiro ou falso) deve ter 2 alternativas.', v_q_idx + 1;
      end if;
    elsif jsonb_array_length(v_alts) not between 2 and 6 then
      raise exception 'A pergunta % deve ter entre 2 e 6 alternativas.', v_q_idx + 1;
    end if;
    if v_correct is null or v_correct < 0 or v_correct >= jsonb_array_length(v_alts) then
      raise exception 'Defina a resposta correta da pergunta %.', v_q_idx + 1;
    end if;

    v_q_id := nullif(v_q ->> 'id', '')::uuid;
    if v_q_id is not null and v_q_id = any (v_keep_q) then
      update public.questions
         set position = v_q_idx, type = v_type, prompt = trim(v_q ->> 'prompt'),
             image_url = nullif(trim(coalesce(v_q ->> 'image_url', '')), ''),
             time_limit = coalesce((v_q ->> 'time_limit')::integer, 20),
             points = coalesce((v_q ->> 'points')::integer, 1000)
       where id = v_q_id;
    else
      insert into public.questions (quiz_id, position, type, prompt, image_url, time_limit, points)
      values (v_quiz_id, v_q_idx, v_type, trim(v_q ->> 'prompt'),
              nullif(trim(coalesce(v_q ->> 'image_url', '')), ''),
              coalesce((v_q ->> 'time_limit')::integer, 20),
              coalesce((v_q ->> 'points')::integer, 1000))
      returning id into v_q_id;
    end if;

    -- Alternativas: mantém ids existentes desta pergunta, remove as demais
    select coalesce(array_agg((e ->> 'id')::uuid), '{}')
      into v_keep_a
      from jsonb_array_elements(v_alts) e
     where nullif(e ->> 'id', '') is not null
       and exists (select 1 from public.alternatives a
                    where a.id = (e ->> 'id')::uuid and a.question_id = v_q_id);

    delete from public.alternatives where question_id = v_q_id and not (id = any (v_keep_a));

    v_alt_idx := 0;
    v_correct_id := null;
    for v_alt in select value from jsonb_array_elements(v_alts)
    loop
      if char_length(trim(coalesce(v_alt ->> 'text', ''))) not between 1 and 120 then
        raise exception 'Alternativa % da pergunta % deve ter entre 1 e 120 caracteres.', v_alt_idx + 1, v_q_idx + 1;
      end if;
      v_alt_id := nullif(v_alt ->> 'id', '')::uuid;
      if v_alt_id is not null and v_alt_id = any (v_keep_a) then
        update public.alternatives set position = v_alt_idx, text = trim(v_alt ->> 'text') where id = v_alt_id;
      else
        insert into public.alternatives (question_id, position, text)
        values (v_q_id, v_alt_idx, trim(v_alt ->> 'text'))
        returning id into v_alt_id;
      end if;
      if v_alt_idx = v_correct then
        v_correct_id := v_alt_id;
      end if;
      v_alt_idx := v_alt_idx + 1;
    end loop;

    insert into public.question_answer_keys (question_id, alternative_id)
    values (v_q_id, v_correct_id)
    on conflict (question_id) do update set alternative_id = excluded.alternative_id;

    v_q_idx := v_q_idx + 1;
  end loop;

  -- Um quiz publicado não pode ficar sem perguntas
  if v_status = 'published' and v_q_idx = 0 then
    raise exception 'Um quiz publicado precisa ter ao menos uma pergunta.';
  end if;

  return v_quiz_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Publicar / arquivar / voltar para rascunho
-- -----------------------------------------------------------------------------
create or replace function public.set_quiz_status(p_quiz_id uuid, p_status public.quiz_status)
returns public.quiz_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_missing integer;
  v_count   integer;
begin
  perform public.assert_active_user();
  if not public.can_edit_quiz(p_quiz_id) then
    raise exception 'Você não tem permissão para alterar este quiz.' using errcode = '42501';
  end if;
  perform public.assert_quiz_not_in_live_room(p_quiz_id);

  if p_status = 'published' then
    select count(*) into v_count from public.questions where quiz_id = p_quiz_id;
    if v_count = 0 then
      raise exception 'Adicione ao menos uma pergunta antes de publicar.';
    end if;
    select count(*) into v_missing
      from public.questions q
     where q.quiz_id = p_quiz_id
       and (not exists (select 1 from public.question_answer_keys k where k.question_id = q.id)
            or (select count(*) from public.alternatives a where a.question_id = q.id) < 2);
    if v_missing > 0 then
      raise exception 'Existem % pergunta(s) sem alternativas suficientes ou sem resposta correta.', v_missing;
    end if;
  end if;

  update public.quizzes
     set status = p_status,
         published_at = case when p_status = 'published' then coalesce(published_at, now()) else published_at end
   where id = p_quiz_id;

  perform public.log_activity('quiz.status.' || p_status::text, 'quiz', p_quiz_id);
  return p_status;
end;
$$;

-- -----------------------------------------------------------------------------
-- Duplicar quiz (autor/admin, ou qualquer apresentador para quizzes publicados)
-- -----------------------------------------------------------------------------
create or replace function public.duplicate_quiz(p_quiz_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_src     public.quizzes;
  v_new_id  uuid;
  v_q       public.questions;
  v_new_q   uuid;
  v_a       public.alternatives;
  v_new_a   uuid;
  v_key     uuid;
begin
  perform public.assert_active_user();
  if not public.is_presenter() then
    raise exception 'Sem permissão para duplicar quizzes.' using errcode = '42501';
  end if;
  select * into v_src from public.quizzes where id = p_quiz_id;
  if not found then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  if not (public.can_edit_quiz(p_quiz_id) or v_src.status = 'published') then
    raise exception 'Sem permissão para duplicar este quiz.' using errcode = '42501';
  end if;

  insert into public.quizzes (title, description, cover_url, allow_review, created_by)
  values (left(v_src.title || ' (cópia)', 120), v_src.description, v_src.cover_url, v_src.allow_review, auth.uid())
  returning id into v_new_id;

  for v_q in select * from public.questions where quiz_id = p_quiz_id order by position
  loop
    insert into public.questions (quiz_id, position, type, prompt, image_url, time_limit, points)
    values (v_new_id, v_q.position, v_q.type, v_q.prompt, v_q.image_url, v_q.time_limit, v_q.points)
    returning id into v_new_q;

    select alternative_id into v_key from public.question_answer_keys where question_id = v_q.id;

    for v_a in select * from public.alternatives where question_id = v_q.id order by position
    loop
      insert into public.alternatives (question_id, position, text)
      values (v_new_q, v_a.position, v_a.text)
      returning id into v_new_a;
      if v_a.id = v_key then
        insert into public.question_answer_keys (question_id, alternative_id) values (v_new_q, v_new_a);
      end if;
    end loop;
  end loop;

  perform public.log_activity('quiz.duplicate', 'quiz', v_new_id, jsonb_build_object('source', p_quiz_id));
  return v_new_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Excluir quiz (somente se nunca foi jogado ao vivo; caso contrário, arquive)
-- -----------------------------------------------------------------------------
create or replace function public.delete_quiz(p_quiz_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.can_edit_quiz(p_quiz_id) then
    raise exception 'Você não tem permissão para excluir este quiz.' using errcode = '42501';
  end if;
  if exists (select 1 from public.rooms where quiz_id = p_quiz_id) then
    raise exception 'Este quiz já foi usado em partidas. Arquive-o em vez de excluir.';
  end if;
  delete from public.quizzes where id = p_quiz_id;
  perform public.log_activity('quiz.delete', 'quiz', p_quiz_id);
end;
$$;

revoke execute on function public.assert_quiz_not_in_live_room(uuid) from public, anon, authenticated;
revoke execute on function public.get_quiz_for_editor(uuid) from public, anon;
revoke execute on function public.save_quiz(jsonb) from public, anon;
revoke execute on function public.set_quiz_status(uuid, public.quiz_status) from public, anon;
revoke execute on function public.duplicate_quiz(uuid) from public, anon;
revoke execute on function public.delete_quiz(uuid) from public, anon;
grant execute on function public.get_quiz_for_editor(uuid) to authenticated;
grant execute on function public.save_quiz(jsonb) to authenticated;
grant execute on function public.set_quiz_status(uuid, public.quiz_status) to authenticated;
grant execute on function public.duplicate_quiz(uuid) to authenticated;
grant execute on function public.delete_quiz(uuid) to authenticated;
