-- =============================================================================
-- QUIZ CORPORATIVO — 005_solo_ranking_admin.sql
-- Modo individual (tempo e pontos calculados no servidor), rankings,
-- estatísticas pessoais e operações administrativas.
-- =============================================================================

-- Fuso horário usado para "semana" e "mês" do ranking
create or replace function public.app_timezone()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select value #>> '{}' from public.app_settings where key = 'timezone'), 'America/Sao_Paulo')
$$;

-- =============================================================================
-- MODO INDIVIDUAL
-- =============================================================================

-- Inicia (ou retoma) uma tentativa
create or replace function public.solo_start_attempt(p_quiz_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quiz    public.quizzes;
  v_attempt public.quiz_attempts;
  v_resumed boolean := true;
begin
  perform public.assert_active_user();
  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found or v_quiz.status <> 'published' then
    raise exception 'Quiz indisponível.' using errcode = 'P0002';
  end if;
  if v_quiz.question_count = 0 then
    raise exception 'Este quiz não possui perguntas.';
  end if;

  select * into v_attempt from public.quiz_attempts
   where user_id = auth.uid() and quiz_id = p_quiz_id and status = 'in_progress';

  if v_attempt.id is null then
    v_resumed := false;
    insert into public.quiz_attempts (quiz_id, quiz_title, user_id, total_questions)
    values (v_quiz.id, v_quiz.title, auth.uid(), v_quiz.question_count)
    returning * into v_attempt;
    perform public.log_activity('solo.start', 'quiz_attempt', v_attempt.id, jsonb_build_object('quiz_id', p_quiz_id));
  end if;

  return jsonb_build_object('attempt_id', v_attempt.id, 'resumed', v_resumed,
                            'current_index', v_attempt.current_index,
                            'total_questions', v_attempt.total_questions);
end;
$$;

-- Pergunta atual da tentativa. O cronômetro começa no servidor na primeira
-- leitura e NÃO reinicia ao recarregar a página.
create or replace function public.solo_get_question(p_attempt_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_att public.quiz_attempts;
  v_q   public.questions;
begin
  perform public.assert_active_user();
  select * into v_att from public.quiz_attempts where id = p_attempt_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'Tentativa não encontrada.' using errcode = 'P0002';
  end if;
  if v_att.status <> 'in_progress' then
    return jsonb_build_object('status', v_att.status, 'score', v_att.score);
  end if;

  select * into v_q from public.questions
   where quiz_id = v_att.quiz_id order by position offset v_att.current_index limit 1;
  if not found then
    raise exception 'O quiz foi alterado e esta tentativa não pode continuar.';
  end if;

  if v_att.current_question_started_at is null then
    update public.quiz_attempts set current_question_started_at = now()
     where id = v_att.id returning * into v_att;
  end if;

  return jsonb_build_object(
    'status', v_att.status,
    'index', v_att.current_index,
    'total', v_att.total_questions,
    'score', v_att.score,
    'server_now', clock_timestamp(),
    'started_at', v_att.current_question_started_at,
    'ends_at', v_att.current_question_started_at + make_interval(secs => v_q.time_limit),
    'question', jsonb_build_object(
      'id', v_q.id, 'type', v_q.type, 'prompt', v_q.prompt, 'image_url', v_q.image_url,
      'time_limit', v_q.time_limit, 'points', v_q.points,
      'alternatives', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'position', a.position, 'text', a.text)
                                                  order by a.position)
                                  from public.alternatives a where a.question_id = v_q.id), '[]'::jsonb)));
end;
$$;

