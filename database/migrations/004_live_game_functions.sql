-- =============================================================================
-- QUIZ CORPORATIVO — 004_live_game_functions.sql
-- Motor das partidas ao vivo. O SERVIDOR controla:
--   * o estado da sala (máquina de estados)
--   * o início/fim de cada pergunta (relógio do Postgres: now())
--   * o cálculo dos pontos
-- O navegador apenas envia "qual alternativa escolhi".
--
-- Fórmula de pontos (resposta correta):
--   pontos = round(pontos_max * (1 - (tempo_resposta / tempo_limite) / 2))
--   → resposta instantânea = 100%, no último instante = 50%. Errada = 0.
-- Desempate (ranking da partida):
--   1) maior pontuação  2) mais acertos  3) menor tempo total de resposta
--   4) quem entrou primeiro na sala
-- =============================================================================

-- Tempo de "prepare-se" antes de liberar as respostas (igual para todos)
create or replace function public.live_lead_seconds()
returns integer language sql immutable set search_path = '' as $$ select 3 $$;

-- Tolerância de rede (ms) após o fim do tempo
create or replace function public.live_grace_ms()
returns integer language sql immutable set search_path = '' as $$ select 300 $$;

create or replace function public.calc_points(p_max integer, p_response_ms integer, p_time_limit integer)
returns integer
language sql
immutable
set search_path = ''
as $$
  select greatest(0, round(p_max * (1 - (least(greatest(p_response_ms, 0), p_time_limit * 1000)::numeric
                                         / (p_time_limit * 1000)) / 2))::integer)
$$;

-- -----------------------------------------------------------------------------
-- Gera PIN de 6 dígitos único entre salas abertas
-- -----------------------------------------------------------------------------
create or replace function public.generate_room_pin()
returns char(6)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_pin   char(6);
  v_tries integer := 0;
begin
  loop
    v_pin := lpad((100000 + floor(random() * 900000))::integer::text, 6, '0');
    exit when not exists (select 1 from public.rooms
                           where pin = v_pin and status not in ('finished', 'cancelled'));
    v_tries := v_tries + 1;
    if v_tries > 50 then
      raise exception 'Não foi possível gerar um PIN. Tente novamente.';
    end if;
  end loop;
  return v_pin;
end;
$$;

-- -----------------------------------------------------------------------------
-- Busca a sala e garante que o chamador é o anfitrião (ou admin). Trava a linha.
-- -----------------------------------------------------------------------------
create or replace function public.lock_room_as_host(p_room_id uuid)
returns public.rooms
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms;
begin
  perform public.assert_active_user();
  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then
    raise exception 'Sala não encontrada.' using errcode = 'P0002';
  end if;
  if v_room.host_id <> auth.uid() and not public.is_admin() then
    raise exception 'Somente o apresentador pode controlar a partida.' using errcode = '42501';
  end if;
  return v_room;
end;
$$;