-- Responde a pergunta atual (p_alternative_id nulo = tempo esgotado)
create or replace function public.solo_submit_answer(p_attempt_id uuid, p_alternative_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_att       public.quiz_attempts;
  v_q         public.questions;
  v_now       timestamptz := clock_timestamp();
  v_ms        integer;
  v_timeout   boolean;
  v_correct   boolean := false;
  v_points    integer := 0;
  v_key       uuid;
  v_finished  boolean := false;
  v_counts    boolean;
begin
  perform public.assert_active_user();
  select * into v_att from public.quiz_attempts where id = p_attempt_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'Tentativa não encontrada.' using errcode = 'P0002';
  end if;
  if v_att.status <> 'in_progress' then
    raise exception 'Esta tentativa já foi concluída.';
  end if;
  if v_att.current_question_started_at is null then
    raise exception 'A pergunta ainda não foi exibida.';
  end if;

  select * into v_q from public.questions
   where quiz_id = v_att.quiz_id order by position offset v_att.current_index limit 1;
  if not found then
    raise exception 'Pergunta não encontrada.';
  end if;

  if p_alternative_id is not null
     and not exists (select 1 from public.alternatives where id = p_alternative_id and question_id = v_q.id) then
    raise exception 'Alternativa inválida.';
  end if;

  v_ms := (extract(epoch from (v_now - v_att.current_question_started_at)) * 1000)::integer;
  v_timeout := p_alternative_id is null
               or v_ms > v_q.time_limit * 1000 + public.live_grace_ms();
  v_ms := least(greatest(v_ms, 0), v_q.time_limit * 1000);

  select alternative_id into v_key from public.question_answer_keys where question_id = v_q.id;
  if not v_timeout then
    v_correct := p_alternative_id = v_key;
    v_points := case when v_correct then public.calc_points(v_q.points, v_ms, v_q.time_limit) else 0 end;
  end if;

  insert into public.quiz_attempt_answers (attempt_id, question_id, alternative_id, is_correct, points, response_ms, timed_out, answered_at)
  values (v_att.id, v_q.id, case when v_timeout then null else p_alternative_id end, v_correct, v_points, v_ms, v_timeout, v_now)
  on conflict (attempt_id, question_id) do nothing;
  if not found then
    raise exception 'Você já respondeu esta pergunta.';
  end if;

  v_finished := v_att.current_index + 1 >= v_att.total_questions;

  update public.quiz_attempts
     set score = score + v_points,
         correct_count = correct_count + case when v_correct then 1 else 0 end,
         total_response_ms = total_response_ms + v_ms,
         current_index = current_index + 1,
         current_question_started_at = null,
         status = case when v_finished then 'completed'::public.attempt_status else status end,
         finished_at = case when v_finished then v_now else null end
   where id = v_att.id
  returning * into v_att;

  if v_finished then
    -- Somente a primeira tentativa concluída de cada quiz conta para o ranking
    v_counts := not exists (select 1 from public.user_scores
                             where user_id = auth.uid() and quiz_id = v_att.quiz_id
                               and source = 'solo' and counts_for_ranking);
    insert into public.user_scores
      (user_id, source, quiz_id, quiz_title, attempt_id, points, correct_count, question_count, counts_for_ranking)
    values (auth.uid(), 'solo', v_att.quiz_id, v_att.quiz_title, v_att.id, v_att.score,
            v_att.correct_count, v_att.total_questions, v_counts);
    perform public.log_activity('solo.finish', 'quiz_attempt', v_att.id,
      jsonb_build_object('score', v_att.score, 'counts_for_ranking', v_counts));
  end if;

  return jsonb_build_object(
    'is_correct', v_correct, 'timed_out', v_timeout, 'points', v_points,
    'correct_alternative_id', v_key, 'score', v_att.score,
    'finished', v_finished, 'index', v_att.current_index, 'total', v_att.total_questions);
end;
$$;

-- Resultado e revisão (revisão somente se o quiz permitir; admin sempre)
create or replace function public.solo_get_result(p_attempt_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_att    public.quiz_attempts;
  v_allow  boolean;
  v_review jsonb := null;
begin
  perform public.assert_active_user();
  select * into v_att from public.quiz_attempts where id = p_attempt_id;
  if not found or (v_att.user_id <> auth.uid() and not public.is_admin()) then
    raise exception 'Tentativa não encontrada.' using errcode = 'P0002';
  end if;

  select allow_review into v_allow from public.quizzes where id = v_att.quiz_id;
  v_allow := coalesce(v_allow, false) or public.is_admin();

  if v_att.status = 'completed' and v_allow then
    select jsonb_agg(jsonb_build_object(
             'position', q.position, 'prompt', q.prompt, 'image_url', q.image_url, 'type', q.type,
             'chosen_alternative_id', aa.alternative_id, 'is_correct', aa.is_correct,
             'points', aa.points, 'response_ms', aa.response_ms, 'timed_out', aa.timed_out,
             'correct_alternative_id', k.alternative_id,
             'alternatives', (select jsonb_agg(jsonb_build_object('id', a.id, 'text', a.text) order by a.position)
                                from public.alternatives a where a.question_id = q.id))
           order by q.position)
      into v_review
      from public.quiz_attempt_answers aa
      join public.questions q on q.id = aa.question_id
      left join public.question_answer_keys k on k.question_id = q.id
     where aa.attempt_id = v_att.id;
  end if;

  return jsonb_build_object(
    'attempt', jsonb_build_object(
      'id', v_att.id, 'quiz_id', v_att.quiz_id, 'quiz_title', v_att.quiz_title, 'status', v_att.status,
      'score', v_att.score, 'correct_count', v_att.correct_count, 'total_questions', v_att.total_questions,
      'total_response_ms', v_att.total_response_ms, 'started_at', v_att.started_at, 'finished_at', v_att.finished_at),
    'review_allowed', v_allow,
    'review', v_review,
    'counts_for_ranking', (select counts_for_ranking from public.user_scores where attempt_id = v_att.id));
end;
$$;

-- =============================================================================
-- RANKINGS
-- p_period: 'all' | 'month' | 'week'    p_quiz_id: filtra por quiz (opcional)
-- Desempate: pontos ↓, acertos ↓, jogos ↑, primeiro jogo ↑
-- =============================================================================
create or replace function public.get_ranking(p_period text default 'all', p_quiz_id uuid default null, p_limit integer default 50)
returns table ("position" bigint, user_id uuid, display_name text, avatar_url text,
               points bigint, games bigint, correct bigint, questions bigint, accuracy numeric, is_me boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_tz    text := public.app_timezone();
  v_since timestamptz;
begin
  perform public.assert_active_user();
  v_since := case lower(coalesce(p_period, 'all'))
               when 'week'  then date_trunc('week',  now() at time zone v_tz) at time zone v_tz
               when 'month' then date_trunc('month', now() at time zone v_tz) at time zone v_tz
               else '-infinity'::timestamptz end;

  return query
  with agg as (
    select s.user_id as uid,
           sum(s.points)::bigint as pts,
           count(*)::bigint as g,
           sum(s.correct_count)::bigint as c,
           sum(s.question_count)::bigint as qn,
           min(s.created_at) as first_at
      from public.user_scores s
      join public.profiles p on p.id = s.user_id and p.active
     where s.counts_for_ranking
       and s.created_at >= v_since
       and (p_quiz_id is null or s.quiz_id = p_quiz_id)
     group by s.user_id
  )
  select row_number() over (order by a.pts desc, a.c desc, a.g asc, a.first_at asc),
         a.uid, coalesce(nullif(p.display_name, ''), split_part(p.email, '@', 1)), p.avatar_url,
         a.pts, a.g, a.c, a.qn,
         case when a.qn > 0 then round(a.c * 100.0 / a.qn, 1) else 0 end,
         a.uid = auth.uid()
    from agg a
    join public.profiles p on p.id = a.uid
   order by 1
   limit greatest(1, least(coalesce(p_limit, 50), 500));
end;
$$;

-- Estatísticas pessoais para dashboard e histórico
create or replace function public.get_my_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_rank bigint;
  v_rank_month bigint;
begin
  perform public.assert_active_user();
  select r.position into v_rank from public.get_ranking('all', null, 500) r where r.user_id = v_uid;
  select r.position into v_rank_month from public.get_ranking('month', null, 500) r where r.user_id = v_uid;

  return jsonb_build_object(
    'available_quizzes', (select count(*) from public.quizzes where status = 'published'),
    'games', (select count(*) from public.user_scores where user_id = v_uid),
    'live_games', (select count(*) from public.user_scores where user_id = v_uid and source = 'live'),
    'solo_games', (select count(*) from public.user_scores where user_id = v_uid and source = 'solo'),
    'points', (select coalesce(sum(points), 0) from public.user_scores where user_id = v_uid and counts_for_ranking),
    'correct', (select coalesce(sum(correct_count), 0) from public.user_scores where user_id = v_uid),
    'questions', (select coalesce(sum(question_count), 0) from public.user_scores where user_id = v_uid),
    'podiums', (select count(*) from public.user_scores where user_id = v_uid and source = 'live' and final_position <= 3),
    'wins', (select count(*) from public.user_scores where user_id = v_uid and source = 'live' and final_position = 1),
    'rank_position', v_rank,
    'rank_month_position', v_rank_month,
    'ranked_players', (select count(distinct user_id) from public.user_scores where counts_for_ranking)
  );
end;
$$;

-- =============================================================================
-- ADMINISTRAÇÃO
-- =============================================================================
create or replace function public.admin_set_user_role(p_user_id uuid, p_role public.app_role)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.is_admin() then
    raise exception 'Somente administradores podem alterar permissões.' using errcode = '42501';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'Você não pode alterar a sua própria permissão.';
  end if;
  update public.profiles set role = p_role where id = p_user_id;
  if not found then
    raise exception 'Usuário não encontrado.' using errcode = 'P0002';
  end if;
  perform public.log_activity('admin.set_role', 'profile', p_user_id, jsonb_build_object('role', p_role));
end;
$$;

create or replace function public.admin_set_user_active(p_user_id uuid, p_active boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.is_admin() then
    raise exception 'Somente administradores podem desativar usuários.' using errcode = '42501';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'Você não pode desativar a sua própria conta.';
  end if;
  update public.profiles set active = p_active where id = p_user_id;
  if not found then
    raise exception 'Usuário não encontrado.' using errcode = 'P0002';
  end if;
  perform public.log_activity(case when p_active then 'admin.activate_user' else 'admin.deactivate_user' end,
                              'profile', p_user_id);
end;
$$;

create or replace function public.admin_get_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.assert_active_user();
  if not public.is_admin() then
    raise exception 'Acesso restrito a administradores.' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'users_total', (select count(*) from public.profiles),
    'users_active', (select count(*) from public.profiles where active),
    'users_by_role', (select coalesce(jsonb_object_agg(role, c), '{}'::jsonb)
                        from (select role, count(*) c from public.profiles group by role) r),
    'new_users_30d', (select count(*) from public.profiles where created_at >= now() - interval '30 days'),
    'quizzes_by_status', (select coalesce(jsonb_object_agg(status, c), '{}'::jsonb)
                            from (select status, count(*) c from public.quizzes group by status) q),
    'rooms_total', (select count(*) from public.rooms where status = 'finished'),
    'rooms_live', (select count(*) from public.rooms where status not in ('finished', 'cancelled')),
    'games_30d', (select count(*) from public.user_scores where created_at >= now() - interval '30 days'),
    'answers_total', (select (select count(*) from public.answers) + (select count(*) from public.quiz_attempt_answers)),
    'accuracy', (select case when sum(question_count) > 0
                             then round(sum(correct_count) * 100.0 / sum(question_count), 1) else 0 end
                   from public.user_scores),
    'top_quizzes', (select coalesce(jsonb_agg(t), '[]'::jsonb) from (
                      select s.quiz_title as title, count(*) as plays,
                             round(avg(case when s.question_count > 0 then s.correct_count * 100.0 / s.question_count end), 1) as accuracy
                        from public.user_scores s
                       group by s.quiz_title order by count(*) desc limit 5) t),
    'daily_games', (select coalesce(jsonb_agg(d order by d.day), '[]'::jsonb) from (
                      select gs::date as day,
                             (select count(*) from public.user_scores s
                               where (s.created_at at time zone public.app_timezone())::date = gs::date) as games
                        from generate_series(((now() at time zone public.app_timezone())::date - 13)::timestamp,
                                             ((now() at time zone public.app_timezone())::date)::timestamp,
                                             interval '1 day') gs) d)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- Permissões
-- -----------------------------------------------------------------------------
revoke execute on function public.app_timezone() from public, anon;
grant execute on function public.app_timezone() to authenticated;

revoke execute on function public.solo_start_attempt(uuid) from public, anon;
revoke execute on function public.solo_get_question(uuid) from public, anon;
revoke execute on function public.solo_submit_answer(uuid, uuid) from public, anon;
revoke execute on function public.solo_get_result(uuid) from public, anon;
revoke execute on function public.get_ranking(text, uuid, integer) from public, anon;
revoke execute on function public.get_my_stats() from public, anon;
revoke execute on function public.admin_set_user_role(uuid, public.app_role) from public, anon;
revoke execute on function public.admin_set_user_active(uuid, boolean) from public, anon;
revoke execute on function public.admin_get_overview() from public, anon;

grant execute on function public.solo_start_attempt(uuid) to authenticated;
grant execute on function public.solo_get_question(uuid) to authenticated;
grant execute on function public.solo_submit_answer(uuid, uuid) to authenticated;
grant execute on function public.solo_get_result(uuid) to authenticated;
grant execute on function public.get_ranking(text, uuid, integer) to authenticated;
grant execute on function public.get_my_stats() to authenticated;
grant execute on function public.admin_set_user_role(uuid, public.app_role) to authenticated;
grant execute on function public.admin_set_user_active(uuid, boolean) to authenticated;
grant execute on function public.admin_get_overview() to authenticated;