-- -----------------------------------------------------------------------------
-- Criar sala
-- -----------------------------------------------------------------------------
create or replace function public.create_room(p_quiz_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quiz  public.quizzes;
  v_room  public.rooms;
begin
  perform public.assert_active_user();
  if not public.is_presenter() then
    raise exception 'Somente apresentadores e administradores podem criar salas.' using errcode = '42501';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found then
    raise exception 'Quiz não encontrado.' using errcode = 'P0002';
  end if;
  if v_quiz.status <> 'published' then
    raise exception 'Somente quizzes publicados podem ser usados em partidas.';
  end if;
  if v_quiz.question_count = 0 then
    raise exception 'Este quiz não possui perguntas.';
  end if;

  -- Limpeza: salas abandonadas há mais de 12h liberam seus PINs
  update public.rooms set status = 'cancelled', finished_at = now()
   where status not in ('finished', 'cancelled')
     and updated_at < now() - interval '12 hours';

  insert into public.rooms (quiz_id, quiz_title, host_id, pin, total_questions)
  values (v_quiz.id, v_quiz.title, auth.uid(), public.generate_room_pin(), v_quiz.question_count)
  returning * into v_room;

  perform public.log_activity('room.create', 'room', v_room.id, jsonb_build_object('quiz_id', v_quiz.id, 'pin', v_room.pin));
  return jsonb_build_object('id', v_room.id, 'pin', v_room.pin);
end;
$$;

-- -----------------------------------------------------------------------------
-- Entrar na sala pelo PIN (também usado para reconexão)
-- -----------------------------------------------------------------------------
create or replace function public.join_room(p_pin text, p_display_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room  public.rooms;
  v_name  text := regexp_replace(trim(coalesce(p_display_name, '')), '\s+', ' ', 'g');
  v_part  public.participants;
begin
  perform public.assert_active_user();

  if coalesce(p_pin, '') !~ '^[0-9]{6}$' then
    raise exception 'PIN inválido. Informe os 6 dígitos.';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 24 then
    raise exception 'O nome de exibição deve ter entre 2 e 24 caracteres.';
  end if;

  select * into v_room from public.rooms
   where pin = p_pin and status not in ('finished', 'cancelled')
   for share;
  if not found then
    raise exception 'Nenhuma sala aberta com este PIN.' using errcode = 'P0002';
  end if;
  if v_room.host_id = auth.uid() then
    raise exception 'Você é o apresentador desta sala.';
  end if;

  select * into v_part from public.participants where room_id = v_room.id and user_id = auth.uid();

  if exists (select 1 from public.participants
              where room_id = v_room.id and lower(display_name) = lower(v_name)
                and user_id <> auth.uid()) then
    raise exception 'Este nome já está em uso nesta sala. Escolha outro.';
  end if;

  if v_part.id is not null then
    -- Reconexão: mantém pontuação; o nome só pode mudar no lobby
    update public.participants
       set last_seen_at = now(),
           display_name = case when v_room.status = 'lobby' then v_name else display_name end
     where id = v_part.id;
  else
    if (select count(*) from public.participants where room_id = v_room.id) >= 500 then
      raise exception 'A sala atingiu o limite de participantes.';
    end if;
    insert into public.participants (room_id, user_id, display_name)
    values (v_room.id, auth.uid(), v_name);
    perform public.log_activity('room.join', 'room', v_room.id);
  end if;

  return v_room.id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Interno: inicia a pergunta de índice p_index
-- -----------------------------------------------------------------------------
create or replace function public.live_start_question(p_room public.rooms, p_index integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_q public.questions;
  v_start timestamptz := now() + make_interval(secs => public.live_lead_seconds());
begin
  select * into v_q from public.questions
   where quiz_id = p_room.quiz_id order by position offset p_index limit 1;
  if not found then
    raise exception 'Pergunta % não encontrada.', p_index + 1;
  end if;

  update public.participants set last_points = 0, last_correct = null where room_id = p_room.id;

  update public.rooms
     set status = 'question',
         current_question_index = p_index,
         question_started_at = v_start,
         question_ends_at = v_start + make_interval(secs => v_q.time_limit),
         started_at = coalesce(started_at, now())
   where id = p_room.id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Interno: encerra a pergunta atual e aplica a pontuação aos participantes
-- -----------------------------------------------------------------------------
create or replace function public.live_close_question(p_room public.rooms)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_q public.questions;
begin
  select * into v_q from public.questions
   where quiz_id = p_room.quiz_id order by position offset p_room.current_question_index limit 1;

  update public.participants p
     set score             = p.score + coalesce(a.points, 0),
         correct_count     = p.correct_count + case when coalesce(a.is_correct, false) then 1 else 0 end,
         total_response_ms = p.total_response_ms + coalesce(a.response_ms, v_q.time_limit * 1000),
         last_points       = coalesce(a.points, 0),
         last_correct      = coalesce(a.is_correct, false)
    from (select pa.id as participant_id, an.points, an.is_correct, an.response_ms
            from public.participants pa
            left join public.answers an
              on an.participant_id = pa.id and an.question_id = v_q.id
           where pa.room_id = p_room.id) a
   where p.id = a.participant_id;

  update public.rooms
     set status = 'reveal',
         question_ends_at = least(question_ends_at, now())
   where id = p_room.id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Interno: finaliza a partida e consolida os resultados em user_scores
-- -----------------------------------------------------------------------------
create or replace function public.live_finish(p_room public.rooms)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.rooms set status = 'finished', finished_at = now() where id = p_room.id;

  insert into public.user_scores
    (user_id, source, quiz_id, quiz_title, room_id, points, correct_count, question_count, final_position)
  select r.user_id, 'live', p_room.quiz_id, p_room.quiz_title, p_room.id, r.score, r.correct_count,
         greatest(p_room.current_question_index + 1, 0), r.pos
    from (select pa.*, row_number() over (
                   order by pa.score desc, pa.correct_count desc, pa.total_response_ms asc, pa.joined_at asc) as pos
            from public.participants pa where pa.room_id = p_room.id) r
  on conflict (user_id, room_id) do nothing;

  perform public.log_activity('room.finish', 'room', p_room.id,
    jsonb_build_object('participants', (select count(*) from public.participants where room_id = p_room.id)));
end;
$$;

-- -----------------------------------------------------------------------------
-- Iniciar partida (lobby → primeira pergunta)
-- -----------------------------------------------------------------------------
create or replace function public.host_start_game(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms := public.lock_room_as_host(p_room_id);
begin
  if v_room.status <> 'lobby' then
    raise exception 'A partida já foi iniciada.';
  end if;
  if not exists (select 1 from public.participants where room_id = p_room_id) then
    raise exception 'Aguarde ao menos um participante entrar na sala.';
  end if;
  perform public.live_start_question(v_room, 0);
  perform public.log_activity('room.start', 'room', p_room_id);
end;
$$;

-- -----------------------------------------------------------------------------
-- Avançar a partida. p_from garante idempotência: se o estado já mudou
-- (ex.: cronômetro e clique simultâneos), nada acontece.
--   question    → reveal       (encerra a pergunta e pontua)
--   reveal      → leaderboard
--   leaderboard → question (próxima) ou finished
-- -----------------------------------------------------------------------------
create or replace function public.host_advance(p_room_id uuid, p_from public.room_status)
returns public.room_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms := public.lock_room_as_host(p_room_id);
begin
  if v_room.status <> p_from then
    return v_room.status;
  end if;

  if v_room.status = 'question' then
    perform public.live_close_question(v_room);
    return 'reveal';
  elsif v_room.status = 'reveal' then
    update public.rooms set status = 'leaderboard' where id = p_room_id;
    return 'leaderboard';
  elsif v_room.status = 'leaderboard' then
    if v_room.current_question_index + 1 < v_room.total_questions then
      perform public.live_start_question(v_room, v_room.current_question_index + 1);
      return 'question';
    else
      perform public.live_finish(v_room);
      return 'finished';
    end if;
  end if;

  raise exception 'Não é possível avançar a partida no estado atual (%).', v_room.status;
end;
$$;

-- -----------------------------------------------------------------------------
-- Encerrar partida a qualquer momento
-- -----------------------------------------------------------------------------
create or replace function public.host_end_game(p_room_id uuid)
returns public.room_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms := public.lock_room_as_host(p_room_id);
begin
  if v_room.status in ('finished', 'cancelled') then
    return v_room.status;
  end if;
  if v_room.status = 'lobby' then
    update public.rooms set status = 'cancelled', finished_at = now() where id = p_room_id;
    perform public.log_activity('room.cancel', 'room', p_room_id);
    return 'cancelled';
  end if;
  if v_room.status = 'question' then
    perform public.live_close_question(v_room);
  end if;
  perform public.live_finish(v_room);
  return 'finished';
end;
$$;

-- -----------------------------------------------------------------------------
-- Remover participante (somente no lobby)
-- -----------------------------------------------------------------------------
create or replace function public.host_remove_participant(p_room_id uuid, p_participant_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms := public.lock_room_as_host(p_room_id);
begin
  if v_room.status <> 'lobby' then
    raise exception 'Participantes só podem ser removidos no lobby.';
  end if;
  delete from public.participants where id = p_participant_id and room_id = p_room_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Enviar resposta (participante)
-- -----------------------------------------------------------------------------
create or replace function public.submit_live_answer(p_room_id uuid, p_alternative_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room     public.rooms;
  v_part     public.participants;
  v_q        public.questions;
  v_correct  boolean;
  v_ms       integer;
  v_points   integer;
  v_now      timestamptz := clock_timestamp();
begin
  perform public.assert_active_user();

  select * into v_room from public.rooms where id = p_room_id for share;
  if not found then
    raise exception 'Sala não encontrada.' using errcode = 'P0002';
  end if;
  select * into v_part from public.participants where room_id = p_room_id and user_id = auth.uid();
  if not found then
    raise exception 'Você não está nesta sala.' using errcode = '42501';
  end if;
  if v_room.status <> 'question' then
    raise exception 'Esta pergunta não está aceitando respostas.';
  end if;
  if v_now < v_room.question_started_at then
    raise exception 'As respostas ainda não foram liberadas.';
  end if;
  if v_now > v_room.question_ends_at + public.live_grace_ms() * interval '1 millisecond' then
    raise exception 'Tempo esgotado.';
  end if;

  select * into v_q from public.questions
   where quiz_id = v_room.quiz_id order by position offset v_room.current_question_index limit 1;

  if not exists (select 1 from public.alternatives where id = p_alternative_id and question_id = v_q.id) then
    raise exception 'Alternativa inválida.';
  end if;

  v_correct := exists (select 1 from public.question_answer_keys
                        where question_id = v_q.id and alternative_id = p_alternative_id);
  v_ms := least(greatest((extract(epoch from (v_now - v_room.question_started_at)) * 1000)::integer, 0),
                v_q.time_limit * 1000);
  v_points := case when v_correct then public.calc_points(v_q.points, v_ms, v_q.time_limit) else 0 end;

  insert into public.answers (room_id, participant_id, question_id, alternative_id, is_correct, points, response_ms, answered_at)
  values (p_room_id, v_part.id, v_q.id, p_alternative_id, v_correct, v_points, v_ms, v_now)
  on conflict (participant_id, question_id) do nothing;

  if not found then
    raise exception 'Você já respondeu esta pergunta.';
  end if;

  update public.participants set last_seen_at = v_now where id = v_part.id;

  -- O resultado só é revelado no fim da pergunta (evita vazamento entre jogadores)
  return jsonb_build_object('accepted', true, 'response_ms', v_ms);
end;
$$;

-- -----------------------------------------------------------------------------
-- Estado completo da sala para o cliente (fonte única da verdade).
-- Chamado ao entrar, a cada evento realtime e na reconexão.
-- Nunca devolve o gabarito enquanto a pergunta está aberta.
-- -----------------------------------------------------------------------------
create or replace function public.get_room_state(p_room_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_room       public.rooms;
  v_is_host    boolean;
  v_part       public.participants;
  v_q          public.questions;
  v_show_q     boolean;
  v_reveal     boolean;
  v_question   jsonb := null;
  v_my_answer  jsonb := null;
  v_dist       jsonb := null;
  v_correct_id uuid := null;
  v_answers    integer := 0;
begin
  perform public.assert_active_user();
  select * into v_room from public.rooms where id = p_room_id;
  if not found then
    raise exception 'Sala não encontrada.' using errcode = 'P0002';
  end if;
  if not public.is_room_member(p_room_id) then
    raise exception 'Você não participa desta sala.' using errcode = '42501';
  end if;

  v_is_host := v_room.host_id = auth.uid() or public.is_admin();
  select * into v_part from public.participants where room_id = p_room_id and user_id = auth.uid();

  v_show_q := v_room.status in ('question', 'reveal', 'leaderboard') and v_room.current_question_index >= 0;
  v_reveal := v_room.status in ('reveal', 'leaderboard');

  if v_show_q then
    select * into v_q from public.questions
     where quiz_id = v_room.quiz_id order by position offset v_room.current_question_index limit 1;

    v_question := jsonb_build_object(
      'id', v_q.id, 'type', v_q.type, 'prompt', v_q.prompt, 'image_url', v_q.image_url,
      'time_limit', v_q.time_limit, 'points', v_q.points,
      'alternatives', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'position', a.position, 'text', a.text)
                                                  order by a.position)
                                  from public.alternatives a where a.question_id = v_q.id), '[]'::jsonb));

    select count(*) into v_answers from public.answers where room_id = p_room_id and question_id = v_q.id;

    if v_part.id is not null then
      select case when v_reveal
                  then jsonb_build_object('alternative_id', an.alternative_id, 'is_correct', an.is_correct,
                                          'points', an.points, 'response_ms', an.response_ms)
                  else jsonb_build_object('alternative_id', an.alternative_id) end
        into v_my_answer
        from public.answers an where an.participant_id = v_part.id and an.question_id = v_q.id;
    end if;

    if v_reveal then
      select alternative_id into v_correct_id from public.question_answer_keys where question_id = v_q.id;
      select coalesce(jsonb_object_agg(alternative_id, c), '{}'::jsonb) into v_dist
        from (select alternative_id, count(*) as c from public.answers
               where room_id = p_room_id and question_id = v_q.id and alternative_id is not null
               group by alternative_id) d;
    end if;
  end if;

  return jsonb_build_object(
    'server_now', clock_timestamp(),
    'is_host', v_is_host,
    'room', jsonb_build_object(
      'id', v_room.id, 'pin', v_room.pin, 'status', v_room.status, 'quiz_id', v_room.quiz_id,
      'quiz_title', v_room.quiz_title, 'current_question_index', v_room.current_question_index,
      'total_questions', v_room.total_questions,
      'question_started_at', v_room.question_started_at, 'question_ends_at', v_room.question_ends_at,
      'created_at', v_room.created_at, 'finished_at', v_room.finished_at),
    'participant_count', (select count(*) from public.participants where room_id = p_room_id),
    'answer_count', v_answers,
    'me', case when v_part.id is null then null else jsonb_build_object(
            'id', v_part.id, 'display_name', v_part.display_name,
            'score', v_part.score, 'correct_count', v_part.correct_count,
            'last_points', case when v_room.status = 'question' then 0 else v_part.last_points end,
            'last_correct', case when v_room.status = 'question' then null else v_part.last_correct end) end,
    'my_answer', v_my_answer,
    'question', v_question,
    'correct_alternative_id', v_correct_id,
    'distribution', v_dist
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- Ranking da partida (com desempate)
-- -----------------------------------------------------------------------------
create or replace function public.get_room_leaderboard(p_room_id uuid, p_limit integer default 50)
returns table (
  "position" bigint, participant_id uuid, user_id uuid, display_name text, avatar_url text,
  score integer, correct_count integer, last_points integer, last_correct boolean, is_me boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_status public.room_status;
begin
  perform public.assert_active_user();
  if not public.is_room_member(p_room_id) then
    raise exception 'Você não participa desta sala.' using errcode = '42501';
  end if;
  select status into v_status from public.rooms where id = p_room_id;

  return query
  select row_number() over (order by pa.score desc, pa.correct_count desc, pa.total_response_ms asc, pa.joined_at asc),
         pa.id, pa.user_id, pa.display_name, pr.avatar_url, pa.score, pa.correct_count,
         case when v_status = 'question' then 0 else pa.last_points end,
         case when v_status = 'question' then null else pa.last_correct end,
         pa.user_id = auth.uid()
    from public.participants pa
    left join public.profiles pr on pr.id = pa.user_id
   where pa.room_id = p_room_id
   order by 1
   limit greatest(1, least(coalesce(p_limit, 50), 500));
end;
$$;

-- -----------------------------------------------------------------------------
-- Relatório da partida (por pergunta) — anfitrião ou admin, após o término
-- -----------------------------------------------------------------------------
create or replace function public.get_room_report(p_room_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_room public.rooms;
begin
  perform public.assert_active_user();
  select * into v_room from public.rooms where id = p_room_id;
  if not found then
    raise exception 'Sala não encontrada.' using errcode = 'P0002';
  end if;
  if v_room.host_id <> auth.uid() and not public.is_admin() then
    raise exception 'Somente o apresentador ou um administrador pode ver o relatório.' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'room', to_jsonb(v_room),
    'participants', (select count(*) from public.participants where room_id = p_room_id),
    'questions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'position', q.position, 'prompt', q.prompt,
        'answers', (select count(*) from public.answers a where a.room_id = p_room_id and a.question_id = q.id),
        'correct', (select count(*) from public.answers a where a.room_id = p_room_id and a.question_id = q.id and a.is_correct),
        'avg_ms',  (select round(avg(a.response_ms)) from public.answers a where a.room_id = p_room_id and a.question_id = q.id)
      ) order by q.position)
      from public.questions q
     where q.quiz_id = v_room.quiz_id
       and q.position <= greatest(v_room.current_question_index, 0)), '[]'::jsonb)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- Permissões
-- -----------------------------------------------------------------------------
revoke execute on function public.generate_room_pin() from public, anon, authenticated;
revoke execute on function public.lock_room_as_host(uuid) from public, anon, authenticated;
revoke execute on function public.live_start_question(public.rooms, integer) from public, anon, authenticated;
revoke execute on function public.live_close_question(public.rooms) from public, anon, authenticated;
revoke execute on function public.live_finish(public.rooms) from public, anon, authenticated;

revoke execute on function public.create_room(uuid) from public, anon;
revoke execute on function public.join_room(text, text) from public, anon;
revoke execute on function public.host_start_game(uuid) from public, anon;
revoke execute on function public.host_advance(uuid, public.room_status) from public, anon;
revoke execute on function public.host_end_game(uuid) from public, anon;
revoke execute on function public.host_remove_participant(uuid, uuid) from public, anon;
revoke execute on function public.submit_live_answer(uuid, uuid) from public, anon;
revoke execute on function public.get_room_state(uuid) from public, anon;
revoke execute on function public.get_room_leaderboard(uuid, integer) from public, anon;
revoke execute on function public.get_room_report(uuid) from public, anon;

grant execute on function public.create_room(uuid) to authenticated;
grant execute on function public.join_room(text, text) to authenticated;
grant execute on function public.host_start_game(uuid) to authenticated;
grant execute on function public.host_advance(uuid, public.room_status) to authenticated;
grant execute on function public.host_end_game(uuid) to authenticated;
grant execute on function public.host_remove_participant(uuid, uuid) to authenticated;
grant execute on function public.submit_live_answer(uuid, uuid) to authenticated;
grant execute on function public.get_room_state(uuid) to authenticated;
grant execute on function public.get_room_leaderboard(uuid, integer) to authenticated;
grant execute on function public.get_room_report(uuid) to authenticated;
